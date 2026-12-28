import Foundation

/// Local routing protects the recipient and sets priority. A statement, an
/// implied request and speech on the microphone can all reach the same model.
struct MeetingAudience {
    let name: String
    let guests: [String]
    let requireName: Bool

    init(name: String, invite: MeetingInvite?, names: [String: String], requireName: Bool) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? names["mic"] ?? "" : name
        guests = (invite?.guests ?? []) + names.compactMap { $0.key == "mic" ? nil : $0.value }
        self.requireName = requireName
    }

    func eligible(_ speech: MeetingSpokenTurn) -> MeetingSpokenTurn? {
        let turn = speech.turn
        guard turn.overlap != true, !turn.isShortReply else { return nil }
        if speech.role == .user { return speech }
        let recipient = MeetingQuestion.recipient(turn.text, name: name, others: guests)
        guard recipient.allows(requireName: requireName),
              !MeetingQuestion.handsOff(turn.text, normalized: speech.key) else { return nil }
        let text = MeetingQuestion.substantivePart(turn.text, name: name)
        guard !text.isEmpty else { return nil }
        var result = speech
        // Keep calendar details and local speaker names out of the request.
        // An unaddressed panel question can still be a clear follow-up.
        if speech.role == .caller {
            if recipient == .listener {
                result.recipient = .listener
            } else if guests.count > 1 {
                result.recipient = .unconfirmed
            }
        }
        result.turn.text = text
        if let ask = MeetingReferenceIndex.afterIntroduction(text, name: name),
           text.dropLast(ask.count).trimmingCharacters(in: .whitespaces).hasSuffix(".") {
            result.turn.text = ask
        }
        return result
    }

    /// The name preference governs questions. Preserve approved statements
    /// for later reference even when they should not trigger a personal reply.
    func contextOnly(_ speech: MeetingSpokenTurn) -> Bool {
        let text = speech.turn.text
        return requireName && speech.role != .user && speech.turn.overlap != true && !speech.turn.isShortReply
            && MeetingQuestion.recipient(text, name: name, others: guests) != .other
            && !MeetingQuestion.handsOff(text, normalized: speech.key)
            && MeetingQuestion.route(text, name: name, others: guests, group: false, remote: true, overlap: false) == .skip
    }

    func directed(_ speech: MeetingSpokenTurn) -> Bool {
        speech.role != .user && MeetingQuestion.route(speech.turn.text, name: name, others: guests,
                                                      group: requireName, remote: true, overlap: false) != .skip
    }
}

@MainActor @Observable
final class MeetingGuidance {
    struct Cue: Identifiable {
        let id: Int
        let turnID: String
        let kind: MeetingResponses.Intervention
        let label: String
        let text: String
        let citedTurns: [String]
        let evidence: String
    }

    @MainActor final class Request {
        let number: Int
        let start = MeetingMetrics.now
        var context: [MeetingExcerpt]?
        let priority: Bool
        let callerPrefix: Bool
        var existingCue: (kind: MeetingResponses.Intervention, words: Int)?
        var speech: MeetingSpokenTurn
        var current = true
        var usingSocket = false
        var task: Task<Void, Never>?
        var text = ""
        var finished = false
        var first: Int?
        var opening: Int?
        var published = false
        var ready = false

        init(_ number: Int, speech: MeetingSpokenTurn, priority: Bool, callerPrefix: Bool) {
            self.number = number
            self.speech = speech
            self.priority = priority
            self.callerPrefix = callerPrefix
        }
    }

    weak var coach: MeetingCoach?
    private(set) var cue: Cue?
    private var lastCue: (text: String, turnID: String)?
    // Local presentation metadata, independent of speech and source storage.
    private var shown = [(id: String, kind: MeetingResponses.Intervention)]()

    func intervention(for source: MeetingExcerpt.SpokenSource) -> String? {
        shown.last { $0.id == source.segmentIDs.first }?.kind.rawValue
    }

