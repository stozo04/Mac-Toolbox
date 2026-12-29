import Foundation

/// The UI always sees the newest text. A single writer serializes autosaves and only coalesces intermediate drafts.
@MainActor @Observable
final class MeetingLibrary {
    let files: MeetingFiles
    let performance: MeetingPerformance
    private var archive: MeetingArchive
    let groups: MeetingGroups
    private(set) var currentContext = MeetingContext.general
    private(set) var history = [MeetingRecord]()
    private var versions = [String: MeetingVersion]()
    private(set) var editingSaved = false
    var removalError: String? { update?.kind == .removalFailed ? update?.text : nil }
    private(set) var prepared = false
    private(set) var busy = false
    private(set) var pending = 0
    private(set) var conflicts = 0
    private(set) var unreadable = 0
    private(set) var saved = true
    private(set) var critical = false
    private(set) var recovering = false
    private(set) var record: MeetingRecord?
    private(set) var transcriptRevision = 0
    var transcript = MeetingLiveTranscript()
    var displayedTurns: [MeetingTurn] {
        guard let record else { return [] }
        return record.isUnfinished ? transcript.visible(record.segments) : record.segments
    }
    private(set) var partStartIndex = 0
    private(set) var historyUnavailable = false
    private(set) var readError = false
    private var writing: Task<Void, Never>?
    private var delayed: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var dirty = false
    private var revision = 0
    private var loading = false
    private var saveCount = 0
    private var savedDraft: MeetingDraft?
    private let empty = MeetingDraft()
    var draft = MeetingDraft() {
        didSet {
            guard !loading, draft != oldValue else { return }
            if record?.isUnfinished == true { record?.title = title; record?.notes = draft.notes }
            schedule()
        }
    }
    var settings = MeetingSettings() {
        didSet {
            guard !loading, oldValue != settings, !readError else { return }
            if oldValue.name != settings.name || oldValue.requireName != settings.requireName { onAudienceChange?() }
            do { try files.store(settings, in: "settings.json") }
            catch {
                update = MeetingUpdate(.failure, "Unable to save settings. Check free space.")
                performance.metrics.event("Couldn’t save Meeting settings", stage: .saving, level: .error, error: error)
            }
        }
    }
    @ObservationIgnored private var dismissal: Task<Void, Never>?
    var update: MeetingUpdate? {
        didSet {
            dismissal?.cancel()
            dismissal = nil
            guard let update, let duration = update.duration else { return }
            dismissal = Task { [weak self] in
                do { try await Task.sleep(for: duration) } catch { return }
                self?.dismiss(update)
            }
        }
    }

    func dismiss(_ shown: MeetingUpdate) {
        if update?.id == shown.id { update = nil }
    }

    func showUnavailableFolder() {
        update = MeetingUpdate(.folderUnavailable, "The meeting folder is unavailable. Reconnect it or choose another folder.")
    }

