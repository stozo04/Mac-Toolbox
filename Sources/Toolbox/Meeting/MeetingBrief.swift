import CryptoKit
import Foundation

/// This value is the only historical input to the live Assistant. Prepare it once at
/// approval. Neither a new file nor a change to a saved meeting can join it later.
struct MeetingBrief: Equatable, Sendable {
    let group: MeetingContext
    let items: [MeetingExcerpt]
    static let limit = 400_000

    static func serialize(_ payload: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
        guard let text = String(data: data, encoding: .utf8) else { throw MeetingFailure("Couldn’t encode the meeting context.") }
        return text
    }

    func prefix() throws -> String {
        let rows = items.enumerated().map { ["id": "D\($0.offset + 1)", "kind": $0.element.kind.rawValue, "text": $0.element.text] }
        let category = group.kind == .general ? "Personal" : group.kind.rawValue
        let value = try Self.serialize(["meeting_type": category, "group": items.isEmpty ? "" : group.name, "sources": rows] as [String: Any])
        guard value.utf8.count <= Self.limit else { throw MeetingFailure("That selection is too large. Deselect some sources and try again.") }
        return value
    }
}

/// One short-lived view of the exact text being offered. Keys are valid only for this review.
@MainActor @Observable
final class MeetingSourceReview {
    let projects: MeetingProjectFiles
    private let performance: MeetingPerformance
    private(set) var group = MeetingContext.general
    private(set) var companies = [MeetingContext]()
    var expanded = false
    var includePractice = true { didSet { measure() } }

    enum Choice: Hashable {
        case saved(MeetingExcerpt.Kind, String)
        case file(MeetingContext, String)
        case document(MeetingFolderScan.Identity, String)
    }

    // A lazy row can outlive its group. Keep the reviewed text with the row, and
    // never let a delayed action change a different source in the same position.
    struct Row: Identifiable {
        let id = UUID()
        let source: MeetingExcerpt
        var savedID: String?
        var attachments = Set<MeetingFolderScan.Identity>()
        var links = [MeetingContext: MeetingFolderScan.Identity]()
        var detachedExclusions = [MeetingFolderScan.Identity: MeetingContext]()

        var choices: Set<Choice> {
            if let savedID { return [.saved(source.kind, savedID)] }
            var keys = Set(links.keys.map { Choice.file($0.scopeKey, source.label) })
            for parent in attachments.union(links.values) { keys.insert(.document(parent, source.label)) }
            return keys
        }

        var label: String {
            let scope = links[.interview] != nil ? MeetingContext.interview : links.keys.first
            guard let folder = scope, folder.kind == .interview else { return source.label }
            return folder.reviewName + " / " + source.label
        }
    }

    private(set) var items = [Row]()
    private(set) var excluded = Set<UUID>()
    private(set) var size = 0
    private(set) var reading = false
    private(set) var warning: String?
    private var omitted = Set<Choice>()
    // Keep only an opt-in fingerprint across a cancelled scan, never the text.
    private struct Recheck {
        let scope: MeetingContext
        let digest: SHA256.Digest
        let choices: Set<Choice>
    }
    private var rechecked = [Choice: Recheck]()
    private var task: Task<Void, Never>?
    private var generation = UUID()

    init(_ files: MeetingFiles, performance: MeetingPerformance) {
        projects = MeetingProjectFiles(files, performance: performance)
        self.performance = performance
    }

    var practiceCount: Int { items.count { $0.source.kind == .practice } }
    var visibleRows: [Row] { includePractice ? items : items.filter { $0.source.kind != .practice } }
    var chosen: MeetingBrief { MeetingBrief(group: group, items: visibleRows.compactMap { excluded.contains($0.id) ? nil : $0.source }) }
    var count: Int { visibleRows.count { !excluded.contains($0.id) } }
    var tooLarge: Bool { size > MeetingBrief.limit }

