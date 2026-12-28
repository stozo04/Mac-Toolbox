import Foundation

/// Display-only presentation. Neither the recognition result nor the saved turn is changed.
extension MeetingTurn {
    private static let shortReplies: Set<String> = [
        "mm", "mmm", "mhm", "mhmm", "mmhm", "mmhmm", "mm hm", "mm hmm", "m hm", "m hmm", "hmm", "hm",
        "uh huh", "uhuh", "uh huh uh huh", "ah", "oh", "ooh", "okay", "ok", "right", "yeah", "yep"
    ]

    var isShortReply: Bool {
        guard text.utf8.count <= 32, !text.contains(where: { "?？¿".contains($0) }) else { return false }
        return Self.shortReplies.contains(MeetingTopic.normalized(text))
    }
}

/// The question owns the pin. A late streaming update can change its wording, never its visibility.
/// Silence, acknowledgments, a draft and overlapping speech are insufficient evidence for a handoff.
struct MeetingAnswerPin: Equatable {
    let id: String
    let question: String
    let offset: Double
    private let questionEnd: Double
    var visible: Bool { !dismissed && !evidence.released }
    var replyWords: Int { evidence.words }
    private var dismissed = false

    /// Keep only the counts and times that can still be reattributed. An echo
    /// can arrive after another reply or even after the pin has been hidden.
    private struct Observation: Equatable {
        let id: String
        let time: Double
        let replyWords: Int? // nil for a caller handoff
        let speaking: Bool
    }

    private struct Evidence: Equatable {
        var words = 0
        var replyEnd: Double?
        var handoff: Double?
        var released = false

        func hasReply(before time: Double) -> Bool {
            guard let replyEnd else { return false }
            return words >= 4 && time >= replyEnd
        }

        mutating func add(_ observation: Observation) {
            guard !released else { return }
            if let count = observation.replyWords {
                words += count
                replyEnd = max(replyEnd ?? 0, observation.time)
            } else {
                handoff = max(handoff ?? 0, observation.time)
            }
            if !observation.speaking, let handoff { released = hasReply(before: handoff) }
        }
    }

    private var earlier = Evidence()
    private var recent = [Observation]()
    private var evidence = Evidence()

    init(_ turn: MeetingTurn, questionEnd: Double? = nil) {
        id = turn.id
        question = String(turn.text.prefix(512))
        offset = turn.offset
        self.questionEnd = max(turn.offset, questionEnd ?? turn.offset)
    }

    mutating func showAgain() {
        dismissed = false
        earlier = Evidence()
        recent.removeAll()
        evidence = Evidence()
    }

    mutating func dismiss() { dismissed = true }

    mutating func discardEcho(_ id: String) {
        guard let index = recent.firstIndex(where: { $0.id == id }) else { return }
        recent.remove(at: index)
        evidence = earlier
        for observation in recent { evidence.add(observation) }
    }

    /// Match the whole interjection. Any answer that follows it in the same turn still counts.
    private static func isThinking(_ words: [Substring]) -> Bool {
        let phrase = words.filter { !["oh", "really", "very"].contains($0) }.joined(separator: " ")
        switch phrase {
        case "good question", "great question", "that s a good question", "that s a great question",
             "that is a good question", "that is a great question", "let me think", "let me think about that",
             "give me a second", "give me a moment", "let me think for a second": return true
        default: return false
        }
    }

    func hasReply(before time: Double) -> Bool {
        evidence.hasReply(before: time)
    }