    func checkForReconnection() async {
        guard historyUnavailable, !blocked, record?.isUnfinished != true, await archive.folderIsBack() else { return }
        if historyUnavailable { await reload() }
    }
    var selection: MeetingRecord?
    var query = ""
    var preview: MeetingImport?
    var onFailure: (() -> Void)?
    var onAudienceChange: (() -> Void)?
    private(set) var historyRevision = 0
    var onHistoryChange: (() -> Void)?
    @ObservationIgnored private var roundCache: (context: MeetingContext, versions: [MeetingVersion], index: Task<MeetingRoundIndex, Never>)?
    var title: String { draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled meeting" : draft.title }
    var folder: URL { files.folder(settings) }
    var blocked: Bool { busy || !prepared || readError || critical || recovering || pending > 0 }

    init(_ files: MeetingFiles, performance: MeetingPerformance) {
        self.files = files
        self.performance = performance
        groups = MeetingGroups(files, performance: performance)
        archive = MeetingArchive(files, settings: MeetingSettings())
    }

    func open(logStore: LogStore? = nil) async {
        guard !loading, !prepared else { return }
        loading = true
        groups.load()
        do {
            settings = try files.read("settings.json", fallback: MeetingSettings())
            draft = try files.read("draft.json", fallback: MeetingDraft())
            if !draft.edited { draft.title = "" }
            savedDraft = draft
            archive = MeetingArchive(files, settings: settings)
        } catch {
            readError = true
            update = MeetingUpdate(.blocked, "Couldn’t open the saved draft or settings. The original files are unchanged.")
            performance.metrics.event("Couldn’t open Meeting data", stage: .saving, level: .error, error: error)
        }
        // Older versions logged warm-ups before they saved the time in settings. Don't rewrite any file just for opening it.
        if !readError, settings.lastWarmup == nil, let logStore {
            let previous = await MeetingWarmupRecord.previous(in: logStore, metrics: performance.metrics)
            if settings.lastWarmup == nil { settings.lastWarmup = previous }
        }
        loading = false
        if !readError { await reload(recover: true) }
        prepared = true
    }

    func reload(recover: Bool = false) async {
        guard !busy, record?.isUnfinished != true else { return }
        busy = true
        defer { busy = false }
        do {
            let report = try await archive.history(recover: recover)
            historyUnavailable = false
            if update?.kind == .folderUnavailable { update = nil }
            let changed = pending != report.pending || unreadable != report.unreadable || conflicts != report.conflicts
            if versions != report.versions { invalidateRounds() }
            for (id, group) in report.recovered {
                if let version = report.versions[id] { groups.assign(group, to: version, replacing: versions[id]) }
            }
            history = report.records
            versions = report.versions
            if let id = selection?.id { selection = history.first { $0.id == id } }
            pending = report.pending
            conflicts = report.conflicts
            unreadable = report.unreadable
            if pending == 0 {
                if recovering, !dirty, writing == nil, let record, history.contains(record) { saved = true }
                recovering = false
            }
            if changed || recover || pending == 0 {
                performance.metrics.event("Read meeting history", ["meetings": history.count, "pending": pending, "unreadable": unreadable, "conflicts": conflicts],
                                          stage: .saving, level: unreadable > 0 || pending > 0 ? .warning : .info)
            }
            if pending > conflicts { scheduleRetry() }
        } catch {
            let firstFailure = !historyUnavailable
            historyUnavailable = true
            history = []
            selection = nil
            if !versions.isEmpty {
                versions.removeAll()
                invalidateRounds()
            }
            guard firstFailure else { return }
            showUnavailableFolder()
            performance.metrics.event("Couldn’t read meeting history", stage: .saving, level: .error, error: error)
        }
    }

    func preflight() async throws {
        guard !blocked else { throw MeetingFailure("Finish the pending save before starting another meeting.") }
        await flush()
        guard !blocked else { throw MeetingFailure("Check your saved draft before starting.") }
        do { try await archive.prepare() }
        catch {
            await reload()
            throw error
        }
    }

    func context(for item: MeetingRecord) -> MeetingContext { groups.context(versions[item.id]) }

    @discardableResult
    func assign(_ group: MeetingContext, to target: MeetingSnapshot) -> Bool {
        guard snapshot(for: target.meeting)?.version == target.version, history.contains(target.meeting) else { return false }
        invalidateRounds()
        groups.assign(group, to: target.version)
        if record?.id == target.meeting.id { currentContext = context(for: target.meeting) }
        return context(for: target.meeting) == group
    }

    func rounds(in group: MeetingContext) -> [MeetingRecord] {
        guard group.kind != .general, !group.name.isEmpty, !readError, !recovering, pending == 0 else { return [] }
        return history.filter { $0.id != record?.id && group.includes(round: context(for: $0)) }
    }

    /// A review or a new practice question may happen hours after the last History visit.
    func checkedRounds(in group: MeetingContext) -> Task<[MeetingRecord], Never>? {
        let candidates = rounds(in: group).compactMap { item in
            versions[item.id].map { MeetingSnapshot(meeting: item, version: $0) }
        }
        guard !candidates.isEmpty else { return nil }
        return Task { [archive, metrics = performance.metrics] in
            let verified = await archive.current(candidates)
            let omitted = candidates.count - verified.count
            if omitted > 0, !Task.isCancelled {
                metrics.event("Omitted unavailable or changed meetings", ["count": omitted], stage: .matching, level: .warning)
            }
            return verified
        }
    }

    func checkedRoundIndex(in group: MeetingContext) -> Task<MeetingRoundIndex, Never> {
        let cached = roundIndex(in: group)
        guard let check = checkedRounds(in: group) else { return cached }
        let count = rounds(in: group).count
        return Task.detached(priority: .userInitiated) {
            let verified = await check.value
            if verified.count == count { return await cached.value }
            return MeetingRoundIndex(verified)
        }
    }

    private func invalidateRounds() {
        historyRevision &+= 1
        roundCache?.index.cancel()
        roundCache = nil
        onHistoryChange?()
    }

    /// Reuse immutable search results across questions. Keys include byte versions and group membership.
    func roundIndex(in context: MeetingContext) -> Task<MeetingRoundIndex, Never> {
        let records = rounds(in: context)
        let keys = records.compactMap { versions[$0.id] }
        if let cached = roundCache, cached.context == context, cached.versions == keys { return cached.index }
        roundCache?.index.cancel()
        let metrics = performance.metrics
        let index = Task.detached(priority: .userInitiated) {
            let start = MeetingMetrics.now
            let result = MeetingRoundIndex(records)
            if !Task.isCancelled, !records.isEmpty {
                metrics.event("Indexed previous meetings", ["count": records.count, "elapsed_ms": MeetingMetrics.elapsed(start)], stage: .matching)
            }
            return result
        }
        roundCache = (context, keys, index)
        return index
    }

    func begin(invite: MeetingInvite?, replay: Bool, context: MeetingContext = .general) {
        update = nil
        currentContext = replay ? .general : context
        saveCount = 0
        partStartIndex = 0
        transcript = MeetingLiveTranscript()
        record = MeetingRecord(title: title, notes: draft.notes, input: replay ? "Practice audio" : settings.input,
                               model: settings.engine, invite: settings.includeInvite ? invite : nil)
        let name = settings.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty && !replay && settings.microphone && settings.system { record?.speakerNames = ["mic": String(name.prefix(80))] }
        schedule(immediate: true)
    }

    @discardableResult
    func receive(_ turn: MeetingUtterance, spokenAt: Date? = nil) -> MeetingTurn? {
        guard let status = record?.status, ["listening", "stopping"].contains(status) else { return nil }
        transcriptRevision &+= 1
        let existing = record?.segments.dropFirst(partStartIndex).lastIndex { transcript.matches($0, turn) }
        var moved = false
        if let index = existing, let row = record?.segments[index] {
            moved = transcript.revise(row, with: turn)
            if turn.text.isEmpty { record?.segments.remove(at: index) }
            else {
                if moved {
                    record?.segments[index].offset = turn.offset
                    record?.segments[index].spokenAt = spokenAt
                }
                record?.segments[index].text = turn.text
                record?.segments[index].final = turn.final
                record?.segments[index].speaker = turn.speaker
                record?.segments[index].overlap = turn.overlap
            }
        } else if !turn.text.isEmpty {
            let sequence = (record?.segments.last?.sequence ?? -1) + 1
            record?.segments.append(.init(text: turn.text, final: turn.final, offset: turn.offset, sequence: sequence,
                                           track: turn.track, speaker: turn.speaker, overlap: turn.overlap, spokenAt: spokenAt))
            if let row = record?.segments.last { transcript.revise(row, with: turn) }
        }
        schedule(immediate: turn.final)
        guard let turns = record?.segments, let index = existing ?? (turn.text.isEmpty ? nil : turns.indices.last) else { return nil }
        transcript.update(turns, at: index, moved: moved)
        return turn.text.isEmpty ? nil : turns[index]
    }

    func setPaused(_ paused: Bool) {
        guard record?.isUnfinished == true else { return }
        if !paused { partStartIndex = record?.segments.count ?? 0 }
        record?.status = paused ? "paused" : "listening"
        schedule(immediate: true)
    }

    func name(_ turn: MeetingTurn, as value: String, allLines: Bool = false) {
        guard !editingSaved, let stored = record?.segments.first(where: { $0.id == turn.id }), stored.final,
              let key = record?.speakerKey(for: stored, allLines: allLines) else { return }
        let name = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var names = record?.speakerNames ?? [:]
        // A group edit includes the selected line, but other lines that
        // the user explicitly corrected must keep their individual names.
        if allLines, let single = record?.speakerKey(for: stored), key != single { names[single] = nil }
        names[key] = name.isEmpty ? nil : String(name.prefix(80))
        guard names != (record?.speakerNames ?? [:]) else { return }
        record?.speakerNames = names.isEmpty ? nil : names
        onAudienceChange?()
        updateRecord()
    }

    func saveNotes(_ notes: MeetingGeneratedNotes, for id: String) {
        guard !editingSaved, record?.id == id else { return }
        record?.generatedNotes = notes
        updateRecord()
    }

    private func updateRecord() {
        guard let record else { return }
        if let index = history.firstIndex(where: { $0.id == record.id }) { history[index] = record }
        schedule(immediate: true)
    }

    func finish(failed: Bool) async {
        guard record != nil else { return }
        performance.metrics.event("Finished live transcript", [
            "short_replies": transcript.shortCount, "reordered": transcript.reordered, "show_all": transcript.showAll ? 1 : 0
        ], stage: .transcription)
        transcript = MeetingLiveTranscript()
        // A recognizer can leave individual lines as drafts even after a normal stop.
        // Keep those lines visibly provisional without reporting a capture failure.
        record?.status = failed ? "interrupted" : "complete"
        record?.endedAt = ISO8601DateFormatter().string(from: Date())
        if var value = record {
            value.segments.sort { $0.offset < $1.offset }
            for i in value.segments.indices { value.segments[i].sequence = i }
            record = value
        }
        schedule(immediate: true)
        await flush()
        if !critical { await reload() }
    }

    func newDraft() {
        guard record?.isUnfinished != true, !critical, !recovering else { return }
        record = nil
        draft = empty
        selection = nil
    }

    private func schedule(immediate: Bool = false) {
        guard prepared, !readError else { return }
        dirty = true
        saved = false
        revision += 1
        if immediate {
            delayed?.cancel()
            delayed = nil
            startWriter()
        } else if delayed == nil {
            delayed = Task {
                do { try await Task.sleep(for: .milliseconds(170)) } catch { return }
                delayed = nil
                startWriter()
            }
        }
    }

    private func startWriter() {
        guard writing == nil, dirty else { return }
        writing = Task {
            while dirty {
                dirty = false
                let before = revision
                let snapshot = record
                let start = MeetingMetrics.now
                do {
                    let ok: Bool
                    if let snapshot {
                        let version = try await archive.save(snapshot, context: currentContext.name.isEmpty ? nil : currentContext)
                        ok = version != nil
                        if !snapshot.isUnfinished, let version {
                            groups.assign(currentContext, to: version, replacing: versions[snapshot.id])
                            versions[snapshot.id] = version
                        }
                        if savedDraft != empty {
                            try await archive.draft(empty)
                            savedDraft = empty
                        }
                    } else {
                        var value = draft
                        // Auto-filled invite data is transient until an actual meeting begins.
                        if !value.edited { value.title = "" }
                        try await archive.draft(value)
                        savedDraft = value
                        ok = true
                    }
                    let ms = MeetingMetrics.elapsed(start)
                    performance.record(.saving, ms, warnAbove: 250)
                    saveCount += 1
                    if saveCount == 1 || saveCount.isMultiple(of: 25) || snapshot?.isUnfinished == false {
                        performance.metrics.event("Saved local snapshot", ["writes": saveCount, "elapsed_ms": ms,
                            "segments": snapshot?.segments.count ?? 0, "published": ok ? 1 : 0], stage: .saving)
                    }
                    if !ok {
                        if !recovering { performance.metrics.event("Destination unavailable. Kept a recovery copy", stage: .saving, level: .error) }
                        recovering = true
                        scheduleRetry()
                    } else if recovering || critical {
                        performance.metrics.event("Recovered meeting save", stage: .saving)
                        recovering = false
                    }
                    critical = false
                    saved = ok && before == revision
                } catch {
                    saved = false
                    if !critical {
                        critical = true
                        performance.metrics.event("Couldn’t write a private recovery copy. Stopping capture", ["elapsed_ms": MeetingMetrics.elapsed(start)],
                                                  stage: .saving, level: .critical, error: error)
                        onFailure?()
                    }
                    break
                }
            }
            writing = nil
        }
    }

    func flush() async {
        delayed?.cancel()
        delayed = nil
        startWriter()
        await writing?.value
    }

    func retrySave() async {
        guard !busy else { return }
        if critical || (recovering && record?.isUnfinished == true) {
            dirty = true
            await flush()
        }
        if record?.isUnfinished != true { await reload() }
    }

    private func scheduleRetry() {
        guard retry == nil else { return }
        retry = Task {
            while (recovering || pending > 0) && (pending == 0 || pending > conflicts) {
                do { try await Task.sleep(for: .seconds(2)) } catch { break }
                if critical { break }
                if (recovering || pending > 0) && (pending == 0 || pending > conflicts) { await retrySave() }
            }
            retry = nil
        }
    }

    func keepLocally() async {
        guard !critical, !busy, record?.isUnfinished != true, pending > 0, writing == nil else { return }
        busy = true
        do {
            let count = try await archive.keepLocally()
            if count > 0 && recovering && !dirty && !critical && writing == nil { saved = true }
            recovering = false
            pending = 0
            conflicts = 0
            update = MeetingUpdate(.success, "Recovery files kept separately on this Mac. Review them in Settings under Meeting folder.")
            performance.metrics.event("Kept recovery files separately", ["files": count], stage: .saving)
        } catch {
            update = MeetingUpdate(.failure, "Couldn’t move the remaining recovery files. Check free space and retry.")
            performance.metrics.event("Couldn’t keep recovery files separately", stage: .saving, level: .error, error: error)
        }
        busy = false
        await reload()
    }

    var filteredHistory: [MeetingRecord] {
        guard !query.isEmpty else { return history }
        return history.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.notes.localizedCaseInsensitiveContains(query) ||
            context(for: $0).label.localizedCaseInsensitiveContains(query) ||
            $0.generatedNotes?.text.localizedCaseInsensitiveContains(query) == true ||
            $0.segments.contains { $0.text.localizedCaseInsensitiveContains(query) }
        }
    }