    func select(_ row: Row, _ include: Bool) {
        guard let current = visibleRows.first(where: { $0.id == row.id }) else { return }
        if include {
            excluded.remove(current.id)
            omitted.subtract(current.choices)
            for (parent, scope) in current.detachedExclusions {
                let document = Choice.document(parent, current.source.label)
                let digest = SHA256.hash(data: Data(current.source.text.utf8))
                rechecked[document] = Recheck(scope: scope, digest: digest, choices: current.choices.union([document]))
            }
        } else {
            excluded.insert(current.id)
            omit(current.choices)
        }
        measure()
    }

    private func omit(_ choices: Set<Choice>) {
        omitted.formUnion(choices)
        // A newer exclusion of either copy supersedes a pending opt-in.
        for (document, prior) in rechecked where !prior.choices.isDisjoint(with: choices) {
            omitted.insert(document)
            rechecked[document] = nil
        }
    }

    private func measure() {
        guard count > 0 else { size = 0; return }
        let raw = chosen.items.reduce(0) { $0 + $1.text.utf8.count }
        size = raw > MeetingBrief.limit ? raw : ((try? chosen.prefix().utf8.count) ?? MeetingBrief.limit + 1)
    }

    func clear() {
        omitted = []
        rechecked = [:]
        reset(for: .general)
        includePractice = true
    }

    // A linked résumé can be offered again when the user chooses a company.
    // Remember exclusions until this review is dismissed, without retaining
    // the text of a document or a saved meeting from a different group.
    private func reset(for selection: MeetingContext) {
        task?.cancel()
        generation = UUID()
        task = nil
        reading = false
        items = []
        companies = []
        expanded = false
        excluded = []
        size = 0
        warning = nil
        group = selection
    }

    private func sources(facts: [MeetingFact], practice: [MeetingReference], history: [MeetingRecord]) -> [Row] {
        var items = [Row]()
        for item in facts where group.includes(company: item.company) {
            items.append(Row(source: .init(kind: .fact, label: item.topic, text: item.fact), savedID: item.id.uuidString))
        }
        for entry in practice where group.includes(company: entry.company) {
            let text = entry.question.isEmpty ? entry.text : entry.question + "\n" + entry.text
            items.append(Row(source: .init(kind: .practice, label: entry.title, text: text), savedID: entry.id.uuidString))
        }
        guard group.kind != .general, !group.name.isEmpty else { return items }
        for record in MeetingRecord.newestFirst(history) where !record.isUnfinished {
            let date = String(record.startedAt.prefix(10))
            func append(_ text: String, _ kind: MeetingExcerpt.Kind) {
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                items.append(Row(source: .init(kind: kind, label: record.title + " · " + date, text: date + "\n" + text), savedID: record.id))
            }
            append(record.notes, .notes)
            if let summary = record.generatedNotes, summary.matches(record) { append(summary.text, .summary) }
            let lines = record.segments.filter(\.final).map { record.sourceLabel(for: $0) + ": " + $0.text }
            append(lines.joined(separator: "\n"), .transcript)
        }
        return items
    }

    func open(_ selection: MeetingContext, facts: [MeetingFact], practice: [MeetingReference], checking history: Task<[MeetingRecord], Never>?) {
        guard let history else {
            open(selection, facts: facts, practice: practice, history: [])
            return
        }
        reset(for: selection)
        reading = true
        let id = generation
        task = Task { [weak self] in
            let checked = await history.value
            guard let self, id == generation, !Task.isCancelled else { return }
            open(selection, facts: facts, practice: practice, history: checked)
        }
    }

    func open(_ selection: MeetingContext, facts: [MeetingFact], practice: [MeetingReference], history: [MeetingRecord]) {
        reset(for: selection)
        items = sources(facts: facts, practice: practice, history: history)
        excluded = Set(items.filter { !omitted.isDisjoint(with: $0.choices) }.map(\.id))
        measure()
        guard projects.folder(for: selection) != nil else { return }
        scan(urls: nil, group: selection)
    }

    func add(_ urls: [URL], includeExisting: Bool = true) {
        guard !reading, !urls.isEmpty else { return }
        expanded = true
        if !includeExisting {
            excluded = Set(items.map(\.id))
            omit(Set(items.flatMap(\.choices)))
            measure()
        }
        scan(urls: urls, group: group)
    }