    private var dismissed: String?
    private let turns = MeetingTurnBuffer()
    private var memory = MeetingConversationMemory()
    private var recent = MeetingRecentSpeech()
    private var audiences = [MeetingTrack: MeetingAudience]()
    private var drafts = [MeetingTrack: MeetingSpokenTurn]()
    private var lastFinal = [MeetingTrack: MeetingSpokenTurn]()
    // A withdrawn preview must not roll back how far the caller was heard.
    // This only coalesces rough prefixes. Quiet previews and finals always
    // reconsider revised wording, even when it is shorter.
    private var callerProgress = [MeetingTrack: (id: String, words: Int)]()
    private var latest = [MeetingTrack: Request]()
    private var running = [Int: Request]()
    private var queued = [MeetingTrack: Request]()
    private var serial = 0
    private var newestQuestion: MeetingTurn?
    private var awaitingHandoff: Request?
    private var awaitingCallerWords = false

    private func newerSpeech(than speech: MeetingSpokenTurn) -> Bool {
        // Two tracks can overlap. Order cues by the latest words, then by
        // start and row order on ties. A long answer can regain the floor
        // when it continues past an interruption.
        let position = (speech.through, speech.turn.offset, speech.turn.sequence)
        let later: (MeetingSpokenTurn) -> Bool = { other in
            guard other.turn.id != speech.turn.id, !other.turn.isShortReply, other.turn.overlap != true else { return false }
            return (other.through, other.turn.offset, other.turn.sequence) > position
        }
        return drafts.values.contains(where: later) || lastFinal.values.contains(where: later)
    }

    func reset() {
        for request in running.values {
            request.current = false
            request.task?.cancel()
        }
        turns.reset()
        running.removeAll()
        queued.removeAll()
        latest.removeAll()
        callerProgress.removeAll()
        drafts.removeAll()
        lastFinal.removeAll()
        audiences.removeAll()
        memory = MeetingConversationMemory()
        recent = MeetingRecentSpeech()
        cue = nil
        dismissed = nil
        lastCue = nil
        shown.removeAll()
        newestQuestion = nil
        awaitingHandoff = nil
        awaitingCallerWords = false
    }

    func dismissCue(_ id: Int) {
        guard let cue, cue.id == id else { return }
        dismissed = cue.turnID
        self.cue = nil
    }

    func retract(_ track: MeetingTrack) {
        if let draft = drafts.removeValue(forKey: track) { invalidateDraft(draft.turn.id, track: track) }
        activity(.quiet, on: track)
        resolveHandoff(on: track)
    }

    // Never flash a late answer as the caller moves on after a substantive
    // reply. A draft can still become an acknowledgment, so hold the answer
    // until confirmation without hiding a pin.
    private func waitForHandoff(_ request: Request) -> Bool {
        guard !request.published, request.speech.role == .caller,
              awaitingCallerWords || drafts[.system] != nil else { return false }
        let pin = recent.pin(for: request.speech)
        if awaitingCallerWords {
            // Speech has started, but the recognizer has no timestamped row yet.
            guard pin.hasReply(before: .infinity) else { return false }
        } else {
            guard let draft = drafts[.system], draft.role == .caller,
                  request.speech.precedes(draft.turn), !draft.turn.isShortReply, draft.turn.overlap != true,
                  pin.hasReply(before: draft.turn.offset) else { return false }
        }
        awaitingHandoff = request
        return true
    }

    private func resolveHandoff(on track: MeetingTrack) {
        guard track == .system, let request = awaitingHandoff else { return }
        awaitingHandoff = nil
        display(request)
    }

    func activity(_ activity: MeetingSignal.Activity, on track: MeetingTrack) {
        if track == .system { awaitingCallerWords = activity == .continuing }
        if let pending = turns.activity(activity, on: track) { finish(pending) }
    }

    private func finish(_ pending: MeetingSpokenTurn) {
        guard let track = pending.turn.track, let audience = audiences[track] else { return }
        drafts[track] = nil
        settle(pending, audience, speaking: drafts[.microphone] != nil)
    }

