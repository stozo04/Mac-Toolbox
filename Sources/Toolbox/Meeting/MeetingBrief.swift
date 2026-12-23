import Foundation

/// This value is the only historical input to the live Assistant. Prepare it once at
/// approval. Neither a new file nor a change to a saved meeting can join it later.
struct MeetingBrief: Equatable, Sendable {
    let group: MeetingContext
    let items: [MeetingExcerpt]
    static let limit = 400_000

    static func sources(for group: MeetingContext, facts: [MeetingFact], practice: [MeetingReference], history: [MeetingRecord]) -> [MeetingExcerpt] {
        var items = [MeetingExcerpt]()
        for item in facts where group.includes(company: item.company) {
            items.append(.init(kind: .fact, label: item.topic, text: item.fact))
        }
        for entry in practice where group.includes(company: entry.company) {
            let text = entry.question.isEmpty ? entry.text : entry.question + "\n" + entry.text
            items.append(.init(kind: .practice, label: entry.title, text: text))
        }
        guard group.kind != .general, !group.name.isEmpty else { return items }
        for record in MeetingRecord.newestFirst(history) where !record.isUnfinished {
            let date = String(record.startedAt.prefix(10))
            func append(_ text: String, _ kind: MeetingExcerpt.Kind) {
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                items.append(.init(kind: kind, label: record.title + " · " + date, text: date + "\n" + text))
            }
            append(record.notes, .notes)
            if let summary = record.generatedNotes, summary.matches(record) { append(summary.text, .summary) }
            let lines = record.segments.filter(\.final).map { $0.label + ": " + $0.text }
            append(lines.joined(separator: "\n"), .transcript)
        }
        return items
    }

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
    // A lazy row can outlive its group. Keep the reviewed text with the row, and
    // never let a delayed action change a different source in the same position.
    struct Row: Identifiable {
        let id = UUID()
        let source: MeetingExcerpt
        let projectFile: Bool
    }

    private(set) var items = [Row]()
    private(set) var excluded = Set<UUID>()
    private(set) var size = 0
    private(set) var reading = false
    private(set) var warning: String?
    private var excludedFilenames = Set<String>()
    private var task: Task<Void, Never>?
    private var generation = UUID()

    init(_ files: MeetingFiles, performance: MeetingPerformance) {
        projects = MeetingProjectFiles(files, performance: performance)
        self.performance = performance
    }

    var chosen: MeetingBrief { MeetingBrief(group: group, items: items.compactMap { excluded.contains($0.id) ? nil : $0.source }) }
    var count: Int { items.count - excluded.count }
    var tooLarge: Bool { size > MeetingBrief.limit }

    func select(_ row: Row, _ include: Bool) {
        guard items.contains(where: { $0.id == row.id }) else { return }
        if include { excluded.remove(row.id) } else { excluded.insert(row.id) }
        if row.projectFile {
            let name = row.source.label
            if include { excludedFilenames.remove(name) } else { excludedFilenames.insert(name) }
        }
        measure()
    }

    private func measure() {
        guard count > 0 else { size = 0; return }
        let raw = chosen.items.reduce(0) { $0 + $1.text.utf8.count }
        size = raw > MeetingBrief.limit ? raw : ((try? chosen.prefix().utf8.count) ?? MeetingBrief.limit + 1)
    }

    func clear() {
        task?.cancel()
        generation = UUID()
        task = nil
        reading = false
        items = []
        excludedFilenames = []
        excluded = []
        size = 0
        warning = nil
        group = .general
    }

    func open(_ selection: MeetingContext, facts: [MeetingFact], practice: [MeetingReference], checking history: Task<[MeetingRecord], Never>?) {
        guard let history else {
            open(selection, facts: facts, practice: practice, history: [])
            return
        }
        clear()
        group = selection
        reading = true
        let id = generation
        task = Task { [weak self] in
            let checked = await history.value
            guard let self, id == generation, !Task.isCancelled else { return }
            open(selection, facts: facts, practice: practice, history: checked)
        }
    }

    func open(_ selection: MeetingContext, facts: [MeetingFact], practice: [MeetingReference], history: [MeetingRecord]) {
        clear()
        group = selection
        items = MeetingBrief.sources(for: selection, facts: facts, practice: practice, history: history).map { Row(source: $0, projectFile: false) }
        measure()
        guard projects.folder(for: selection) != nil else { return }
        scan(urls: nil, group: selection)
    }

    func add(_ urls: [URL], includeExisting: Bool = true) {
        guard !reading, !urls.isEmpty else { return }
        if !includeExisting {
            excluded = Set(items.map(\.id))
            excludedFilenames.formUnion(items.filter(\.projectFile).map(\.source.label))
            measure()
        }
        scan(urls: urls, group: group)
    }

    /// Changing a folder must not re-enable a manually excluded item or drop a one-off file.
    func changeFolder(_ url: URL?) {
        guard !reading, projects.set(url, for: group) else { return }
        items.removeAll(where: \.projectFile)
        excluded.formIntersection(items.map(\.id))
        warning = nil
        measure()
        if url != nil { scan(urls: nil, group: group) }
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
                for item in scan.items where !items.contains(where: { $0.source == item }) {
                    let row = Row(source: item, projectFile: urls == nil)
                    if row.projectFile && excludedFilenames.contains(item.label) { excluded.insert(row.id) }
                    items.append(row)
                }
                measure()
                var reasons = [String]()
                if scan.skipped > 0 { reasons.append("\(scan.skipped) unsupported") }
                if scan.unreadable > 0 { reasons.append("\(scan.unreadable) unreadable or too large") }
                if scan.restricted > 0 { reasons.append("\(scan.restricted) may contain credentials") }
                if !reasons.isEmpty { warning = "Skipped " + reasons.joined(separator: ", ") + "." }
                let elapsed = MeetingMetrics.elapsed(start)
                performance.record(.documents, elapsed, warnAbove: 1_500)
                performance.metrics.event("Read selected project files", ["files": scan.items.count, "skipped": scan.skipped, "unreadable": scan.unreadable,
                    "restricted": scan.restricted, "elapsed_ms": elapsed], stage: .documents, level: scan.unreadable > 0 || scan.restricted > 0 ? .warning : .info)
            } catch {
                guard !Task.isCancelled, let self, id == generation else { return }
                reading = false
                warning = "No files included. Check the folder or choose it again."
                performance.metrics.event("Couldn’t read the selected work folder", stage: .documents, level: .error, error: error)
            }
        }
    }
}
