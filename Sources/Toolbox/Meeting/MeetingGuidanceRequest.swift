import Foundation

/// Keep the timestamp of the first six words that survive streaming. A
/// delta may split the sixth word. This text lives only on its request.
struct MeetingAnswerOpening {
    private var words = [Substring]()
    private var instant: Double?

    mutating func observe(_ text: String, at time: Double, complete: Bool) {
        let prefix = Array(text.split(maxSplits: 6, whereSeparator: \.isWhitespace).prefix(6))
        guard complete || prefix.count == 6, prefix != words else { return }
        words = prefix
        instant = time
    }

    func delay(since start: Double) -> Int? {
        instant.map { max(0, Int(($0 - start).rounded())) }
    }
}

extension MeetingGuidance {
    @MainActor final class Request {
        let number: Int
        let start = MeetingMetrics.now
        var context: [MeetingExcerpt]?
        var activeQuestion: String?
        let priority: Bool
        let callerPrefix: Bool
        var existingCue: (kind: MeetingResponses.Intervention, words: Int)?
        var speech: MeetingSpokenTurn
        var current = true
        var usingSocket = false
        var task: Task<Void, Never>?
        var receivedOutput = false
        var canRefresh: Bool { !receivedOutput && !finished }
        var text = ""
        var finished = false
        var dispatched: Int?
        var firstDelta: Int?
        var first: Int?
        var opening = MeetingAnswerOpening()
        var published = false
        var ready = false

        init(_ number: Int, speech: MeetingSpokenTurn, priority: Bool, callerPrefix: Bool) {
            self.number = number
            self.speech = speech
            self.priority = priority
            self.callerPrefix = callerPrefix
        }

        func includesAny(_ ids: Set<String>) -> Bool {
            guard let context else { return false }
            return context.contains { item in
                guard let source = item.speech else { return false }
                return !ids.isDisjoint(with: source.segmentIDs)
            }
        }

        func launchBefore(_ other: Request) -> Bool {
            if priority != other.priority { return priority }
            if speech.sharedMicrophone && other.speech.sharedMicrophone { return number < other.number }
            return speech.through > other.speech.through
        }

        func evictBefore(_ other: Request) -> Bool {
            if speech.turn.final != other.speech.turn.final { return !speech.turn.final }
            if priority != other.priority { return !priority }
            return number < other.number
        }

        func canPass(_ earlier: Request) -> Bool {
            if priority || speech.turn.track != earlier.speech.turn.track { return true }
            if speech.sharedMicrophone && speech.turn.final && earlier.speech.turn.final && speech.turn.id != earlier.speech.turn.id {
                return true
            }
            guard !earlier.current else { return false }
            let same = earlier.speech.turn.id == speech.turn.id
            if speech.turn.final { return same || !earlier.speech.turn.final }
            // A shorter, contradictory preview may be transient. Coalesce
            // those revisions until the new wording is confirmed.
            return same && speech.role == .caller && !callerPrefix && speech.decisionText.hasPrefix(earlier.speech.decisionText + " ")
        }
    }
}
