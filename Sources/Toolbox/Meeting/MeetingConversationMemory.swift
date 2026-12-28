import Foundation

/// Session-local excerpts. Only settled speech is indexed. The UUID still points
/// to the original transcript row even when its text spans several decoder passes.
struct MeetingConversationMemory {
    private struct Entry {
        let id: String
        let offset: Double
        let excerpt: MeetingExcerpt
        let terms: Set<String>

        init(_ speech: MeetingSpokenTurn) {
            let turn = speech.turn
            id = turn.id
            offset = turn.offset
            let label = speech.label + " · " + meetingClock(offset)
            // For very long explanations keep the conclusion as well as the
            // opening. Do not join the halves into a new claim.
            let text = turn.text.count <= 1_600 ? turn.text : String(turn.text.prefix(750)) + " … " + turn.text.suffix(840)
            let source = MeetingExcerpt.SpokenSource(segmentIDs: speech.segmentIDs, speaker: speech.label, offset: offset, user: speech.role == .user)
            excerpt = .init(kind: .conversation, label: label, text: String(text), speech: source)
            terms = MeetingLookup.terms(excerpt.text)
        }
    }

    private var entries = [Entry]()
    private var prepared: (id: String, terms: Set<String>, matches: [MeetingExcerpt])?

    mutating func remember(_ speech: MeetingSpokenTurn) {
        guard speech.turn.final, speech.turn.overlap != true, !speech.turn.isShortReply else { return }
        let item = Entry(speech)
        if let index = entries.lastIndex(where: { $0.id == item.id }) { entries.remove(at: index) }
        let index = entries.lastIndex { $0.offset <= item.offset }.map { $0 + 1 } ?? 0
        entries.insert(item, at: index)
        if entries.count > 1_024 { entries.removeFirst() }
        prepared = nil
    }

    /// Prepare matches as speech grows. The score selects evidence, never whether to help.
    /// Include adjacent replies so a correction or a short answer survives with its question.
    mutating func context(for speech: MeetingSpokenTurn) -> [MeetingExcerpt] {
        let turn = speech.turn
        let terms = MeetingLookup.terms(turn.text)
        if let prepared, prepared.id == turn.id, prepared.terms == terms { return prepared.matches }
        let eligible = entries.indices.filter { entries[$0].offset <= turn.offset && entries[$0].id != turn.id }
        let recent = eligible.suffix(8)
        var selected = Set(recent)
        let topic = recent.suffix(2).reduce(terms) { $0.union(entries[$1].terms) }
        let matches = eligible.dropLast(recent.count).compactMap { index -> (index: Int, score: Int)? in
            let words = entries[index].terms
            let score = words.intersection(terms).count * 2 + words.intersection(topic).count
            return score == 0 ? nil : (index, score)
        }.sorted { $0.score == $1.score ? $0.index > $1.index : $0.score > $1.score }
        // Also keep the most recent reference even if a now-superseded plan matched more terms.
        var evidence = Set(matches.prefix(4).map(\.index))
        if let latest = matches.map(\.index).max() { evidence.insert(latest) }
        for index in evidence {
            selected.insert(index)
            if eligible.contains(index + 1) { selected.insert(index + 1) }
        }
        let result = selected.sorted().map { entries[$0].excerpt }
        prepared = (turn.id, terms, result)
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
