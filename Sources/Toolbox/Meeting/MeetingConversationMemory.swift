import Foundation

/// Session-local excerpts. Only settled speech is indexed. The UUID still points
/// to the original transcript row even when its text spans several decoder passes.
struct MeetingConversationMemory {
    private struct Entry {
        let id: String
        let through: Double
        let excerpt: MeetingExcerpt
        let terms: Set<String>
        let routingText: String
        let words: Set<Substring>
        let needsName: Bool

        init(_ speech: MeetingSpokenTurn) {
            let turn = speech.turn
            id = turn.id
            through = speech.through
            let offset = turn.offset
            let label = speech.label + " · " + meetingClock(offset)
            // For very long explanations keep the conclusion as well as the
            // opening. Do not join the halves into a new claim.
            let text = turn.text.count <= 1_600 ? turn.text : String(turn.text.prefix(750)) + " … " + turn.text.suffix(840)
            let source = MeetingExcerpt.SpokenSource(segmentIDs: speech.segmentIDs, speaker: speech.label, offset: offset, user: speech.role == .user)
            excerpt = .init(kind: .conversation, label: label, text: String(text), speech: source)
            terms = MeetingLookup.terms(excerpt.text)
            // A name can fall outside the excerpt. Index the original address
            // once, locally, without changing what can appear in a request.
            routingText = source.user ? "" : speech.routingText
            words = Set(MeetingTopic.normalized(routingText).split(separator: " "))
            needsName = !source.user && MeetingQuestion.route(routingText, name: "", others: [], group: false, remote: true, overlap: false) != .skip
        }
    }

    private var entries = [Entry]()
    // A silent model decision can select an original turn for future recall.
    // Keep only row IDs, never a generated summary or a predicted answer.
    private var important = [String]()

    mutating func highlight(_ id: String) {
        important.removeAll { $0 == id }
        important.append(id)
        if important.count > 8 { important.removeFirst() }
        prepared = nil
    }

    private struct Selection {
        let id: String
        let through: Double
        let terms: Set<String>
        let active: String?
        let matches: [MeetingExcerpt]
    }
    private var prepared: Selection?

    func contains(_ id: String) -> Bool { entries.contains { $0.id == id } }

    func excluded(by audience: MeetingAudience) -> Set<String> {
        let names = audience.firstNames
        return Set(entries.compactMap { entry in
            if names.isDisjoint(with: entry.words) { return audience.requireName && entry.needsName ? entry.id : nil }
            return audience.keepsAsContext(entry.routingText) ? nil : entry.id
        })
    }

    mutating func removeAll(_ ids: Set<String>) {
        entries.removeAll { ids.contains($0.id) }
        important.removeAll(where: ids.contains)
        prepared = nil
    }

    mutating func remove(_ id: String) {
        if let index = entries.lastIndex(where: { $0.id == id }) {
            entries.remove(at: index)
            prepared = nil
        }
    }

    mutating func remember(_ speech: MeetingSpokenTurn) {
        guard speech.turn.final, speech.turn.overlap != true, !speech.turn.isShortReply else { return }
        let item = Entry(speech)
        remove(item.id)
        let index = entries.lastIndex { $0.through <= item.through }.map { $0 + 1 } ?? 0
        entries.insert(item, at: index)
        if entries.count > 1_024, let oldest = entries.firstIndex(where: { !important.contains($0.id) }) {
            entries.remove(at: oldest)
        }
        prepared = nil
    }

    /// Prepare matches as speech grows. The score selects evidence, never whether to help.
    /// Include adjacent replies so a correction or a short answer survives with its question.
    mutating func context(for speech: MeetingSpokenTurn, active: String? = nil) -> [MeetingExcerpt] {
        let turn = speech.turn
        let terms = MeetingLookup.terms(turn.text)
        if let prepared, prepared.id == turn.id, prepared.through == speech.through, prepared.terms == terms, prepared.active == active { return prepared.matches }
        let eligible = entries.indices.filter { entries[$0].through <= speech.through && entries[$0].id != turn.id }
        let recent = eligible.suffix(8)
        var selected = Set(recent)
        for index in eligible where entries[index].id == active || important.contains(entries[index].id) { selected.insert(index) }
        let topic = recent.suffix(2).reduce(terms) { $0.union(entries[$1].terms) }
        let matches = eligible.dropLast(recent.count).compactMap { index -> (index: Int, score: Int)? in
            let words = entries[index].terms
            let score = words.reduce(0) { total, word in
                total + (terms.contains(word) ? 3 : topic.contains(word) ? 1 : 0)
            }
            return score == 0 ? nil : (index, score)
        }.sorted { $0.score == $1.score ? $0.index > $1.index : $0.score > $1.score }
        // Also keep the most recent reference even if a now-superseded plan matched more terms.
        var evidence = Set(matches.prefix(4).map(\.index))
        if let latest = matches.map(\.index).max() { evidence.insert(latest) }
        for index in evidence {
            selected.insert(index)
            if let next = eligible.first(where: { $0 > index }) { selected.insert(next) }
        }
        let result = selected.sorted().map { entries[$0].excerpt }
        prepared = Selection(id: turn.id, through: speech.through, terms: terms, active: active, matches: result)
        return result
    }
}

extension MeetingSpokenTurn {
    var label: String {
        switch role {
        case .user: "You"
        case .caller: turn.label
        case .unknown: turn.speaker.map { "Unknown speaker \($0)" } ?? "Unknown speaker"
        }
    }
}
