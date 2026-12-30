import Foundation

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

    weak var coach: MeetingCoach?
    private(set) var cue: Cue?
    private var lastCue: (text: String, turnID: String)?
    // Local presentation metadata, independent of speech and source storage.
    private var shown = [(id: String, kind: MeetingResponses.Intervention)]()

    /// Pull in only the approved spoken question, never the text of the pin.
    var activeQuestion: String? { coach?.pin.flatMap { $0.visible ? $0.id : nil } }

    func intervention(for source: MeetingExcerpt.SpokenSource) -> String? {
        // A visible draft can prevent a duplicate while it streams. Derive
        // that state from the pin so withdrawal cannot leave a handled mark.
        guard let id = source.segmentIDs.first else { return nil }
        if id == activeQuestion, coach?.online?.pending == true { return MeetingResponses.Intervention.answer.rawValue }
        return shown.last { $0.id == id }?.kind.rawValue
    }

    private var dismissed: String?
    private let turns = MeetingTurnBuffer()
    private var memory = MeetingConversationMemory()
    private var recent = MeetingRecentSpeech()
    private var audiences = [MeetingTrack: MeetingAudience]()
    private var drafts = [MeetingTrack: MeetingSpokenTurn]()
    private var lastFinal = [MeetingTrack: MeetingSpokenTurn]()
    // Recognition can alternate between a full preview and a shorter rough
    // transcript. Retiring a request must not send its opening again.
    // Apple can start a second draft before the first one finalizes.
    // Withheld words and submitted prefixes belong to their own row.
    private var callerProgress = [String: MeetingCallerProgress]()
    private var silentChecks = [(id: String, text: String)]()
    private var latest = [MeetingTrack: Request]()
    private var running = [Int: Request]()
    // A single microphone can carry both sides, including consecutive
    // questions. Coalesce revisions by row and bound the unsent backlog.
    private enum QueueSlot: Hashable { case input(MeetingTrack), shared(String) }
    private static let sharedLimit = 8
    private var queued = [QueueSlot: Request]()
    private var serial = 0
    // Keep the last validated shared answer and any competing streams
    // until a newer answer validates. Never send these texts as evidence.
    private var sharedAnswers = [Int: Request]()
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
        silentChecks.removeAll()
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
        sharedAnswers.removeAll()
        awaitingHandoff = nil
        awaitingCallerWords = false
    }

    func dismissCue(_ id: Int) {
        guard let cue, cue.id == id else { return }
        dismissed = cue.turnID
        self.cue = nil
    }

    /// A corrected name can redirect speech already queued behind preparation.
    /// Recheck locally and never recover words previously excluded from sharing.
    func updateAudience(_ audience: MeetingAudience) {
        for track in audiences.keys { audiences[track] = audience }
        let hadVisibleAnswer = activeQuestion != nil
        let excluded = memory.excluded(by: audience)
        var withdrawn = excluded
        var rerouted = Set<Int>()
        var pending = running.merging(sharedAnswers) { first, _ in first }
        for request in queued.values { pending[request.number] = request }
        for request in latest.values { pending[request.number] = request }
        if let held = awaitingHandoff { pending[held.number] = held }
        for request in pending.values where request.current && request.speech.role != .user {
            // The recognized suffix can already address a guest even when
            // the shorter stable prefix is still waiting for preparation.
            if !request.speech.turn.final, let track = request.speech.turn.track, let full = drafts[track],
               full.turn.id == request.speech.turn.id, audience.eligible(full, previous: callerProgress[full.turn.id]) == nil {
                withdrawn.insert(full.turn.id)
                continue
            }
            let recipient = MeetingQuestion.recipient(request.speech.routingText, name: audience.name, others: audience.guests)
            if !recipient.allows(requireName: audience.requireName) {
                withdrawn.insert(request.speech.turn.id)
            } else if request.speech.role == .caller {
                let signal = audience.signal(for: recipient)
                if request.context != nil, signal != request.speech.recipient { rerouted.insert(request.number) }
                request.speech.recipient = signal
            }
        }
        // Strict mode still permits unnamed statements in future context.
        if !excluded.isEmpty { memory.removeAll(excluded) }
        if !withdrawn.isEmpty { withdrawGuidance(for: withdrawn) }
        for request in pending.values where request.current && (rerouted.contains(request.number) || request.includesAny(excluded)) {
            retire(request)
            // A separate question is still valid. Replace its stale
            // context only before the first delta, never replay a reply.
            let speech = request.speech
            if speech.role != .user, speech.turn.final, !speech.precedes(newestQuestion),
               let track = speech.turn.track, latest[track] === request, request.canRefresh {
                consider(speech, priority: audience.directed(speech))
            }
        }
        // A guest correction can withdraw a preview just like a malformed
        // completion. Reconsider older results only after all exclusions.
        if hadVisibleAnswer, coach?.anchor == nil { restoreSharedAnswer() }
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
            defer { callerProgress[history.turn.id] = nil }
            guard !isEcho(history, speaking: speaking) else { return }
            if let eligible = audience.eligible(history, previous: callerProgress[history.turn.id]) { remember(eligible) }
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
            if drafts[track]?.turn.id == turn.turn.id { drafts[track] = nil }
            let owner = turn.segmentIDs.contains(input.turn.id) ? audience : audiences[track] ?? audience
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
        // Once another row starts we can no longer validate the earlier
        // prefix against this track’s full draft. Wait for its final text.
        if let old, old.turn.id != draft.turn.id { invalidateDraft(old.turn.id, track: track) }
        let allowed = audience.eligible(draft, previous: callerProgress[draft.turn.id])
        if let allowed, allowed.localIntroduction != nil {
            callerProgress[draft.turn.id] = MeetingCallerProgress(allowed, previous: callerProgress[draft.turn.id], sent: false)
        }
        // Ordinary rough revisions can still confirm a sent preview. An
        // excluded address or protected preface must take effect now, even
        // if a request is waiting for preparation or transport recovery.
        if draft.role == .user || draft.turn.overlap == true {
            reconcile(draft, on: track)
        } else if let allowed {
            if quiet || allowed.localIntroduction != nil || queued.values.contains(where: { $0.speech.turn.id == draft.turn.id }) {
                reconcile(allowed, on: track)
            }
        } else {
            invalidateDraft(draft.turn.id, track: track)
        }
        let request = latest[track]
        let same = request?.speech.turn.id == draft.turn.id
        if draft.turn.id == dismissed { return }
        // Local lookup is safe even while the words are still changing.
        _ = context(for: draft)
        guard let old, old.turn.id == draft.turn.id, let allowed else { return }
        // Compare successive hypotheses. Share only their common word prefix
        // during continuous speech. Never treat a decoder pass as a question.
        let words = draft.turn.text.split(whereSeparator: \.isWhitespace)
        let prior = old.turn.text.split(whereSeparator: \.isWhitespace)
        let stable = zip(words, prior).prefix(while: ==).count
        let sent = same ? request?.speech.turn.text.split(whereSeparator: \.isWhitespace).count ?? 0 : 0
        let heard = callerProgress[draft.turn.id]?.words ?? 0
        var candidate = draft
        if !quiet {
            // Appending a new segment repeats the preceding text by
            // construction. Wait for two hypotheses of the same audio.
            guard old.followingIDs == draft.followingIDs, stable - max(sent, heard) >= 8 else { return }
            candidate.turn.text = words.prefix(stable).joined(separator: " ")
            if draft.role == .user {
                // Silence on a longer sentence need not apply if a
                // qualification disappears. Require an exact prior check.
                let prefix = candidate.decisionText
                guard !silentChecks.contains(where: { $0.id == draft.turn.id && $0.text == prefix }) else { return }
            }
        }
        guard !recent.echoesEarlier(candidate), let speech = quiet ? allowed : audience.eligible(candidate, previous: callerProgress[draft.turn.id]),
              !same || request?.speech.decisionText != speech.decisionText else { return }
        // Shortening can hide the beginning of a request from the
        // introduction filter. Never restore words it already excluded.
        guard callerProgress[draft.turn.id]?.restoresIntroduction(speech) != true,
              quiet || allowed.turn.text.split(whereSeparator: \.isWhitespace).starts(with: speech.turn.text.split(whereSeparator: \.isWhitespace)) else { return }
        // A brief pause can be a request, a statement or a change of
        // direction. Let the model decide. A likely question may bypass
        // background work. No provisional remote answer is visible.
        let priority = audience.directed(speech)
        if same, let request, request.current && !request.finished, !quiet || (!priority && speech.role != .caller) { return }
        consider(speech, priority: priority, callerPrefix: !quiet && speech.role == .caller)
    }

    private func retire(_ request: Request) {
        request.current = false
        if awaitingHandoff === request { awaitingHandoff = nil }
        sharedAnswers[request.number] = nil
        if request.published, !request.finished { coach?.withdraw(request.speech.turn.id) }
    }

    private func invalidateRequests(where matches: (MeetingSpokenTurn) -> Bool) {
        sharedAnswers = sharedAnswers.filter { !matches($0.value.speech) }
        if let held = awaitingHandoff, matches(held.speech) { retire(held) }
        for request in running.values where matches(request.speech) { retire(request) }
        for (slot, request) in queued where matches(request.speech) {
            retire(request)
            queued[slot] = nil
        }
    }

    /// A new hypothesis can retract a pending request without changing
    /// the earlier, shorter statement that justified the visible cue.
    private func reconcile(_ speech: MeetingSpokenTurn, on track: MeetingTrack) {
        let id = speech.turn.id
        if speech.turn.overlap == true { invalidateDraft(id, track: track); return }
        let words = speech.decisionText
        func includes(_ prefix: String) -> Bool { words == prefix || words.hasPrefix(prefix + " ") }
        if track == .microphone {
            silentChecks.removeAll { $0.id != id || !includes($0.text) }
        }
        if let cue, cue.turnID == id, !includes(cue.evidence) { self.cue = nil; lastCue = nil }
        if let request = latest[track], request.speech.turn.id == id, !request.speech.turn.final, !includes(request.speech.decisionText) {
            retire(request)
            latest[track] = nil
        }
    }

    private func invalidateDraft(_ id: String, track: MeetingTrack) {
        if track == .microphone { silentChecks.removeAll() }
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
        guard let copy = recent.record(speech, speaking: speaking) else { return false }
        let id = copy.turn.id
        if id == speech.turn.id { return true }
        memory.removeAll([id])
        withdrawGuidance(for: [id])
        return false
    }

    private func withdrawGuidance(for ids: Set<String>) {
        shown.removeAll { ids.contains($0.id) }
        lastFinal = lastFinal.filter { !ids.contains($0.value.turn.id) }
        invalidateRequests { ids.contains($0.turn.id) }
        latest = latest.filter { !ids.contains($0.value.speech.turn.id) }
        if let question = newestQuestion, ids.contains(question.id) { newestQuestion = nil }
        if let cue, ids.contains(cue.turnID) || !ids.isDisjoint(with: cue.citedTurns) {
            self.cue = nil
            lastCue = nil
        }
        coach?.discardSpeech(ids)
    }

    private func remember(_ speech: MeetingSpokenTurn) {
        // Non-addressed statements may enter as context only. Keep the same
        // exclusion if a shorter final no longer looks like a request.
        if callerProgress[speech.turn.id]?.restoresIntroduction(speech) == true { return }
        silentChecks.removeAll()
        memory.remember(speech)
        // The microphone and call can finish out of order. If the question
        // already left without earlier speech, refresh that revision only
        // before the first delta. Never replay a partial response.
        let track: MeetingTrack = speech.sharedMicrophone ? .microphone : .system
        guard let request = latest[track], request.current, request.speech.turn.final,
              request.speech.turn.id != speech.turn.id, request.canRefresh,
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
        defer {
            callerProgress[incoming.turn.id] = nil
            resolveHandoff(on: track)
        }
        guard !isEcho(incoming, speaking: speaking) else {
            invalidateDraft(incoming.turn.id, track: track)
            return
        }
        observe(incoming, speaking)
        guard var speech = audience.eligible(incoming, previous: callerProgress[incoming.turn.id]), callerProgress[incoming.turn.id]?.restoresIntroduction(speech) != true else {
            invalidateDraft(incoming.turn.id, track: track)
            if audience.contextOnly(incoming) { remember(incoming) }
            handleRedirect(incoming, audience)
            return
        }
        speech.clarificationOnly = callerProgress[incoming.turn.id]?.needsClarification(for: speech) == true
        lastFinal[track] = speech
        defer { remember(speech) }
        advance(to: speech)
        if speech.precedes(newestQuestion) {
            invalidateDraft(speech.turn.id, track: track)
            return
        }
        reconcile(speech, on: track)
        let priority = audience.directed(speech)
        // With one shared input, a question mark can be the listener asking
        // for clarification. Supersede only after the model chooses an answer.
        if priority && !speech.sharedMicrophone {
            newestQuestion = speech.turn
            invalidateRequests { $0.precedes(speech.turn) }
        }
        // A revised statement can become a directed question. Reassess
        // its intent and let it bypass a stalled background stream.
        if !speech.clarificationOnly, let request = latest[track], request.current, request.priority == priority, request.speech.turn.id == speech.turn.id,
           request.speech.decisionText == speech.decisionText, request.speech.turn.speaker == speech.turn.speaker, request.speech.recipient == speech.recipient,
           request.context == nil || request.context == context(for: speech) {
            // Promote the exact preview. Only a confirmed remote turn may put
            // its answer on screen. A revised qualifier gets a fresh decision.
            request.speech = speech
            if queued.values.contains(where: { $0 === request }) {
                makeRoom(for: request)
                launchNext()
            } else { display(request) }
            return
        }
        consider(speech, priority: priority)
    }

    /// Measure both speculative lookups and the final match, including cache misses.
    func context(for speech: MeetingSpokenTurn) -> [MeetingExcerpt] {
        guard let coach else { return [] }
        let before = MeetingMetrics.now
        let context = memory.context(for: speech, active: activeQuestion)
        coach.performance.record(.matching, MeetingMetrics.elapsed(before), warnAbove: 100)
        return context
    }

    private func consider(_ speech: MeetingSpokenTurn, priority: Bool, callerPrefix: Bool = false) {
        guard let track = speech.turn.track else { return }
        let previous = latest[track]
        // Both sides can arrive on one microphone. A reply on a different row
        // need not cancel an implied request already being considered. Keep the
        // same two-stream bound and retire an older result when a newer one wins.
        if let previous {
            let independent = previous.speech.turn.final && speech.sharedMicrophone
            if previous.speech.turn.id == speech.turn.id || !previous.speech.turn.final || (!independent && !previous.priority) { retire(previous) }
        }
        serial += 1
        let request = Request(serial, speech: speech, priority: priority, callerPrefix: callerPrefix)
        let slot: QueueSlot = speech.sharedMicrophone ? .shared(speech.turn.id) : .input(track)
        if let prior = queued[slot], prior.current && prior.priority && !priority { return }
        queued.removeValue(forKey: slot)?.current = false
        latest[track] = request
        if canLaunch(request) { launch(request) }
        else {
            queued[slot] = request
            if speech.sharedMicrophone {
                queued = queued.filter { $0.value.current }
                if queued.count > Self.sharedLimit {
                    // Drop a draft before a final, then the oldest ordinary
                    // statement before giving up a directed question.
                    let victim = queued.min { lhs, rhs in
                        let left = lhs.value, right = rhs.value
                        if left.speech.turn.final != right.speech.turn.final { return !left.speech.turn.final }
                        if left.priority != right.priority { return !left.priority }
                        return left.number < right.number
                    }
                    if let victim { queued.removeValue(forKey: victim.key)?.current = false }
                }
            }
            if request.current { makeRoom(for: request) }
        }
    }

    /// A fuller caller preview may turn a statement into an implied request.
    /// Let it pass its own obsolete prefix, even without a question mark.
    /// Other background work from one speaker stays coalesced.
    private func canLaunch(_ request: Request) -> Bool {
        running.count < 2 && running.values.allSatisfy { request.canPass($0) }
    }

    /// Let a superseded WebSocket response drain. Only cancel an obsolete
    /// independent HTTP stream, and wait for its task to relinquish its slot.
    private func makeRoom(for request: Request) {
        guard running.count == 2, running.values.allSatisfy({ request.canPass($0) && $0.task?.isCancelled != true }) else { return }
        running.values.first { !$0.current && !$0.usingSocket }?.task?.cancel()
    }

    private func launchNext() {
        let ready = queued.filter { $0.value.current && canLaunch($0.value) }
        let next = ready.max { left, right in
            if left.value.priority != right.value.priority { return right.value.priority }
            if left.value.speech.sharedMicrophone && right.value.speech.sharedMicrophone {
                return left.value.number > right.value.number
            }
            return left.value.speech.through < right.value.speech.through
        }
        guard let next else { return }
        queued[next.key] = nil
        launch(next.value)
    }

    private func launch(_ request: Request) {
        let turn = request.speech.turn
        if request.speech.role != .user, !turn.final {
            callerProgress[turn.id] = MeetingCallerProgress(request.speech, previous: callerProgress[turn.id], sent: true)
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
            guard running[request.number] === request, coach.live === session, !(error is CancellationError) else { return }
            let failure = error as? MeetingFailure
            guard (request.current && !Task.isCancelled) || failure?.requiresReview == true else {
                coach.performance.metrics.event("Superseded coaching decision ended", ["request": request.number], stage: .completion)
                return
            }
            coach.performance.metrics.event("Couldn’t finish a coaching decision", ["request": request.number,
                "elapsed_ms": MeetingMetrics.elapsed(request.start)], stage: .completion, level: .error, error: error)
            coach.pauseCloud(failure?.message ?? "Couldn’t finish guidance. Review Assistant to reconnect.")
        }
    }

    private func receive(_ text: String, request: Request) {
        guard request.current, !Task.isCancelled, coach?.live?.connected == true else { return }
        request.receivedOutput = true
        guard !text.isEmpty else { return }
        if request.firstDelta == nil { request.firstDelta = MeetingMetrics.elapsed(request.start) }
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
        } else if sameCue && (guidance.kind == .refocus || guidance.kind == .hint) {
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

    private func commitAnswer(_ turn: MeetingTurn) {
        newestQuestion = turn
        invalidateRequests { $0.precedes(turn) }
    }

    private func holdSharedAnswer(_ request: Request, coach: MeetingCoach) -> Bool {
        let speech = request.speech
        sharedAnswers[request.number] = request
        if request.finished { commitAnswer(speech.turn) }
        // Older results can finish while the newer preview is in view.
        // Hold them without flashing or counting an opening.
        if sharedAnswers.values.contains(where: { speech.precedes($0.speech.turn) }) { return true }
        if let pin = coach.pin, !pin.visible, pin.id != speech.turn.id {
            invalidateRequests { $0.turn.id == pin.id }
        }
        return false
    }

    private func rejectAnswer(_ request: Request, coach: MeetingCoach) {
        sharedAnswers[request.number] = nil
        let turn = request.speech.turn
        guard request.published, coach.anchor == turn.id else { return }
        let dismissed = coach.pin?.visible == false
        coach.withdraw(turn.id)
        request.published = false
        guard request.speech.sharedMicrophone else { return }
        if dismissed {
            // Dismissing a provisional answer also closes the earlier pin.
            commitAnswer(turn)
        } else { restoreSharedAnswer() }
    }

    private func restoreSharedAnswer() {
        if let earlier = sharedAnswers.values.max(by: { $0.speech.precedes($1.speech.turn) }) { display(earlier) }
    }

    private func display(_ request: Request) {
        guard let coach, let live = coach.live, live.connected, live.guidance === self, request.current else { return }
        let speech = request.speech
        guard speech.turn.final || speech.role == .user, !speech.precedes(newestQuestion), let context = request.context else { return }
        let decision = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only skip shared words the model already considered and left
        // silent. A withdrawn correction may need to appear again.
        if request.finished && speech.role == .user {
            let silent = !request.published && (decision == "SKIP|" || decision == "KEEP|")
            if silent && !speech.turn.final && context == self.context(for: speech) {
                silentChecks.append((speech.turn.id, speech.decisionText))
                if silentChecks.count > 8 { silentChecks.removeFirst() }
            } else { silentChecks.removeAll() }
        }
        if request.finished && speech.turn.final && decision == "KEEP|" {
            memory.highlight(speech.turn.id)
        }
        guard let guidance = MeetingResponses.live(request.text, sources: live.brief.items + context, complete: request.finished,
                                                   utterance: speech.turn.text, throughWords: request.existingCue?.words ?? 0) else {
            // A delta can end inside a word. Keep the last verified prefix
            // and its dismissal state until the complete answer is known.
            if request.finished { rejectAnswer(request, coach: coach) }
            // Silence means there is nothing new to add. A cue expires on
            // revised evidence, a new turn, dismissal or explicit resolution.
            if request.finished, decision == "RESOLVED|", let existing = request.existingCue,
               cue?.turnID == speech.turn.id, cue?.kind == existing.kind {
                cue = nil
                lastCue = nil
            }
            return
        }
        guard !speech.clarificationOnly || guidance.kind == .ask else { return }
        let now = MeetingMetrics.now
        let elapsed = max(0, Int((now - request.start).rounded()))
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
            if speech.sharedMicrophone && holdSharedAnswer(request, coach: coach) { return }
            guard coach.publish(answer, for: speech, pin: recent.pin(for: speech)) else {
                retire(request)
                return
            }
        } else {
            if guidance.kind == .hint {
                guard speech.role != .caller else { return }
                if let question = request.activeQuestion, activeQuestion != question { return }
            }
            guard showCue(guidance, for: request) else { return }
        }
        record(request, guidance: guidance, at: now, elapsed: elapsed, coach: coach)
    }

    private func record(_ request: Request, guidance: MeetingResponses.Guidance, at now: Double, elapsed: Int, coach: MeetingCoach) {
        let speech = request.speech
        if !request.published && guidance.kind == .answer { lastCue = nil }
        request.published = true
        if request.first == nil {
            request.first = elapsed
            coach.performance.record(.firstText, elapsed, warnAbove: 1_000)
        }
        // A speculative response can finish before the caller's wording is
        // settled. Report readiness for display separately from network time.
        request.opening.observe(guidance.value.text, at: now, complete: request.finished)
        guard request.finished, !request.ready, let opening = request.opening.delay(since: request.start) else { return }
        request.ready = true
        // Only a completed intervention can leave a lasting handled mark.
        shown.removeAll { $0.id == speech.turn.id }
        shown.append((speech.turn.id, guidance.kind))
        if shown.count > 8 { shown.removeFirst() }
        let delay = speech.speechEnd.flatMap { request.opening.delay(since: $0) }
        let total = speech.speechEnd.map(MeetingMetrics.elapsed)
        if guidance.kind == .answer {
            if let delay { coach.performance.recordLiveAnswer(delay) }
            if let sent = request.dispatched, let delta = request.firstDelta {
                coach.performance.record(.liveFirstDelta, delta - sent)
                coach.performance.record(.liveAfterDelta, opening - delta)
            }
        }
        coach.performance.record(.opening, opening, warnAbove: 1_000)
        if let delay { coach.performance.record(.cloudEndToEnd, delay, warnAbove: 800) }
        if let total { coach.performance.record(.cloudFinished, total, warnAbove: 1_500) }
        coach.performance.metrics.event("Usable coaching opening", ["request": request.number, "elapsed_ms": opening, "from_speech_ms": delay ?? -1], stage: .opening)
        coach.performance.metrics.event("Full guidance ready for display", ["request": request.number,
            "from_speech_ms": total ?? -1, "elapsed_ms": elapsed, "cue": guidance.kind == .answer ? 0 : 1], stage: .cloudFinished)
    }
}
