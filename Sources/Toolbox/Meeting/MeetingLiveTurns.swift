import Foundation

extension MeetingModel {
    var audience: MeetingAudience {
        MeetingAudience(name: library.settings.name, invite: invite, names: library.record?.speakerNames ?? [:],
                        requireName: requiresName, sharedMicrophone: library.record?.sharedMicrophone == true)
    }

    func audienceChanged() {
        coach.live?.guidance.updateAudience(audience)
    }
}

/// Remember only the current turn's progress. A revision to a private
/// introductory sentence cannot be resolved using the visible words alone.
struct MeetingCallerProgress {
    let id: String
    let words: Int
    private let introduction: String?
    private let request: String?
    private let revised: Bool

    init(_ speech: MeetingSpokenTurn, previous: Self?, sent: Bool) {
        let prior = previous?.id == speech.turn.id ? previous : nil
        id = speech.turn.id
        words = max(prior?.words ?? 0, sent ? speech.turn.text.split(whereSeparator: \.isWhitespace).count : 0)
        request = sent || speech.localIntroduction != nil ? speech.decisionText : prior?.request
        introduction = speech.localIntroduction ?? prior?.introduction
        revised = prior?.revised == true || prior?.needsClarification(for: speech) == true
    }

    private func sameOpening(_ lhs: String, _ rhs: String) -> Bool {
        lhs == rhs || lhs.hasPrefix(rhs + " ") || rhs.hasPrefix(lhs + " ")
    }

    func protectedRequest(for turnID: String) -> String? {
        id == turnID && introduction != nil ? request : nil
    }

    // Words inserted between a known introduction and its request can
    // withdraw or qualify the request. Never strip them off as a preface.
    func extendsIntroduction(_ lead: String, on turnID: String) -> Bool {
        guard id == turnID, let introduction else { return false }
        // A revised boundary can attach a colon or dash to the next word.
        // Use word boundaries for this check only, preserving the original
        // phrasing and technical punctuation for the actual decision.
        let prefix = MeetingTopic.normalized(introduction)
        return !prefix.isEmpty && MeetingTopic.normalized(lead).hasPrefix(prefix + " ")
    }

    func restoresIntroduction(_ speech: MeetingSpokenTurn) -> Bool {
        guard let request = protectedRequest(for: speech.turn.id), speech.localIntroduction == nil else { return false }
        // After withholding an introduction, a missing boundary is not
        // permission to send the whole row. The final can also be the
        // already checked request on its own, with the preface removed.
        return !speech.turn.final || !sameOpening(speech.decisionText, request)
    }

    func needsClarification(for speech: MeetingSpokenTurn) -> Bool {
        guard speech.turn.id == id, let current = speech.localIntroduction else { return false }
        if let introduction { return revised || current != introduction }
        // The opening may already have been considered as its own statement
        // before it was recognizable as an introduction.
        return request.map { !sameOpening(current, $0) } ?? false
    }
}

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
        let speech = MeetingSpokenTurn(turn: turn, speechEnd: end, end: input.endOffset ?? end.map { ($0 - started) / 1_000 }, role: role)
        if let live = coach.live {
            live.guidance.hear(speech, audience: model.audience, forced: input.forced, quietMS: input.quietMS,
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
    // Private comparison only. Neither the introduction nor any of its
    // words are added to the request or the conversation excerpts.
    var localIntroduction: String?
    // A caller can name the addressee in a preface omitted from the request.
    // Use the original words only to reconsider a local name correction.
    var localRoutingText: String?
    var routingText: String { localRoutingText ?? turn.text }
    var clarificationOnly = false
    enum Recipient: String { case listener, unconfirmed }
    enum Role: String { case user, caller, unknown }

    var segmentIDs: [String] { [turn.id] + followingIDs }
    var key: String { MeetingTopic.normalized(turn.text) }
    var sharedMicrophone: Bool { role == .unknown && turn.track == .microphone }

    /// A room microphone has one physical input but can have multiple
    /// people. Confirm the handoff independently of the new draft's text.
    func changesVoice(after previous: Self) -> Bool {
        guard sharedMicrophone, previous.sharedMicrophone, turn.overlap != true, previous.turn.overlap != true,
              let earlier = previous.turn.speaker, let later = turn.speaker, let end = previous.end else { return false }
        return earlier != later && turn.offset >= end
    }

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
        // An isolated acknowledgment on a shared mic may be the other voice.
        // Never let it make an earlier request look like a greeting.
        if sharedMicrophone, turn.final, MeetingQuestion.substantivePart(turn.text, name: "").isEmpty { return false }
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
            } else if !input.turn.final && !input.changesVoice(after: previous) {
                // Wait for attribution, and for "yeah, but ..." to finish.
                return Update(continuing: true)
            } else {
                update.settled.append(previous)
                pending[track] = nil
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
            // An attributed mic can already hold a reply in the speaker
            // queue. Let the recognizer signal quiet or renewed speech
            // first. The backstop only handles an input that stopped.
            let buffered = speech.sharedMicrophone && speech.turn.speaker != nil
            let observed = buffered ? 0 : (quietMS ?? 0)
            let delay = max(0, Int(MeetingLiveTurns.quietSeconds * 1_000) - observed)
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