    /// Changing a folder must not re-enable a manually excluded item or drop a one-off file.
    func changeFolder(_ url: URL?) {
        guard !reading, projects.set(url, for: group) else { return }
        items.removeAll { !$0.links.isEmpty && $0.attachments.isEmpty }
        for index in items.indices where !items[index].links.isEmpty {
            if excluded.contains(items[index].id) {
                for (folder, parent) in items[index].links {
                    items[index].detachedExclusions[parent] = folder.scopeKey
                }
            }
            items[index].links.removeAll()
        }
        companies = []
        excluded.formIntersection(items.map(\.id))
        warning = nil
        measure()
        if url != nil {
            expanded = true
            scan(urls: nil, group: group)
        }
    }

    // Equal documents share a checkbox. An exclusion on any copy must
    // follow every identity represented by that row across group changes.
    private func merge(_ source: MeetingExcerpt, parent: MeetingFolderScan.Identity, folder: MeetingContext?) {
        let index = items.firstIndex { $0.source == source } ?? items.endIndex
        if index == items.endIndex { items.append(Row(source: source)) }
        applyRecheck(source, parent: parent, folder: folder)
        if let folder {
            items[index].detachedExclusions[parent] = nil
            items[index].links[folder] = parent
        } else {
            items[index].attachments.insert(parent)
        }
        let row = items[index]
        if excluded.contains(row.id) || !omitted.isDisjoint(with: row.choices) {
            excluded.insert(row.id)
            omit(row.choices)
        }
    }

    // Add Files can bring back the original before its folder returns. Only a
    // matching folder scan can also clear the old scope's exclusion.
    private func applyRecheck(_ source: MeetingExcerpt, parent: MeetingFolderScan.Identity, folder: MeetingContext?) {
        let document = Choice.document(parent, source.label)
        guard let prior = rechecked[document] else { return }
        guard prior.digest == SHA256.hash(data: Data(source.text.utf8)), folder == nil || folder?.scopeKey == prior.scope else {
            omit([document])
            return
        }
        omitted.remove(document)
        if folder != nil {
            omitted.remove(.file(prior.scope, source.label))
            rechecked[document] = nil
        }
    }

    private func scan(urls: [URL]?, group selection: MeetingContext) {
        let id = generation
        reading = true
        task = Task { [weak self, projects] in
            let start = MeetingMetrics.now
            do {
                let scan: MeetingFolderScan
                if let urls {
                    let worker = Task.detached(priority: .userInitiated) { try MeetingFolderScan.picked(urls) }
                    scan = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                } else {
                    scan = try await projects.scan(for: selection)
                }
                guard !Task.isCancelled, let self, id == generation else { return }
                reading = false
                if urls == nil { companies = scan.companies }
                for (index, document) in scan.documents.enumerated() {
                    let scope = index < scan.sharedCount ? MeetingContext.interview : selection
                    merge(document.source, parent: document.parent, folder: urls == nil ? scope : nil)
                }
                measure()
                var reasons = [String]()
                if scan.skipped > 0 { reasons.append("\(scan.skipped) unsupported") }
                if scan.unreadable > 0 { reasons.append("\(scan.unreadable) unreadable or too large") }
                if scan.restricted > 0 { reasons.append("\(scan.restricted) may contain credentials") }
                if scan.reserved > 0 { reasons.append("\(scan.reserved) linked to Work") }
                if !reasons.isEmpty { warning = "Skipped " + reasons.joined(separator: ", ") + "." }
                let elapsed = MeetingMetrics.elapsed(start)
                performance.record(.documents, elapsed, warnAbove: 1_500)
                performance.metrics.event("Read selected meeting files", ["files": scan.documents.count, "skipped": scan.skipped, "unreadable": scan.unreadable,
                    "restricted": scan.restricted, "elapsed_ms": elapsed], stage: .documents, level: scan.unreadable > 0 || scan.restricted > 0 ? .warning : .info)
            } catch {
                guard !Task.isCancelled, let self, id == generation else { return }
                reading = false
                warning = (error as? MeetingFailure)?.message ?? "No files included. Check the folder or choose it again."
                performance.metrics.event("Couldn’t read the selected folder", stage: .documents, level: .error, error: error)
            }
        }
    }
}