    func hear(_ input: MeetingSpokenTurn, audience: MeetingAudience, forced: Bool = false,
              quietMS: Int? = nil, preview: Bool = false, speaking: Bool = false) {
        guard let track = input.turn.track, let coach, coach.automatic else { return }
        guard coach.live?.connected == true else {
            coach.pauseCloud("ChatGPT disconnected. Reconnect in Settings.")
            return
        }
        if track == .system { awaitingCallerWords = false }
        let update = turns.accept(input, forced: forced, quietMS: quietMS) { [weak self] in self?.finish($0) }
        if let history = update.history {
            guard !isEcho(history, speaking: speaking) else { return }
            if let eligible = audience.eligible(history) { remember(eligible) }
            else if audience.contextOnly(history) { remember(history) }
            observe(history, speaking)
            return
        }
        guard !update.settled.isEmpty || update.continuing else { return }
        // A reply starting after the caller stopped is an independent handoff.
        // Overlap or a partial microphone hypothesis is not.
        if input.role == .user, input.turn.final, input.turn.overlap != true, !input.turn.isShortReply,
           let pending = turns.waiting(for: .system), let end = pending.end,
           input.turn.offset >= end, input.wording != pending.wording {
            activity(.quiet, on: .system)
        }
        for turn in update.settled {
            drafts[track] = nil
            let owner = turn.turn.id == input.turn.id ? audience : audiences[track] ?? audience
            settle(turn, owner, speaking: speaking)
        }
        audiences[track] = audience
        guard let draft = update.draft else { return }
        if draft.turn.overlap != true && !draft.turn.isShortReply && draft.turn.text.split(whereSeparator: \.isWhitespace).count > 1 {
            advance(to: draft)
        }
        checkpoint(draft, audience, quiet: preview)
        drafts[track] = draft
    }

    private func observe(_ speech: MeetingSpokenTurn, _ speaking: Bool) {
        guard speech.role != .unknown else { return }
        coach?.observeReply(speech.turn, end: speech.end, speaking: speech.role == .caller && speaking)
    }

    private func advance(to speech: MeetingSpokenTurn) {
        guard !newerSpeech(than: speech) else { return }
        if let cue, cue.turnID != speech.turn.id { self.cue = nil }
    }

    private func checkpoint(_ draft: MeetingSpokenTurn, _ audience: MeetingAudience, quiet: Bool) {
        guard let track = draft.turn.track else { return }
        let old = drafts[track]
        // Only a microphone draft can be on screen. Keep an already sent
        // caller preview through rough interim revisions. The next full
        // preview or final must still confirm its wording and attribution.
        if draft.role == .user || draft.turn.overlap == true {
            reconcile(draft, on: track)
        } else if quiet || queued[track]?.speech.turn.id == draft.turn.id {
            if let eligible = audience.eligible(draft) { reconcile(eligible, on: track) }
            else { invalidateDraft(draft.turn.id, track: track) }
        }
        let request = latest[track]
        let same = request?.speech.turn.id == draft.turn.id
        if draft.turn.id == dismissed { return }
        // Local lookup is safe even while the words are still changing.
        _ = context(for: draft)
        guard let old, old.turn.id == draft.turn.id, draft.turn.overlap != true else { return }
        // Compare successive hypotheses. Share only their common word prefix
        // during continuous speech. Never treat a decoder pass as a question.
        let words = draft.turn.text.split(whereSeparator: \.isWhitespace)
        let prior = old.turn.text.split(whereSeparator: \.isWhitespace)
        let stable = zip(words, prior).prefix(while: ==).count
        let sent = same ? request?.speech.turn.text.split(whereSeparator: \.isWhitespace).count ?? 0 : 0
        let heard = callerProgress[track].flatMap { $0.id == draft.turn.id ? $0.words : nil } ?? 0
        var candidate = draft
        if !quiet {
            // Appending a new segment repeats the preceding text by
            // construction. Wait for two hypotheses of the same audio.
            guard old.followingIDs == draft.followingIDs, stable - max(sent, heard) >= 8 else { return }
            // The unstable suffix can already name a different recipient
            // or redirect the conversation. Check it before truncating.
            guard audience.eligible(draft) != nil else { return }
            candidate.turn.text = words.prefix(stable).joined(separator: " ")
        }
        guard !recent.echoesEarlier(candidate), let speech = audience.eligible(candidate),
              !same || request?.speech.decisionText != speech.decisionText else { return }
        // A brief pause can be a request, a statement or a change of
        // direction. Let the model decide. A likely question may bypass
        // background work. No provisional remote answer is visible.
        let priority = audience.directed(speech)
        if same, let request, request.current && !request.finished, !quiet || !priority { return }
        consider(speech, priority: priority, callerPrefix: !quiet && speech.role == .caller)
    }