    /// Compare the start of the caller's turn with the end of the reply on the microphone.
    /// The tracks can finalize in either order. Never depend on the order callbacks arrive in.
    mutating func observe(_ turn: MeetingTurn, end: Double?, speaking: Bool) -> Bool {
        guard !dismissed, !earlier.released, turn.final, turn.id != id, turn.offset > offset, turn.overlap != true, !turn.isShortReply else { return false }
        let text = MeetingTopic.normalized(turn.text)
        guard turn.offset - offset >= 3 || text != MeetingTopic.normalized(question) else { return false }
        let words = text.split(separator: " ")
        let fillers: Set<Substring> = ["uh", "um", "hmm", "mhm", "mm", "right", "ok", "okay", "yeah", "yep", "well", "so"]
        let meaningful = words.filter { !fillers.contains($0) }
        let observation: Observation
        if turn.track == .microphone {
            // The microphone can finalize before a long question, or deliver the same
            // earlier speech late. Check speech times in both callback orders.
            guard (end ?? turn.offset) > questionEnd, !meaningful.isEmpty, !Self.isThinking(meaningful) else { return false }
            observation = Observation(id: turn.id, time: max(turn.offset, end ?? 0), replyWords: meaningful.count, speaking: speaking)
        } else if turn.track == .system {
            let phrase = meaningful.joined(separator: " ")
            let transition = ["let s move on", "let us move on", "on to the next", "thanks for sharing", "thank you for sharing",
                              "next question", "the next question", "moving on to"].contains { phrase == $0 || phrase.hasPrefix($0 + " ") }
            guard transition || meaningful.count >= 6 else { return false }
            observation = Observation(id: turn.id, time: turn.offset, replyWords: nil, speaking: speaking)
        } else { return false }
        let wasVisible = visible
        recent.append(observation)
        if recent.count > MeetingRecentSpeech.capacity { earlier.add(recent.removeFirst()) }
        evidence.add(observation)
        return wasVisible && !visible
    }
}

/// Keep the two audio tracks in speaking order even when the recognizers finalize in reverse.
/// Store only positions in the source record. References, recovery, exports and notes still see every word.
struct MeetingLiveTranscript {
    private var order: [Int] = []
    private var provisionalRanges = [String: (start: Double, end: Double)]()
    private var short: Set<Int> = []
    private(set) var reordered = 0
    var showAll = false

    var shortCount: Int { short.count }

    /// SpeechAnalyzer includes leading silence while drafting. It can trim
    /// several seconds from the same audio range as words become final.
    /// NVIDIA and older Apple requests always keep their original start.
    func matches(_ row: MeetingTurn, _ input: MeetingUtterance) -> Bool {
        guard !row.final, row.track == input.track else { return false }
        guard input.revisesStart else { return row.offset == input.offset }
        // A draft may shift in either direction more than once. Match
        // its latest range independently of display and consent times.
        if let prior = provisionalRanges[row.id] {
            if prior.start == input.offset { return true } // Includes a zero-length retraction.
            if let end = input.endOffset { return prior.start < end && input.offset < prior.end }
        }
        return abs(row.offset - input.offset) < 0.6
    }

    /// Move the displayed timestamp only when both ranges are known.
    /// Older callbacks with just a start retain their original row time.
    @discardableResult
    mutating func revise(_ row: MeetingTurn, with input: MeetingUtterance) -> Bool {
        guard input.revisesStart else { return false }
        let prior = provisionalRanges[row.id]
        provisionalRanges[row.id] = input.final || input.text.isEmpty ? nil : input.endOffset.map { (input.offset, $0) }
        return input.final && prior != nil && input.endOffset != nil && row.offset != input.offset
    }

    mutating func update(_ turns: [MeetingTurn], at index: Int, moved: Bool = false) {
        if turns.count < order.count {
            // Retraction of a provisional line shifts the source indices above it.
            order = order.compactMap { $0 == index ? nil : ($0 > index ? $0 - 1 : $0) }
            short = Set(short.compactMap { $0 == index ? nil : ($0 > index ? $0 - 1 : $0) })
            return
        }
        if moved { order.removeAll { $0 == index } }
        if order.count < turns.count {
            let position = order.lastIndex { turns[$0].offset <= turns[index].offset }.map { $0 + 1 } ?? 0
            if position != order.endIndex { reordered += 1 }
            order.insert(index, at: position)
        }
        if turns[index].isShortReply { short.insert(index) } else { short.remove(index) }
    }

    func visible(_ turns: [MeetingTurn]) -> [MeetingTurn] {
        guard turns.count == order.count else { return turns }
        return order.compactMap { showAll || !short.contains($0) ? turns[$0] : nil }
    }
}