    func selected(in list: [MeetingRecord]) -> MeetingRecord? {
        list.first(where: { $0.id == selection?.id }) ?? list.first
    }

    func snapshot(for item: MeetingRecord) -> MeetingSnapshot? {
        guard !blocked, saved, preview == nil, record?.isUnfinished != true, !item.isUnfinished,
              let version = versions[item.id] else { return nil }
        return MeetingSnapshot(meeting: item, version: version)
    }

    private func canEdit(_ target: MeetingSnapshot) -> Bool {
        snapshot(for: target.meeting)?.version == target.version && history.contains(target.meeting) &&
            (record?.id != target.id || record == target.meeting)
    }

    func rename(_ target: MeetingSnapshot, to value: String) async throws {
        guard canEdit(target), groups.loaded, let index = history.firstIndex(where: { $0.id == target.id }) else {
            performance.metrics.event("Skipped a stale meeting rename", stage: .saving, level: .warning)
            throw MeetingFailure("This meeting or its save status changed. Review History and try again.")
        }
        busy = true
        editingSaved = true
        defer { busy = false; editingSaved = false }
        let start = MeetingMetrics.now
        let group = context(for: target.meeting)
        let selectedID = selected(in: filteredHistory)?.id
        do {
            let updated = try await archive.rename(target, to: value)
            invalidateRounds()
            history[index] = updated.meeting
            versions[target.id] = updated.version
            groups.assign(group, to: updated.version, replacing: target.version)
            if record?.id == target.id {
                record = updated.meeting
                currentContext = context(for: updated.meeting)
                // A finished meeting has no draft on disk. Updating its heading must not create one.
                loading = true
                draft.title = updated.meeting.title
                draft.edited = true
                loading = false
            }
            if selectedID == target.id {
                selection = updated.meeting
                if !filteredHistory.contains(where: { $0.id == target.id }) { query = "" }
            }
            let elapsed = MeetingMetrics.elapsed(start)
            performance.record(.saving, elapsed, warnAbove: 500)
            update = MeetingUpdate(.success, "Meeting title updated.")
            performance.metrics.event("Renamed saved meeting", ["elapsed_ms": elapsed, "group_kept": context(for: updated.meeting) == group ? 1 : 0], stage: .saving)
        } catch {
            performance.metrics.event("Couldn’t rename saved meeting", ["elapsed_ms": MeetingMetrics.elapsed(start)], stage: .saving, level: .error, error: error)
            throw error
        }
    }