    private func retire(_ request: Request) {
        request.current = false
        if awaitingHandoff === request { awaitingHandoff = nil }
        if request.published, !request.finished { coach?.withdraw(request.speech.turn.id) }
    }

    private func invalidateRequests(where matches: (MeetingSpokenTurn) -> Bool) {
        if let held = awaitingHandoff, matches(held.speech) { retire(held) }
        for request in running.values where matches(request.speech) { retire(request) }
        for (track, request) in queued where matches(request.speech) {
            retire(request)
            queued[track] = nil
        }
    }

    /// A new hypothesis can retract a pending request without changing
    /// the earlier, shorter statement that justified the visible cue.
    private func reconcile(_ speech: MeetingSpokenTurn, on track: MeetingTrack) {
        let id = speech.turn.id
        if speech.turn.overlap == true { invalidateDraft(id, track: track); return }
        let words = speech.decisionText
        func includes(_ prefix: String) -> Bool { words == prefix || words.hasPrefix(prefix + " ") }
        if let cue, cue.turnID == id, !includes(cue.evidence) { self.cue = nil; lastCue = nil }
        if let request = latest[track], request.speech.turn.id == id, !request.speech.turn.final, !includes(request.speech.decisionText) {
            retire(request)
            latest[track] = nil
        }
    }

    private func invalidateDraft(_ id: String, track: MeetingTrack) {
        if let request = latest[track], !request.speech.turn.final, request.speech.turn.id == id {
            retire(request)
            latest[track] = nil
        }
        if cue?.turnID == id {
            cue = nil
            lastCue = nil
        }
    }

    /// Prefer the earlier audio, not the earlier callback. An echo must not
    /// become a second piece of evidence or a reply to its own question.
    private func isEcho(_ speech: MeetingSpokenTurn, speaking: Bool) -> Bool {
        guard let copy = recent.record(speech, speaking: speaking), let track = copy.turn.track else { return false }
        let id = copy.turn.id
        if id == speech.turn.id { return true }
        memory.remove(id)
        shown.removeAll { $0.id == id }
        if lastFinal[track]?.turn.id == id { lastFinal[track] = nil }
        invalidateRequests { $0.turn.id == id }
        if latest[track]?.speech.turn.id == id { latest[track] = nil }
        if newestQuestion?.id == id { newestQuestion = nil }
        if let cue, cue.turnID == id || cue.citedTurns.contains(id) {
            self.cue = nil
            lastCue = nil
        }
        coach?.discardEcho(id)
        return false
    }

    private func remember(_ speech: MeetingSpokenTurn) {
        memory.remember(speech)
        // The microphone and call can finish out of order. If the question
        // already left without earlier speech, refresh that revision only
        // before the first delta. Never replay a partial response.
        guard let request = latest[.system], request.current, request.speech.turn.final,
              request.speech.turn.id != speech.turn.id, request.text.isEmpty, !request.finished,
              let sent = request.context, sent != context(for: request.speech) else { return }
        consider(request.speech, priority: request.priority)
    }

    private func handleRedirect(_ incoming: MeetingSpokenTurn, _ audience: MeetingAudience) {
        let turn = incoming.turn
        guard incoming.role != .user, turn.overlap != true, !turn.isShortReply else { return }
        let redirect = MeetingQuestion.handsOff(turn.text, normalized: incoming.key)
        guard redirect || MeetingQuestion.recipient(turn.text, name: audience.name, others: audience.guests) == .other else { return }
        // Even a very short question can pass the floor to another panelist.
        // Retire an unseen answer after a reply without disturbing a visible pin.
        invalidateRequests { speech in
            guard speech.precedes(turn) else { return false }
            return redirect || (coach?.pin?.id != speech.turn.id && recent.pin(for: speech).hasReply(before: turn.offset))
        }
        advance(to: incoming)
    }

