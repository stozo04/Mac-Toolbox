import Foundation

/// Check consent at the earliest time ever attached to a transcript row,
/// even while Assistant is off. Use the confirmed time for the conversation.
@MainActor
struct MeetingSpeechWindow {
    private let rehearsal = MeetingTurnBuffer()
    private var rehearsalApproval = Double.infinity
    private var starts = [String: Double]()
    // An Apple revision can move beyond the row-matching tolerance, or
    // replace an empty range with a new row. Never reapprove overlapping audio.
    private var withheldThrough = [MeetingTrack: Double]()

    mutating func receive(_ input: MeetingUtterance, segment: MeetingTurn?, session: MeetingSessionClock,
                          model: MeetingModel, speaking: Bool) {
        let coach = model.coach
        guard var turn = segment else {
            // An unmatched empty range must not erase another row's consent history.
            let liveIDs = Set(model.library.record?.segments.lazy.filter { !$0.final }.map(\.id) ?? [])
            let count = starts.count
            starts = starts.filter { liveIDs.contains($0.key) }
            if input.forced || starts.count < count { retract(input.track, model: model) }
            return
        }
        let earliest = min(starts[turn.id] ?? turn.offset, input.offset)
        starts[turn.id] = input.final ? nil : earliest
        let started = session.start - session.offset * 1_000
        let end = input.speechEnd ?? input.endOffset.map { started + $0 * 1_000 }
        let start = started + earliest * 1_000
        let approved = start >= coach.enabledAt && (end ?? start) >= coach.enabledAt
            && (!input.revisesStart || start >= (withheldThrough[input.track] ?? 0))
        if input.revisesStart, !approved || !coach.automatic {
            withheldThrough[input.track] = max(withheldThrough[input.track] ?? 0, end ?? start)
        }
        guard coach.automatic, coach.live != nil || !coach.mode.onlineEnabled else { return }
        guard approved else {
            retract(input.track, model: model)
            if input.final { coach.withhold() }
            return
        }
        // No full-context result was available at the endpoint. The engine
        // leaves a provisional line for review. Do not send it as settled speech.
        if input.forced && !input.final { retract(input.track, model: model); return }
        // SpeechAnalyzer can move the start behind a mid-call approval.
        guard input.final || !input.revisesStart || coach.enabledAt <= session.start else { return }
        if turn.offset != input.offset || !input.final { turn.offset = earliest }
        let both = model.usingCall && !model.practice && model.library.settings.microphone
        let role: MeetingSpokenTurn.Role = both ? (input.track == .system ? .caller : .user) : .unknown
        let speech = MeetingSpokenTurn(turn: turn, speechEnd: end, end: end.map { ($0 - started) / 1_000 }, role: role)
        if let live = coach.live {
            let audience = MeetingAudience(name: model.library.settings.name, invite: model.invite,
                                           names: model.library.record?.speakerNames ?? [:], requireName: model.requiresName)
            live.guidance.hear(speech, audience: audience, forced: input.forced, quietMS: input.quietMS,
                               preview: input.preview, speaking: speaking)
        } else {
            let approval = coach.enabledAt
            if rehearsalApproval != approval {
                rehearsal.reset()
                rehearsalApproval = approval
            }
            let update = rehearsal.accept(speech, forced: input.forced, quietMS: input.quietMS) { [weak model] turn in
                guard let model, model.coach.enabledAt == approval else { return }
                model.rehearse(turn, speaking: false)
            }
            for turn in update.settled { model.rehearse(turn, speaking: speaking) }
        }
    }

    func activity(_ activity: MeetingSignal.Activity, on track: MeetingTrack, model: MeetingModel) {
        if let live = model.coach.live {
            live.guidance.activity(activity, on: track)
        } else if rehearsalApproval == model.coach.enabledAt, let turn = rehearsal.activity(activity, on: track) {
            model.rehearse(turn, speaking: false)
        }
    }