    func trash(_ target: MeetingSnapshot, move: @escaping MeetingArchive.MoveToTrash) async -> Bool {
        let id = target.meeting.id
        guard canEdit(target) else {
            update = MeetingUpdate(.removalFailed, "The meeting or its save status changed. Review it in History and try again.")
            performance.metrics.event("Skipped a stale meeting deletion", stage: .saving, level: .warning)
            return false
        }
        busy = true
        invalidateRounds()
        editingSaved = true
        if update?.kind == .removalFailed { update = nil }
        defer { busy = false; editingSaved = false }
        let start = MeetingMetrics.now
        do {
            try await archive.trash(target, move: move)
            let visible = filteredHistory
            if selected(in: visible)?.id == id, let index = visible.firstIndex(where: { $0.id == id }) {
                selection = visible.dropFirst(index + 1).first ?? visible.prefix(index).last
            } else if selection?.id == id { selection = nil }
            history.removeAll { $0.id == id }
            groups.assign(.general, to: target.version)
            versions[id] = nil
            let elapsed = MeetingMetrics.elapsed(start)
            performance.record(.saving, elapsed, warnAbove: 500)
            update = MeetingUpdate(.success, "Meeting moved to Trash.")
            performance.metrics.event("Moved saved meeting to Trash", ["elapsed_ms": elapsed, "remaining": history.count], stage: .saving)
            return true
        } catch {
            update = MeetingUpdate(.removalFailed, (error as? MeetingFailure)?.message ?? "Couldn’t move this meeting to Trash. Check that the folder is available and writable.")
            performance.metrics.event("Couldn’t move saved meeting to Trash", ["elapsed_ms": MeetingMetrics.elapsed(start)], stage: .saving, level: .error, error: error)
            return false
        }
    }