    private func settle(_ incoming: MeetingSpokenTurn, _ audience: MeetingAudience, speaking: Bool) {
        guard let track = incoming.turn.track else { return }
        defer { resolveHandoff(on: track) }
        guard !isEcho(incoming, speaking: speaking) else {
            invalidateDraft(incoming.turn.id, track: track)
            return
        }
        observe(incoming, speaking)
        guard let speech = audience.eligible(incoming) else {
            invalidateDraft(incoming.turn.id, track: track)
            if audience.contextOnly(incoming) { remember(incoming) }
            handleRedirect(incoming, audience)
            return
        }
        lastFinal[track] = speech
        defer { remember(speech) }
        advance(to: speech)
        if speech.precedes(newestQuestion) {
            invalidateDraft(speech.turn.id, track: track)
            return
        }
        reconcile(speech, on: track)
        let priority = audience.directed(speech)
        if priority {
            newestQuestion = speech.turn
            invalidateRequests { $0.precedes(speech.turn) }
            if queued[track]?.speech.turn.id == speech.turn.id { makeRoomForQuestion() }
        }
        // A revised statement can become a directed question. Reassess
        // its intent and let it bypass a stalled background stream.
        if let request = latest[track], request.current, request.priority == priority, request.speech.turn.id == speech.turn.id,
           request.speech.decisionText == speech.decisionText, request.speech.turn.speaker == speech.turn.speaker, request.speech.recipient == speech.recipient,
           request.context == nil || request.context == context(for: speech) {
            // Promote the exact preview. Only a confirmed remote turn may put
            // its answer on screen. A revised qualifier gets a fresh decision.
            request.speech = speech
            display(request)
            return
        }
        consider(speech, priority: priority)
    }

    /// Measure both speculative lookups and the final match, including cache misses.
    func context(for speech: MeetingSpokenTurn) -> [MeetingExcerpt] {
        guard let coach else { return [] }
        let before = MeetingMetrics.now
        let context = memory.context(for: speech)
        coach.performance.record(.matching, MeetingMetrics.elapsed(before), warnAbove: 100)
        return context
    }

    private func consider(_ speech: MeetingSpokenTurn, priority: Bool, callerPrefix: Bool = false) {
        guard let track = speech.turn.track else { return }
        let previous = latest[track]
        if let previous, !previous.priority || previous.speech.turn.id == speech.turn.id { retire(previous) }
        serial += 1
        let request = Request(serial, speech: speech, priority: priority, callerPrefix: callerPrefix)
        // Coalesce per track. A late final from the other track contributes
        // context when this request starts, without evicting the opportunity.
        if let prior = queued[track], prior.current && prior.priority && !priority { return }
        queued.removeValue(forKey: track)?.current = false
        latest[track] = request
        if canLaunch(request) { launch(request) }
        else {
            queued[track] = request
            if priority { makeRoomForQuestion() }
        }
    }

    /// A directed question or the other track can use the free stream.
    /// Coalesce ordinary revisions from one speaker behind its active request.
    private func canLaunch(_ request: Request) -> Bool {
        guard running.count < 2 else { return false }
        return request.priority || running.values.allSatisfy { $0.speech.turn.track != request.speech.turn.track }
    }

    /// Let a superseded WebSocket response drain. Only cancel an obsolete
    /// independent HTTP stream, and wait for its task to relinquish its slot.
    private func makeRoomForQuestion() {
        guard running.count == 2, !running.values.contains(where: { $0.task?.isCancelled == true }) else { return }
        running.values.first { !$0.current && !$0.usingSocket }?.task?.cancel()
    }

