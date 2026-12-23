import Foundation

/// One snapshot per approval. New or edited entries never silently join a meeting in progress.
struct MeetingMaterials: Sendable {
    let context: MeetingContext
    let referenceRevision: Int
    let facts: [MeetingFact]
    let share: Bool
    let hasRounds: Bool
    let rounds: Task<MeetingRoundIndex, Never>

    init(context: MeetingContext, revision: Int, facts: [MeetingFact], hasRounds: Bool, rounds: Task<MeetingRoundIndex, Never>, share: Bool) {
        self.context = context
        referenceRevision = revision
        self.facts = facts.filter { context.includes(company: $0.company) }
        self.share = share && context.kind != .general
        self.hasRounds = hasRounds
        self.rounds = rounds
    }

    func historyAnswer(question: String, previous: String?) async -> MeetingSuggestion? {
        let records = await excerpts(question: question, practice: [], previous: previous)
        guard let first = records.first else { return nil }
        if records.count == 1 { return .init(text: first.text, origin: "Previous meeting · " + first.label) }
        let passages = records.map { item in
            let line = item.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let preview = line.count <= 180 ? line : String(line.prefix(180)) + "…"
            return "\(item.label) — \(preview)"
        }
        return .init(text: passages.joined(separator: "\n\n"), origin: "Previous meetings · Newest first")
    }

    func excerpts(question: String, practice: [MeetingReference], previous: String?) async -> [MeetingExcerpt] {
        var result = [MeetingExcerpt]()
        for item in practice where context.includes(company: item.company) {
            result.append(.init(kind: .practice, label: item.title, text: String(item.text.prefix(1_600))))
        }
        guard hasRounds else { return result }
        let index = await rounds.value
        guard !Task.isCancelled else { return [] }
        let prompt = [previous, question].compactMap { $0 }.joined(separator: " ")
        result += index.matching(prompt)
        return result
    }
}

/// Never carry open-ended transcript context between speakers or unconnected questions.
struct MeetingFollowUp {
    private let turn: MeetingTurn
    var question: String { turn.text }
    let reference: MeetingReference?

    init(turn: MeetingTurn, question: String, reference: MeetingReference?) {
        var sanitized = turn
        sanitized.text = question
        self.turn = sanitized
        self.reference = reference
    }

    func related(to next: MeetingTurn) -> Bool {
        guard next.sequence > turn.sequence, next.sequence - turn.sequence == 1,
              next.speaker == turn.speaker, next.track == turn.track, next.offset >= turn.offset,
              next.offset - turn.offset <= 20, next.overlap != true else { return false }
        let prompt = MeetingTopic.normalized(next.text)
        let words = prompt.split(separator: " ")
        guard words.count <= 18, !MeetingQuestion.unknownNumber(prompt) else { return false }
        return ["what did you own", "what did you personally", "what changed", "what was the result", "what was your role",
                "what was the outcome", "what did you learn", "how did you measure", "what would you do differently",
                "how did you handle that", "how did you do that", "how did you know", "what happened next",
                "can you elaborate", "could you elaborate", "what was the impact", "what about that"].contains {
            prompt == $0 || prompt.hasPrefix($0 + " ")
        }
    }
}