    func inspect(_ folder: URL) async {
        guard !blocked, record?.isUnfinished != true else { return }
        busy = true
        defer { busy = false }
        preview = nil
        do {
            let result = try await archive.preview(folder)
            preview = result
            performance.metrics.event("Previewed legacy meetings", ["new": result.records.count, "duplicates": result.duplicates,
                "conflicts": result.conflicts, "unreadable": result.unreadable], stage: .saving)
        } catch {
            update = MeetingUpdate(.failure, "Couldn’t open this folder. Choose the original Meeting Helper folder or a copy.")
            performance.metrics.event("Couldn’t preview legacy meetings", stage: .saving, level: .warning, error: error)
        }
    }

    func importMeetings() async {
        guard let preview, !blocked, record?.isUnfinished != true else { return }
        busy = true
        do {
            try await archive.importRecords(preview.records)
            performance.metrics.event("Imported legacy meetings", ["count": preview.records.count], stage: .saving)
            update = MeetingUpdate(.success, "Imported \(meetingCount(preview.records.count, "meeting")). No originals were changed.")
        } catch {
            update = MeetingUpdate(.failure, "Import stopped. Review saved meetings before retrying. Originals are unchanged.")
            performance.metrics.event("Import stopped before completion", stage: .saving, level: .error, error: error)
        }
        self.preview = nil
        busy = false
        await reload()
    }

    func changeFolder(_ folder: URL, copyExisting: Bool = true) async {
        guard !blocked, record?.isUnfinished != true, copyExisting || (historyUnavailable && record == nil) else { return }
        busy = true
        invalidateRounds()
        do {
            try await archive.change(to: folder, copyExisting: copyExisting) { [self] identity in
                // Copying can take a while. Commit the destination alongside
                // the latest preferences, including any opt-outs made meanwhile.
                var updated = settings
                updated.folder = folder.path
                updated.folderID = identity
                try files.store(updated, in: "settings.json")
                loading = true
                settings = updated
                loading = false
            }
            update = MeetingUpdate(.success, copyExisting ? "Meeting folder changed. Copies verified." : "Meeting folder changed. Previous meetings are still in the original folder.")
            performance.metrics.event("Changed meeting destination", ["copied": copyExisting ? history.count : 0], stage: .saving)
        } catch {
            update = MeetingUpdate(.failure, (error as? MeetingFailure)?.message ?? "Couldn’t copy all meetings. The original folder is still selected.")
            performance.metrics.event("Couldn’t change the Meetings folder", stage: .saving, level: .error, error: error)
        }
        busy = false
        await reload()
    }
}