    private func launchNext() {
        let ready = queued.values.filter { $0.current && canLaunch($0) }
        let next = ready.max { left, right in
            if left.priority != right.priority { return right.priority }
            return left.speech.through < right.speech.through
        }
        guard let next, let track = next.speech.turn.track else { return }
        queued[track] = nil
        launch(next)
    }

    private func launch(_ request: Request) {
        let turn = request.speech.turn
        if let track = turn.track, !turn.final, request.speech.role != .user {
            let words = turn.text.split(whereSeparator: \.isWhitespace).count
            if let prior = callerProgress[track], prior.id == turn.id {
                callerProgress[track] = (turn.id, max(prior.words, words))
            } else { callerProgress[track] = (turn.id, words) }
        }
        if let cue, cue.turnID == request.speech.turn.id {
            request.existingCue = (cue.kind, cue.evidence.split(separator: " ").count)
        }
        running[request.number] = request
        request.task = Task { [weak self] in
            guard let self else { return }
            await self.run(request)
        }
    }

    private func run(_ request: Request) async {
        defer {
            request.task = nil
            running[request.number] = nil
            launchNext()
        }
        guard request.current, let coach, let session = coach.live, session.guidance === self else { return }
        do {
            let count = try await session.respond(to: request) { [weak self] text in
                await self?.receive(text, request: request)
            }
            guard request.current, !Task.isCancelled, coach.live === session else { return }
            request.finished = true
            display(request)
            let ms = MeetingMetrics.elapsed(request.start)
            coach.performance.record(.completion, ms)
            coach.performance.metrics.event("Completed a coaching decision", ["request": request.number, "elapsed_ms": ms,
                "deltas": count, "shown": request.published ? 1 : 0, "skip": ["SKIP|", "KEEP|", "RESOLVED|"].contains(request.text) ? 1 : 0], stage: .completion)
        } catch {
            guard !Task.isCancelled, coach.live === session, !(error is CancellationError) else { return }
            let status = (error as? MeetingFailure)?.httpStatus ?? 0
            guard request.current || [401, 403, 429].contains(status) else {
                coach.performance.metrics.event("Superseded coaching decision ended", ["request": request.number], stage: .completion)
                return
            }
            coach.performance.metrics.event("Couldn’t finish a coaching decision", ["request": request.number,
                "elapsed_ms": MeetingMetrics.elapsed(request.start)], stage: .completion, level: .error, error: error)
            coach.pauseCloud((error as? MeetingFailure)?.message ?? "Couldn’t finish guidance. Review Assistant to reconnect.")
        }
    }

    private func receive(_ text: String, request: Request) {
        guard request.current, !Task.isCancelled, coach?.live?.connected == true else { return }
        request.text = text
        display(request)
    }

    private func canShowCue(for speech: MeetingSpokenTurn) -> Bool {
        if speech.turn.final { return !newerSpeech(than: speech) }
        // Reconciliation retires a request if the microphone revises its
        // claim. While the words still hold, the live draft determines who
        // spoke last. Only the submitted prefix can justify the correction.
        guard let draft = drafts[.microphone], draft.turn.id == speech.turn.id,
              draft.turn.overlap != true else { return false }
        return !newerSpeech(than: draft)
    }

    private func showCue(_ guidance: MeetingResponses.Guidance, for request: Request) -> Bool {
        let speech = request.speech
        let answer = guidance.value
        let sameCue = cue?.turnID == speech.turn.id && cue?.kind == guidance.kind
        // Keep a wrap-up still while it is being read. A revised premise,
        // resolution or different issue can retract or replace it.
        if guidance.replacesWrapUp {
            guard sameCue, request.existingCue?.kind == .refocus, cue?.evidence != speech.decisionText else { return false }
        } else if sameCue && guidance.kind == .refocus {
            return false
        }
        let key = answer.text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // A correction is grounded in a specific claim on this turn. The
        // same fix can apply again later. Other cues lack that new evidence.
        let repeated = lastCue?.text == key && (guidance.kind != .correction || lastCue?.turnID == speech.turn.id)
        guard canShowCue(for: speech), speech.turn.id != dismissed, !repeated else { return false }
        let label = guidance.kind.rawValue + (guidance.source.map { " · " + $0 } ?? "")
        let id = sameCue ? cue?.id ?? request.number : request.number
        cue = Cue(id: id, turnID: speech.turn.id, kind: guidance.kind, label: label,
                  text: answer.text, citedTurns: answer.citedTurns, evidence: speech.decisionText)
        lastCue = (key, speech.turn.id)
        return true
    }

