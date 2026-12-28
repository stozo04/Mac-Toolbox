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
        guard MeetingQuestion.recipientAllows(turn.text, name: name, others: guests, requireName: requireName),
              !MeetingQuestion.isRedirected(turn.text, normalized: speech.key) else { return nil }
        let text = MeetingQuestion.substantivePart(turn.text, name: name)
        guard !text.isEmpty else { return nil }
        var result = speech
        result.turn.text = text
        if let ask = MeetingReferenceIndex.afterIntroduction(text, name: name),
           text.dropLast(ask.count).trimmingCharacters(in: .whitespaces).hasSuffix(".") {
            result.turn.text = ask
        }
        return result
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
        let label: String
        let text: String
    }

    @MainActor final class Request {
        let number: Int
        let start = MeetingMetrics.now
        let context: [MeetingExcerpt]
        let priority: Bool
        var speech: MeetingSpokenTurn
        var current = true
        var task: Task<Void, Never>?
        var text = ""
        var finished = false
        var first: Int?
        var opening: Int?
        var published = false

        init(_ number: Int, speech: MeetingSpokenTurn, context: [MeetingExcerpt], priority: Bool) {
            self.number = number
            self.speech = speech
            self.context = context
            self.priority = priority
        }
    }

    weak var coach: MeetingCoach?
    private(set) var cue: Cue?
    private var lastCue: String?
    private var dismissed: String?
    private var turns = MeetingLiveTurns()
    private var memory = MeetingConversationMemory()
    private var quiet = [MeetingTrack: Task<Void, Never>]()
    private var audiences = [MeetingTrack: MeetingAudience]()
    private var drafts = [MeetingTrack: MeetingSpokenTurn]()
    private var lastFinal = [MeetingTrack: MeetingSpokenTurn]()
    private var latest = [MeetingTrack: Request]()
    private var running = [Int: Request]()
    private var queued: Request?
    private var serial = 0
    private var newestQuestion = -Double.infinity
    private var latestSpeech = -Double.infinity

    func reset() {
        for request in running.values {
            request.current = false
            request.task?.cancel()
        }
        for task in quiet.values { task.cancel() }
        quiet.removeAll()
        running.removeAll()
        queued = nil
        latest.removeAll()
        drafts.removeAll()
        lastFinal.removeAll()
        audiences.removeAll()
        turns = MeetingLiveTurns()
        memory = MeetingConversationMemory()
        cue = nil
        dismissed = nil
        lastCue = nil
        newestQuestion = -.infinity
        latestSpeech = -.infinity
    }

    func dismissCue(_ id: Int) {
        guard let cue, cue.id == id else { return }
        dismissed = cue.turnID
        self.cue = nil
    }

    func retract(_ track: MeetingTrack) {
        if let draft = drafts.removeValue(forKey: track) { invalidateDraft(draft.turn.id, track: track) }
        if turns.pending[track] != nil { activity(.quiet, on: track) }
    }

    func activity(_ activity: MeetingSignal.Activity, on track: MeetingTrack) {
        switch activity {
        case .continuing: quiet.removeValue(forKey: track)?.cancel()
        case .quiet:
            quiet.removeValue(forKey: track)?.cancel()
            if let pending = turns.take(track), let audience = audiences[track] {
                drafts[track] = nil
                observe(pending, drafts[.microphone] != nil)
                settle(pending, audience)
            }
        }
    }

    func hear(_ input: MeetingSpokenTurn, audience: MeetingAudience, forced: Bool = false,
              quietMS: Int? = nil, preview: Bool = false, speaking: Bool = false) {
        guard let track = input.turn.track, let coach, coach.automatic else { return }
        guard coach.live?.connected == true else {
            coach.pauseCloud("ChatGPT disconnected. Reconnect in Settings.")
            return
        }
        let update = turns.accept(input, forced: forced)
        if let history = update.history, let eligible = audience.eligible(history) {
            memory.remember(eligible)
            observe(history, speaking)
            return
        }
        guard !update.settled.isEmpty || update.continuing else { return }
        quiet.removeValue(forKey: track)?.cancel()
        // A reply starting after the caller stopped is an independent handoff.
        // Overlap or a partial microphone hypothesis is not.
        if input.role == .user, input.turn.final, input.turn.overlap != true,
           let end = turns.pending[.system]?.end, input.turn.offset >= end {
            activity(.quiet, on: .system)
        }
        for turn in update.settled {
            drafts[track] = nil
            let owner = turn.turn.id == input.turn.id ? audience : audiences[track] ?? audience
            observe(turn, speaking)
            settle(turn, owner)
        }
        audiences[track] = audience
        guard let draft = update.draft else { return }
        if draft.turn.overlap != true && !draft.turn.isShortReply && draft.turn.text.split(whereSeparator: \.isWhitespace).count > 1 {
            advance(to: draft)
        }
        checkpoint(draft, audience, quiet: preview)
        drafts[track] = draft
        if forced && input.turn.final {
            // If the audio source falls silent without further callbacks, wait
            // only the unused portion of the engine's existing quiet interval.
            let delay = max(0, Int(MeetingLiveTurns.quietSeconds * 1_000) - (quietMS ?? 0))
            quiet[track] = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.activity(.quiet, on: track)
            }
        }
    }

    private func observe(_ speech: MeetingSpokenTurn, _ speaking: Bool) {
        guard speech.role != .unknown else { return }
        coach?.observeReply(speech.turn, end: speech.end, speaking: speech.role == .caller && speaking)
    }

    private func advance(to speech: MeetingSpokenTurn) {
        guard speech.turn.offset > latestSpeech else { return }
        latestSpeech = speech.turn.offset
        if let cue, cue.turnID != speech.turn.id { self.cue = nil }
    }

    private func checkpoint(_ draft: MeetingSpokenTurn, _ audience: MeetingAudience, quiet: Bool) {
        guard let track = draft.turn.track else { return }
        let old = drafts[track]
        let request = latest[track]
        let same = request?.speech.turn.id == draft.turn.id
        if same, let request, !draft.wording.hasPrefix(request.speech.wording) || draft.turn.overlap == true {
            invalidateDraft(draft.turn.id, track: track)
        }
        // Local lookup is safe even while the words are still changing.
        _ = memory.context(for: draft)
        guard let old, old.turn.id == draft.turn.id, draft.turn.overlap != true else { return }
        // Compare successive hypotheses. Share only their common word prefix
        // during continuous speech. Never treat a decoder pass as a question.
        let words = draft.turn.text.split(whereSeparator: \.isWhitespace)
        let prior = old.turn.text.split(whereSeparator: \.isWhitespace)
        let stable = zip(words, prior).prefix(while: ==).count
        let sent = same ? request?.speech.turn.text.split(whereSeparator: \.isWhitespace).count ?? 0 : 0
        var candidate = draft
        if !quiet {
            // Batch new evidence into phrases instead of issuing a request per token.
            guard draft.role == .user, stable - sent >= 8 else { return }
            if same, let request, request.current && !request.finished { return }
            candidate.turn.text = words.prefix(stable).joined(separator: " ")
        }
        guard let speech = audience.eligible(candidate), !same || request?.speech.wording != speech.wording else { return }
        // Only the finalizer knows the end of the caller's turn. Give probable
        // questions a head start, then consider every other eligible statement.
        if draft.role != .user && !audience.directed(speech) { return }
        consider(speech, priority: quiet && audience.directed(speech))
    }

    private func invalidateDraft(_ id: String, track: MeetingTrack) {
        if let request = latest[track], !request.speech.turn.final, request.speech.turn.id == id {
            request.current = false
            latest[track] = nil
        }
        if cue?.turnID == id { cue = nil }
    }

    private func settle(_ incoming: MeetingSpokenTurn, _ audience: MeetingAudience) {
        guard let track = incoming.turn.track else { return }
        let other: MeetingTrack = track == .microphone ? .system : .microphone
        let echo = lastFinal[other].map { abs(incoming.turn.offset - $0.turn.offset) < 3 && incoming.key == $0.key } ?? false
        guard let speech = audience.eligible(incoming), !echo else {
            invalidateDraft(incoming.turn.id, track: track)
            return
        }
        lastFinal[track] = speech
        defer { memory.remember(speech) }
        advance(to: speech)
        if speech.turn.offset < newestQuestion {
            invalidateDraft(speech.turn.id, track: track)
            return
        }
        let priority = audience.directed(speech)
        if priority {
            newestQuestion = speech.turn.offset
            for request in running.values where request.speech.turn.offset < newestQuestion { request.current = false }
            if let queued, queued.speech.turn.offset < newestQuestion { queued.current = false }
        }
        if let request = latest[track], request.current, request.speech.turn.id == speech.turn.id,
           request.speech.wording == speech.wording, request.speech.turn.speaker == speech.turn.speaker {
            // Promote the exact preview. Only a confirmed remote turn may put
            // its answer on screen. A revised qualifier gets a fresh decision.
            request.speech = speech
            display(request)
            return
        }
        invalidateDraft(speech.turn.id, track: track)
        consider(speech, priority: priority)
    }

    private func consider(_ speech: MeetingSpokenTurn, priority: Bool) {
        guard let track = speech.turn.track, let coach else { return }
        let before = MeetingMetrics.now
        let context = memory.context(for: speech)
        coach.performance.record(.matching, MeetingMetrics.elapsed(before), warnAbove: 100)
        let previous = latest[track]
        if let previous, !previous.priority || previous.speech.turn.id == speech.turn.id { previous.current = false }
        serial += 1
        let request = Request(serial, speech: speech, context: context, priority: priority)
        // A new directed question may bypass one occupied socket over streaming
        // HTTP. Ordinary revisions leave the socket alone and coalesce behind it.
        if running.count >= (priority ? 2 : 1) {
            if let queued, queued.current, queued.priority && !priority { return }
            queued?.current = false
            queued = request
        } else { launch(request) }
        latest[track] = request
    }

    private func launch(_ request: Request) {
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
            if let queued, running.count < (queued.priority ? 2 : 1) {
                self.queued = nil
                if queued.current { launch(queued) }
            }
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
                "deltas": count, "shown": request.published ? 1 : 0, "skip": request.text.hasPrefix("SKIP|") ? 1 : 0], stage: .completion)
        } catch {
            guard !Task.isCancelled, coach.live === session, !(error is CancellationError) else { return }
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

    private func display(_ request: Request) {
        guard let coach, let live = coach.live, live.connected, live.guidance === self, request.current else { return }
        let speech = request.speech
        guard speech.turn.final || speech.role == .user, speech.turn.offset >= newestQuestion else { return }
        guard let guidance = MeetingResponses.live(request.text, sources: live.brief.items + request.context, complete: request.finished) else {
            if request.published { coach.withdraw(speech.turn.id) }
            return
        }
        let elapsed = MeetingMetrics.elapsed(request.start)
        var answer = guidance.value
        if guidance.kind == .answer {
            guard speech.role != .user else { return }
            answer.pending = !request.finished
            answer.firstMS = request.first ?? elapsed
            answer.elapsedMS = elapsed
            coach.publish(answer, for: speech)
        } else {
            let key = MeetingTopic.normalized(answer.text)
            guard speech.turn.offset >= latestSpeech, speech.turn.id != dismissed, lastCue != key else { return }
            let label = guidance.kind.rawValue + (guidance.source.map { " · " + $0 } ?? "")
            cue = Cue(id: request.number, turnID: speech.turn.id, label: label, text: answer.text)
            lastCue = key
        }
        request.published = true
        if request.first == nil {
            request.first = elapsed
            coach.performance.record(.firstText, elapsed, warnAbove: 1_000)
        }
        if request.opening == nil && (answer.text.split(whereSeparator: \.isWhitespace).count >= 6 || request.finished) {
            request.opening = elapsed
            let total = speech.speechEnd.map(MeetingMetrics.elapsed)
            coach.performance.record(.opening, elapsed, warnAbove: 1_000)
            if let total { coach.performance.record(.cloudEndToEnd, total, warnAbove: 1_000) }
            coach.performance.metrics.event("Usable coaching opening", ["request": request.number, "elapsed_ms": elapsed, "from_speech_ms": total ?? -1], stage: .opening)
        }
    }
}