    private func retract(_ track: MeetingTrack, model: MeetingModel) {
        if let live = model.coach.live { live.guidance.retract(track) }
        else { activity(.quiet, on: track, model: model) }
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
    var recipient: Recipient?
    enum Recipient: String { case listener, unconfirmed }
    enum Role: String { case user, caller, unknown }

    var segmentIDs: [String] { [turn.id] + followingIDs }
    var key: String { MeetingTopic.normalized(turn.text) }

    /// The start is immutable for consent and attribution. A continuing
    /// explanation can still respond to an interruption after that start.
    var through: Double { max(turn.offset, end ?? turn.offset) }

    /// A listener may keep speaking through an interruption. Other speakers'
    /// requests belong to their own turns even when the endpoints touch.
    func precedes(_ next: MeetingTurn?) -> Bool {
        guard let next, turn.id != next.id else { return false }
        if role == .user && through > next.offset { return false }
        return (turn.offset, turn.sequence) < (next.offset, next.sequence)
    }

    func repeatsAudio(of other: Self) -> Bool {
        guard abs(turn.offset - other.turn.offset) < 3, wording == other.wording else { return false }
        // A caller repeating a short statement as a follow-up after a gap
        // is a new turn. Only use the start tolerance when timing is missing.
        let first = turn.offset <= other.turn.offset ? self : other
        guard let end = first.end else { return true }
        return end >= max(turn.offset, other.turn.offset)
    }

    /// NVIDIA can switch periods and commas between identical spoken
    /// phrases during finalization. Preserve internal punctuation, signs,
    /// leading decimals and technical qualifiers such as the ++ in C++.
    var wording: String { Self.wording(turn.text) }

    // A microphone draft can change from an assertion to a question.
    // Echo matching still compares words without punctuation on either track.
    var decisionText: String { Self.wording(turn.text, keepQuestions: role == .user) }

    static func wording(_ text: String, keepQuestions: Bool = false) -> String {
        let stops = keepQuestions ? ".,!" : ".,?!"
        return text.lowercased().split(whereSeparator: \.isWhitespace).map { word in
            guard word.count > 1, let last = word.last, stops.contains(last) else { return word }
            return word.dropLast()
        }.joined(separator: " ")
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
            if input.turn.speaker == prior.turn.speaker, input.repeatsAudio(of: prior) { return Update() }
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
            if !input.turn.isShortReply { last[track] = input }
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

/// The recognizer normally sends explicit speech activity. If a source stops
/// sending frames after a cut, use only the unobserved part of its quiet
/// interval. The same behavior applies to local rehearsal and online coaching.
@MainActor
final class MeetingTurnBuffer {
    private var turns = MeetingLiveTurns()
    private var quiet = [MeetingTrack: Task<Void, Never>]()

    func reset() {
        for task in quiet.values { task.cancel() }
        quiet.removeAll()
        turns = MeetingLiveTurns()
    }

    func waiting(for track: MeetingTrack) -> MeetingSpokenTurn? {
        quiet[track] == nil ? nil : turns.pending[track]
    }

    func activity(_ activity: MeetingSignal.Activity, on track: MeetingTrack) -> MeetingSpokenTurn? {
        quiet.removeValue(forKey: track)?.cancel()
        return activity == .quiet ? turns.take(track) : nil
    }

    func accept(_ speech: MeetingSpokenTurn, forced: Bool, quietMS: Int?,
                finish: @escaping @MainActor (MeetingSpokenTurn) -> Void) -> MeetingLiveTurns.Update {
        let update = turns.accept(speech, forced: forced)
        guard let track = speech.turn.track, !update.settled.isEmpty || update.continuing else { return update }
        quiet.removeValue(forKey: track)?.cancel()
        if forced && speech.turn.final {
            let delay = max(0, Int(MeetingLiveTurns.quietSeconds * 1_000) - (quietMS ?? 0))
            quiet[track] = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard !Task.isCancelled, let pending = self?.activity(.quiet, on: track) else { return }
                finish(pending)
            }
        }
        return update
    }
}

/// Compare the original speech before greeting and recipient filtering. A
/// delayed microphone echo must not become a first-person source. Keep enough
/// recent observations to replay the handoff if the answer is still in flight.
struct MeetingRecentSpeech {
    static let capacity = 24
    private struct Observation {
        let speech: MeetingSpokenTurn
        let speaking: Bool
    }
    private var recent = [Observation]()

    private func match(_ speech: MeetingSpokenTurn) -> Observation? {
        recent.last {
            let prior = $0.speech
            return prior.turn.track != speech.turn.track && speech.repeatsAudio(of: prior)
        }
    }

    func echoesEarlier(_ speech: MeetingSpokenTurn) -> Bool {
        guard let other = match(speech)?.speech else { return false }
        return speech.turn.offset > other.turn.offset || speech.turn.offset == other.turn.offset && other.turn.track == .system
    }

    /// Return the rejected copy if either track captured the other.
    mutating func record(_ speech: MeetingSpokenTurn, speaking: Bool) -> MeetingSpokenTurn? {
        guard speech.turn.overlap != true, !speech.turn.isShortReply else { return nil }
        let other = match(speech)?.speech
        if let other {
            if echoesEarlier(speech) { return speech }
            recent.removeAll { $0.speech.turn.id == other.turn.id }
        }
        recent.append(Observation(speech: speech, speaking: speaking))
        if recent.count > Self.capacity { recent.removeFirst() }
        return other
    }

    func pin(for speech: MeetingSpokenTurn) -> MeetingAnswerPin {
        var pin = MeetingAnswerPin(speech.turn, questionEnd: speech.end)
        for observation in recent where observation.speech.role != .unknown {
            let next = observation.speech
            _ = pin.observe(next.turn, end: next.end, speaking: next.role == .caller && observation.speaking)
        }
        return pin
    }
}