    private func display(_ request: Request) {
        guard let coach, let live = coach.live, live.connected, live.guidance === self, request.current else { return }
        let speech = request.speech
        guard speech.turn.final || speech.role == .user, !speech.precedes(newestQuestion), let context = request.context else { return }
        let decision = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if request.finished && speech.turn.final && decision == "KEEP|" {
            memory.highlight(speech.turn.id)
        }
        guard let guidance = MeetingResponses.live(request.text, sources: live.brief.items + context, complete: request.finished,
                                                   utterance: speech.turn.text, throughWords: request.existingCue?.words ?? 0) else {
            // A delta can end inside a word. Keep the last verified prefix
            // and its dismissal state until the complete answer is known.
            if request.finished && request.published { coach.withdraw(speech.turn.id) }
            // Silence means there is nothing new to add. A cue expires on
            // revised evidence, a new turn, dismissal or explicit resolution.
            if request.finished, decision == "RESOLVED|", let existing = request.existingCue,
               cue?.turnID == speech.turn.id, cue?.kind == existing.kind {
                cue = nil
                lastCue = nil
            }
            return
        }
        let elapsed = MeetingMetrics.elapsed(request.start)
        var answer = guidance.value
        // A delayed system final can prove an earlier microphone excerpt
        // was an echo, even after this request froze its evidence.
        guard answer.citedTurns.allSatisfy(memory.contains) else { return }
        if guidance.kind == .answer {
            guard speech.role != .user else { return }
            if waitForHandoff(request) { return }
            answer.pending = !request.finished
            answer.firstMS = request.first ?? elapsed
            answer.elapsedMS = elapsed
            guard coach.publish(answer, for: speech, pin: recent.pin(for: speech)) else {
                request.current = false
                return
            }
        } else {
            guard showCue(guidance, for: request) else { return }
        }
        record(request, guidance: guidance, elapsed: elapsed, coach: coach)
    }

    private func record(_ request: Request, guidance: MeetingResponses.Guidance, elapsed: Int, coach: MeetingCoach) {
        let speech = request.speech
        if !request.published {
            if guidance.kind == .answer { lastCue = nil }
            shown.removeAll { $0.id == speech.turn.id }
            shown.append((speech.turn.id, guidance.kind))
            if shown.count > 8 { shown.removeFirst() }
        }
        request.published = true
        // A speculative response can finish before the caller's wording is
        // settled. Report readiness for display separately from network time.
        if request.finished && !request.ready {
            request.ready = true
            let total = speech.speechEnd.map(MeetingMetrics.elapsed)
            if let total { coach.performance.record(.cloudFinished, total, warnAbove: 1_500) }
            coach.performance.metrics.event("Full guidance ready for display", ["request": request.number,
                "from_speech_ms": total ?? -1, "elapsed_ms": elapsed, "cue": guidance.kind == .answer ? 0 : 1], stage: .cloudFinished)
        }
        if request.first == nil {
            request.first = elapsed
            coach.performance.record(.firstText, elapsed, warnAbove: 1_000)
        }
        if request.opening == nil && (guidance.value.text.split(whereSeparator: \.isWhitespace).count >= 6 || request.finished) {
            request.opening = elapsed
            let total = speech.speechEnd.map(MeetingMetrics.elapsed)
            coach.performance.record(.opening, elapsed, warnAbove: 1_000)
            if let total { coach.performance.record(.cloudEndToEnd, total, warnAbove: 800) }
            coach.performance.metrics.event("Usable coaching opening", ["request": request.number, "elapsed_ms": elapsed, "from_speech_ms": total ?? -1], stage: .opening)
        }
    }
}
