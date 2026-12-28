import Foundation

/// Keep the earliest time ever attached to a transcript row, even while Assistant
/// is off. Only the copy used for live decisions gets this conservative start.
struct MeetingSpeechWindow {
    private struct Start {
        let track: MeetingTrack
        let offset: Double
    }
    private var starts = [String: Start]()

    @MainActor mutating func receive(_ input: MeetingUtterance, segment: MeetingTurn?, session: MeetingSessionClock,
                                     model: MeetingModel, speaking: Bool) {
        let coach = model.coach
        guard var turn = segment else {
            starts = starts.filter { $0.value.track != input.track || abs(input.offset - $0.value.offset) >= 0.6 }
            coach.live?.guidance.retract(input.track)
            return
        }
        let earliest = min(starts[turn.id]?.offset ?? turn.offset, input.offset)
        starts[turn.id] = input.final ? nil : Start(track: input.track, offset: earliest)
        guard coach.automatic, let live = coach.live else { return }
        let started = session.start - session.offset * 1_000
        let end = input.speechEnd ?? input.endOffset.map { started + $0 * 1_000 }
        guard started + earliest * 1_000 >= coach.enabledAt, (end ?? coach.enabledAt) >= coach.enabledAt else {
            live.guidance.retract(input.track)
            if input.final { coach.withhold() }
            return
        }
        // SpeechAnalyzer can move the start behind a mid-call approval.
        guard input.final || !input.revisesStart || coach.enabledAt <= session.start else { return }
        turn.offset = earliest
        let both = model.usingCall && model.library.settings.microphone
        let role: MeetingSpokenTurn.Role = both ? (input.track == .system ? .caller : .user) : .unknown
        let speech = MeetingSpokenTurn(turn: turn, speechEnd: end, end: end.map { ($0 - started) / 1_000 }, role: role)
        let audience = MeetingAudience(name: model.library.settings.name, invite: model.invite,
                                       names: model.library.record?.speakerNames ?? [:], requireName: model.requiresName)
        live.guidance.hear(speech, audience: audience, forced: input.forced, quietMS: input.quietMS,
                           preview: input.preview, speaking: speaking)
    }
}

/// A recognition segment is a storage unit. A conversational turn can span
/// multiple segments. Link back to every original row, and pin on the first.
struct MeetingSpokenTurn {
    var turn: MeetingTurn
    var speechEnd: Double?
    var end: Double?
    var role: Role
    var followingIDs = [String]()
    enum Role: String { case user, caller, unknown }

    var segmentIDs: [String] { [turn.id] + followingIDs }
    var key: String { MeetingTopic.normalized(turn.text) }

    /// Ignore ASR casing and terminal punctuation, but never equate "5" and
    /// "-5", or discard a technical qualifier such as the "++" in C++.
    var wording: String {
        turn.text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".?!"))
    }

    func follows(_ previous: Self) -> Bool {
        guard turn.track == previous.turn.track, turn.offset >= previous.turn.offset, turn.overlap != true,
              previous.turn.overlap != true, !turn.isShortReply else { return false }
        if let end = previous.end, turn.offset > end + MeetingLiveTurns.quietSeconds { return false }
        return turn.speaker == previous.turn.speaker
    }

    func appending(to previous: Self) -> Self {
        var combined = self
        combined.followingIDs = previous.followingIDs + segmentIDs
        combined.turn.id = previous.turn.id
        combined.turn.sequence = previous.turn.sequence
        combined.turn.offset = previous.turn.offset
        combined.turn.text = previous.turn.text + " " + turn.text
        return combined
    }
}

/// Pending pieces belong to this approval only. A normal final settles immediately.
struct MeetingLiveTurns {
    static let quietSeconds = 0.6
    private(set) var pending = [MeetingTrack: MeetingSpokenTurn]()
    private var last = [MeetingTrack: MeetingSpokenTurn]()

    struct Update {
        var settled = [MeetingSpokenTurn]()
        var draft: MeetingSpokenTurn?
        var history: MeetingSpokenTurn?
        var continuing = false
    }

    mutating func take(_ track: MeetingTrack) -> MeetingSpokenTurn? {
        pending.removeValue(forKey: track)
    }

    /// The old question must survive an acknowledgment, noise or a speaker
    /// change. Never assign a provisional caller to the preceding speaker.
    mutating func accept(_ input: MeetingSpokenTurn, forced: Bool) -> Update {
        guard let track = input.turn.track else { return Update() }
        if let prior = last[track] {
            guard input.turn.id != prior.turn.id else { return Update() }
            if input.turn.speaker == prior.turn.speaker, abs(input.turn.offset - prior.turn.offset) < 3,
               input.wording == prior.wording { return Update() }
            if input.turn.offset < prior.turn.offset { return Update(history: input.turn.final ? input : nil) }
        }
        var update = Update()
        var current = input
        if let previous = pending[track] {
            if input.follows(previous) {
                current = input.appending(to: previous)
            } else if !input.turn.final {
                // Wait for attribution, and for "yeah, but ..." to finish.
                return Update(continuing: true)
            } else {
                update.settled.append(previous)
            }
            if input.turn.final { pending[track] = nil }
        }
        if input.turn.final {
            last[track] = input
            if !forced {
                update.settled.append(current)
                return update
            }
            pending[track] = current
            current.turn.final = false
        }
        update.draft = current
        update.continuing = true
        return update
    }
}
