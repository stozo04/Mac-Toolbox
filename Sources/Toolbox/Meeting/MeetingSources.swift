import Foundation

enum MeetingSourceImport {
    private struct Selection: Decodable {
        let topic: String?
        let fact: String
        let origin: String?
        let question: String?
        let company: String?
    }

    private static let invalid = MeetingFailure("Choose selected text, a profile JSON array or an unzipped conversations.json file.")

    static func load(_ url: URL) throws -> [MeetingFact] {
        let data = try MeetingFiles.data(at: url, limit: 100_000_000)
        if ["txt", "md"].contains(url.pathExtension.lowercased()) {
            guard let input = String(data: data, encoding: .utf8) else { throw invalid }
            let lines = input.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return lines.prefix(500).map { MeetingFact(topic: "Selected text", fact: String($0.prefix(8_000)), origin: "Local text") }
        }
        if let facts = try? JSONDecoder().decode([Selection].self, from: data) {
            return facts.prefix(500).map {
                MeetingFact(topic: String(($0.topic ?? "Imported fact").prefix(120)), fact: String($0.fact.prefix(8_000)),
                            origin: String(($0.origin ?? "Imported profile").prefix(160)), question: String(($0.question ?? "").prefix(1_600)), company: $0.company)
            }
        }
        guard let conversations = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw invalid }
        var selected: [MeetingFact] = []
        var ids = Set<String>()
        for chat in conversations {
            try Task.checkCancellation()
            guard let mapping = chat["mapping"] as? [String: [String: Any]] else { continue }
            // Follow the visible branch. Do not suggest old versions of edited messages.
            var node = chat["current_node"] as? String
            var visited = Set<String>()
            while let key = node, visited.insert(key).inserted, let value = mapping[key] {
                node = value["parent"] as? String
                guard let message = value["message"] as? [String: Any], let author = message["author"] as? [String: Any],
                      author["role"] as? String == "user", let content = message["content"] as? [String: Any],
                      content["content_type"] as? String == "text", let parts = content["parts"] as? [String],
                      ids.insert(key).inserted else { continue }
                let text = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let title = String((chat["title"] as? String ?? "ChatGPT export").prefix(120))
                let created = (message["create_time"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date()
                selected.append(.init(topic: title, fact: String(text.prefix(8_000)), origin: "ChatGPT · My message", date: created))
                if selected.count >= 500 { return selected }
            }
        }
        guard !selected.isEmpty else { throw invalid }
        return selected
    }
}

@MainActor @Observable
final class MeetingSources {
    private let files: MeetingFiles
    private let coach: MeetingCoach
    private(set) var facts = [MeetingFact]()
    private(set) var candidates = [MeetingFact]()
    private(set) var error: String?
    private(set) var busy = false
    var edit: MeetingFact?
    var search = ""
    private var loaded = false
    private(set) var revision = 0

    init(files: MeetingFiles, coach: MeetingCoach) {
        self.files = files
        self.coach = coach
    }

    func load() {
        do {
            let saved = try files.read("reviewed.json", fallback: [MeetingFact]())
            guard Set(saved.map(\.id)).count == saved.count else { throw MeetingFailure("The saved profile has duplicate entries.") }
            facts = saved
            loaded = true
        } catch {
            self.error = "Couldn’t read your saved profile. The original file is unchanged."
            coach.performance.metrics.event("Couldn’t open the local profile", level: .error, error: error)
        }
    }

    func preview(_ url: URL) async {
        busy = true
        dismiss()
        error = nil
        defer { busy = false }
        do {
            let selected = try await Task.detached(priority: .userInitiated) { try MeetingSourceImport.load(url) }.value
            let known = Set(facts.map(\.fact))
            candidates = selected.filter { !known.contains($0.fact) }
            search = ""
            if candidates.isEmpty { error = "No new details to review." }
            coach.performance.metrics.event("Opened profile review", ["candidates": candidates.count])
        } catch {
            self.error = (error as? MeetingFailure)?.message ?? "Couldn’t read this file. Select an unzipped JSON or text file."
            coach.performance.metrics.event("Couldn’t preview a local profile", level: .warning, error: error)
        }
    }

    func dismiss() { candidates = []; search = ""; edit = nil }

    func save(_ item: MeetingFact) {
        var fact = item
        fact.fact = fact.fact.trimmingCharacters(in: .whitespacesAndNewlines)
        fact.topic = fact.topic.trimmingCharacters(in: .whitespacesAndNewlines)
        fact.question = fact.question.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = MeetingContext.clean(fact.company)
        guard group.count <= 80 else { error = "Use up to 80 characters for the company."; return }
        fact.company = group.isEmpty ? nil : group
        guard !fact.fact.isEmpty, !fact.topic.isEmpty, fact.fact.count <= 1_200, fact.topic.count <= 120,
              !fact.origin.isEmpty, fact.origin.count <= 160, fact.question.count <= 1_600 else {
            error = "Give the fact a short title and source. Keep each fact under 1,201 characters."
            return
        }
        let same = MeetingTopic.normalized(fact.question)
        if facts.contains(where: {
            $0.id != fact.id && $0.company?.lowercased() == fact.company?.lowercased() &&
                ((!same.isEmpty && MeetingTopic.normalized($0.question) == same) || $0.fact == fact.fact)
        }) {
            error = "This detail or question already exists. Edit the existing fact to correct it."
            return
        }
        guard facts.count < 500 || facts.contains(where: { $0.id == fact.id }) else { error = "Keep up to 500 reviewed facts."; return }
        let updated = [fact] + facts.filter { $0.id != fact.id }
        if store(updated, changed: fact.id) { candidates.removeAll { $0.id == fact.id }; edit = nil }
    }

    func remove(_ fact: MeetingFact) { _ = store(facts.filter { $0.id != fact.id }, changed: fact.id) }

    private func store(_ updated: [MeetingFact], changed: UUID) -> Bool {
        guard loaded else { error = "Resolve the saved profile error before saving."; return false }
        do {
            try files.store(updated, in: "reviewed.json")
            coach.changedSources()
            coach.clear()
            coach.shared.remove(changed)
            revision += 1
            facts = updated
            error = nil
            coach.performance.metrics.event("Updated reviewed facts", ["count": updated.count])
            return true
        } catch {
            self.error = "Couldn’t save your changes. Check free space and try again."
            coach.performance.metrics.event("Couldn’t save reviewed facts", level: .error, error: error)
            return false
        }
    }
}
