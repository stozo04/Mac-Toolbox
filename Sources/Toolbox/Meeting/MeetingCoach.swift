import Foundation

/// Each submission owns its tasks. A new selection never replays a previous question.
@MainActor @Observable
final class MeetingCoach {
    let plan: MeetingOpenAI
    let performance: MeetingPerformance
    let references: MeetingReferences
    private var referenceID: UUID?
    private var referenceRevision = 0
    private(set) var live: MeetingLiveAssistant?
    private var previousQuestion: MeetingFollowUp?
    private(set) var materials: MeetingMaterials?
    var context = MeetingContext.interview {
        didSet {
            guard context != oldValue else { return }
            automatic = false
            shared = []
            discardMaterials()
            clear()
            last = ""
            input = ""
        }
    }

    func includes(_ item: MeetingReference) -> Bool {
        item.belongs(to: prep) && context.includes(company: item.company)
    }

    func use(_ snapshot: MeetingMaterials) {
        discardMaterials()
        guard snapshot.context == context, snapshot.referenceRevision == references.revision else { return }
        materials = snapshot
    }

    func discardMaterials() {
        live?.close()
        live = nil
        materials = nil
        previousQuestion = nil
    }

    func activate(_ brief: MeetingBrief, at clock: Double, paused: Bool = false) {
        guard mode == .chatGPT, plan.ready, !plan.welcome, brief.group == context else { return }
        discardMaterials()
        clear()
        enableAtStart(clock)
        pausedCloud = nil
        let session = MeetingLiveAssistant(brief: brief, plan: plan, performance: performance)
        live = session
        session.onFailure = { [weak self, weak session] reason in
            guard let self, let session, self.live === session else { return }
            self.pauseCloud(reason)
        }
        if paused { session.close(pausing: true) } else { session.start() }
    }

    func changedSources() {
        if live != nil {
            automatic = false
            clear()
            pausedCloud = "Sources changed. Review them before turning Assistant back on."
        }
        previousQuestion = nil
        if materials != nil { discardMaterials(); clear() }
    }

    // Live advice is view state only. It never becomes speech, a note or input to another request.
    struct Advice {
        let local: MeetingSuggestion?
        let online: MeetingSuggestion?
        let reference: MeetingReference?
        var empty: Bool { local == nil && online == nil && reference == nil }
    }
    private struct Previous {
        let local: MeetingSuggestion?
        let online: MeetingSuggestion?
        let referenceID: UUID?
        let revision: Int
    }
    private var previous = [String: Previous]()
    private var rejections = [String: MeetingResponses.Rejection]()
    private(set) var anchor: String?
    private(set) var pin: MeetingAnswerPin?
    private var latestReply: (turn: MeetingTurn, end: Double?)?

    func dismissPin(_ id: String) {
        guard pin?.id == id, pin?.visible == true else { return }
        pin?.dismiss()
        performance.metrics.event("Dismissed pinned answer", stage: .matching)
    }

    func restorePin(_ id: String) {
        guard automatic, pin?.id == id, pin?.visible == false else { return }
        pin?.showAgain()
        performance.metrics.event("Reopened pinned answer", stage: .matching)
    }

    func observeReply(_ turn: MeetingTurn, end: Double?, speaking: Bool) {
        guard automatic, turn.final, turn.overlap != true, !turn.isShortReply else { return }
        if turn.track == .microphone {
            if latestReply?.turn.offset ?? -1 < turn.offset { latestReply = (turn, end) }
        } else if let reply = latestReply?.turn, abs(turn.offset - reply.offset) < 3,
                  MeetingTopic.normalized(turn.text) == MeetingTopic.normalized(reply.text) { return }
        guard pin?.visible == true else { return }
        if pin?.observe(turn, end: end, speaking: speaking) == true {
            performance.metrics.event("Released answer after speaker handoff", [
                "sequence": turn.sequence, "reply_words": pin?.replyWords ?? 0
            ], stage: .matching)
        }
    }

    func advice(for id: String) -> Advice? {
        let result: Advice
        if anchor == id {
            result = Advice(local: local, online: online, reference: reference)
        } else if let entry = previous[id] {
            var note: MeetingReference?
            if let referenceID = entry.referenceID, entry.revision == references.revision {
                note = references.items.first { $0.id == referenceID && includes($0) }
            }
            result = Advice(local: entry.local, online: entry.online, reference: note)
        } else { return nil }
        return result.empty ? nil : result
    }

    private func beginAnswer(under turnID: String?) {
        cancel()
        if let anchor {
            previous[anchor] = Previous(local: local, online: online, referenceID: referenceID, revision: referenceRevision)
        }
        rejections = [:]
        anchor = turnID
        pin = nil
        local = nil
        online = nil
        referenceID = nil
    }

    var reference: MeetingReference? {
        guard referenceRevision == references.revision, let referenceID else { return nil }
        return references.items.first { $0.id == referenceID && includes($0) }
    }
    var prep: MeetingPrep = .both {
        didSet { if prep != oldValue && live == nil { discardMaterials(); clear() } }
    }
    var mode: MeetingMode = .local {
        didSet {
            guard mode != oldValue else { return }
            discardMaterials()
            clear()
            automatic = false
            pausedCloud = nil
            performance.metrics.event("Changed coaching mode", ["mode": mode.rawValue])
        }
    }
    private(set) var pausedCloud: String?
    private(set) var enabledAt = Double.infinity
    var automatic = false {
        didSet {
            guard automatic != oldValue else { return }
            enabledAt = automatic ? MeetingMetrics.now : .infinity
            latestReply = nil
            if automatic { pausedCloud = nil } else { pin = nil; discardMaterials(); cancel() }
            performance.metrics.event("Changed automatic coaching", ["enabled": automatic ? 1 : 0, "mode": mode.rawValue])
        }
    }
    var shared = Set<UUID>() {
        didSet { if shared != oldValue && live == nil { discardMaterials(); clear() } }
    }
    var input = ""
    private(set) var last = ""
    private(set) var local: MeetingSuggestion?
    private(set) var online: MeetingSuggestion?
    private var localTask: Task<Void, Never>?
    private var onlineTask: Task<Void, Never>?
    private var serial = 0
    private var sequence = 0
    private(set) var withheld = 0

    init(plan: MeetingOpenAI, performance: MeetingPerformance, files: MeetingFiles) {
        references = MeetingReferences(files: files, performance: performance)
        self.plan = plan
        self.performance = performance
        references.onChange = { [weak self] in self?.changedSources() }
    }

    func enableAtStart(_ clock: Double) {
        automatic = true
        enabledAt = clock
    }

    func pauseCloud(_ reason: String) {
        // Local answers can continue independently, including one still being generated.
        pausedCloud = reason
        if live != nil {
            automatic = false
            clear()
        }
        previousQuestion = nil
    }

    func allowAutomaticReplies() {
        if pausedCloud != nil {
            pausedCloud = nil
            online = nil
            enabledAt = MeetingMetrics.now
        }
        automatic = true
    }

    func clear() {
        cancel()
        previous.removeAll()
        latestReply = nil
        anchor = nil
        pin = nil
        referenceID = nil
        local = nil
        online = nil
    }

    func cancel() {
        previousQuestion = nil
        serial += 1
        if localTask != nil || onlineTask != nil { performance.cancelledReply() }
        localTask?.cancel()
        onlineTask?.cancel()
        localTask = nil
        onlineTask = nil
        if local?.pending == true { local = nil }
        if online?.pending == true { online = nil }
        if let pin, advice(for: pin.id) == nil { self.pin = nil }
    }

    func reset(keepingCount: Bool = false) {
        discardMaterials()
        pausedCloud = nil
        automatic = false
        clear()
        input = ""
        last = ""
        if !keepingCount { withheld = 0 }
    }

    func autoSuggest(_ turn: MeetingTurn, name: String, invite: MeetingInvite?, profile: [MeetingFact],
                     speechEnd: Double?, started: Double, group: Bool = false, microphoneOnly: Bool = false, speakerNames: [String: String] = [:]) {
        guard turn.final, turn.track == (microphoneOnly ? .microphone : .system), automatic else { return }
        guard started + turn.offset * 1_000 >= enabledAt else {
            withheld += 1
            performance.metrics.event("Skipped speech from before coaching consent", stage: .matching)
            return
        }
        if let pin, turn.offset < pin.offset || (turn.offset - pin.offset < 3 && MeetingTopic.normalized(turn.text) == MeetingTopic.normalized(pin.question)) {
            performance.metrics.event("Skipped delayed or repeated question", stage: .matching)
            return
        }
        let attendees = (invite?.guests ?? []) + speakerNames.compactMap { $0.key == "mic" ? nil : $0.value }
        let multi = group || (live == nil && attendees.count > 1)
        let recipient = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? speakerNames["mic"] ?? "" : name
        let route = MeetingQuestion.route(turn.text, name: recipient, others: attendees, group: multi, remote: true, overlap: turn.overlap == true)
        let questionEnd = speechEnd.map { ($0 - started) / 1_000 }
        if let live {
            let eligible = route != .skip || MeetingQuestion.recipientAllows(turn.text, name: recipient, others: attendees, requireName: group)
            guide(turn, route: route, session: live, name: recipient, speechEnd: speechEnd, questionEnd: questionEnd, eligible: eligible)
            return
        }
        // In an offline rehearsal a short “why” prompt is ambiguous without a unique practice card.
        let rehearsalOnly = route == .practiceOnly || MeetingTopic.normalized(turn.text).hasPrefix("why ")
        let prior = previousQuestion
        previousQuestion = nil
        if route != .skip {
            let linked = !multi && prior?.related(to: turn) == true ? prior : nil
            let prefaced = MeetingReferenceIndex.afterIntroduction(turn.text, name: name)
            let prompt = prefaced ?? turn.text
            let match = practiceMatch(prompt, name: name, linked: linked)
            let recap = materials?.hasRounds == true && MeetingQuestion.isRecap(prompt)
            if !rehearsalOnly || match != nil || recap || linked != nil {
                performance.metrics.event("Recognized an Assistant question", [
                    "sequence": turn.sequence, "preface": prefaced == nil ? 0 : 1,
                    "compound": MeetingReferenceIndex.introduction(in: MeetingReferenceIndex.key(prompt, name: name)) == nil ? 0 : 1,
                    "saved": match == nil ? 0 : 1, "mode": mode.rawValue
                ], stage: .matching)
                if rehearsalOnly, materials?.share != true, let match {
                    beginAnswer(under: turn.id)
                    last = ""
                    sequence += 1
                    showReference(match, speechEnd: speechEnd)
                } else {
                    answer(prompt, profile: profile, speechEnd: speechEnd, turnID: turn.id, match: match, previous: linked?.question)
                }
                if anchor == turn.id {
                    pinAnswer(for: turn, questionEnd: questionEnd)
                    performance.metrics.event("Pinned an Assistant answer", ["sequence": turn.sequence, "mode": mode.rawValue], stage: .matching)
                }
                if linked == nil, !multi, turn.text.count <= 512 {
                    previousQuestion = MeetingFollowUp(turn: turn, question: prompt, reference: reference)
                }
                return
            }
        }
        withheld += 1
        if route == .practiceOnly {
            performance.metrics.event("No saved answer for a possible question", ["sequence": turn.sequence, "total": withheld], stage: .matching)
        } else {
            performance.metrics.event("Skipped ambiguous or undirected speech", [
                "sequence": turn.sequence, "overlap": turn.overlap == true ? 1 : 0, "group": multi ? 1 : 0, "total": withheld
            ], stage: .matching)
        }
    }

    private func pinAnswer(for turn: MeetingTurn, questionEnd: Double?) {
        var next = MeetingAnswerPin(turn, questionEnd: questionEnd)
        if let reply = latestReply { _ = next.observe(reply.turn, end: reply.end, speaking: false) }
        pin = next
    }

    private func guide(_ turn: MeetingTurn, route: MeetingQuestion.Route, session: MeetingLiveAssistant, name: String,
                       speechEnd: Double?, questionEnd: Double?, eligible: Bool) {
        guard pausedCloud == nil, session.status == .preparing || session.status == .ready else { return }
        guard session.connected else {
            pauseCloud("ChatGPT disconnected. Reconnect in Settings.")
            return
        }
        let text = MeetingQuestion.substantivePart(turn.text, name: name)
        guard !text.isEmpty, eligible else {
            withheld += 1
            performance.metrics.event("Skipped greeting or question for someone else", ["sequence": turn.sequence, "total": withheld], stage: .matching)
            return
        }
        let wording = MeetingTopic.normalized(text)
        let invited = route != .skip && ["any questions for me", "any questions for us", "what questions do you have"].contains(where: wording.contains)
        let clarify = route == .skip || invited
        let prompt = MeetingReferenceIndex.afterIntroduction(text, name: name) ?? text
        var spoken = turn
        spoken.text = prompt
        defer { session.remember(spoken) }
        if clarify && !invited {
            guard turn.track == .system, turn.overlap != true, pin?.visible != true, onlineTask == nil,
                  MeetingQuestion.hasOpenIssue(text), session.mayClarify(at: turn.offset) else {
                withheld += 1
                performance.metrics.event("Listening without guidance", ["sequence": turn.sequence, "total": withheld], stage: .matching)
                return
            }
        }
        beginAnswer(under: turn.id)
        sequence += 1
        let ticket = Ticket(id: serial, number: sequence, start: MeetingMetrics.now, speechEnd: speechEnd, previous: nil, automatic: true,
                            conversation: session.context(before: turn), clarify: clarify)
        let question = MeetingQuestion(prompt, prep: .none, profile: [])
        performance.metrics.event("Recognized a live guidance opportunity", ["request": sequence, "sequence": turn.sequence,
            "clarify": clarify ? 1 : 0, "sources": session.brief.items.count], stage: .matching)
        pinAnswer(for: turn, questionEnd: questionEnd)
        online = .init(text: "", origin: "ChatGPT", pending: true)
        onlineTask = Task { await self.generate(question, ticket: ticket, cloud: true) }
    }

    private func practiceMatch(_ text: String, name: String, linked: MeetingFollowUp? = nil) -> UUID? {
        guard context.kind == .interview else { return nil }
        let exact = references.match(text, prep: prep, name: name, context: context, previous: linked?.reference?.question)
        if let exact { return exact }
        if let saved = linked?.reference, reference == saved { return saved.id }
        return nil
    }

    private func showReference(_ id: UUID, speechEnd: Double?) {
        referenceRevision = references.revision
        referenceID = id
        if let speechEnd {
            let total = MeetingMetrics.elapsed(speechEnd)
            performance.record(.referenceEndToEnd, total, warnAbove: 1_000)
            performance.metrics.event("Local practice reference ready", ["request": sequence, "from_speech_ms": total], stage: .referenceEndToEnd)
        }
    }

    func ask(_ text: String, profile: [MeetingFact], speechEnd: Double? = nil, automatic: Bool = false, address: String = "", turnID: String? = nil) {
        let prompt = address.isEmpty ? text : MeetingReferenceIndex.afterIntroduction(text, name: address) ?? text
        answer(prompt, profile: profile, speechEnd: speechEnd, turnID: turnID, match: practiceMatch(prompt, name: address),
               previous: nil, automatic: automatic)
    }

    private func answer(_ text: String, profile: [MeetingFact], speechEnd: Double?, turnID: String?,
                        match: UUID?, previous: String?, automatic: Bool = true) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        beginAnswer(under: turnID)
        sequence += 1
        let start = MeetingMetrics.now
        let ticket = Ticket(id: serial, number: sequence, start: start, speechEnd: speechEnd, previous: previous, automatic: automatic)
        let filtered = profile.filter { context.includes(company: $0.company) }
        let question = MeetingQuestion(text, prep: context.kind == .interview ? prep : .none, profile: filtered)
        last = question.text
        let matchTime = MeetingMetrics.elapsed(start)
        performance.record(.matching, matchTime, warnAbove: 50)
        performance.metrics.event("Matched a question", [
            "request": sequence, "mode": mode.rawValue, "elapsed_ms": matchTime, "matches": question.facts.count,
            "prepared": question.instant == nil ? 0 : 1, "automatic": automatic ? 1 : 0,
            "practice": match == nil ? 0 : 1, "linked": previous == nil ? 0 : 1
        ], stage: .matching)
        if let match { showReference(match, speechEnd: speechEnd) }
        if match == nil {
            if var result = question.instant, mode.localEnabled || result.evidence != nil {
                result.elapsedMS = MeetingMetrics.elapsed(start)
                result.firstMS = result.elapsedMS
                local = result
                firstAnswer(ticket, cloud: false)
                finish(ticket, cloud: false, deltas: 0)
            } else if mode.localEnabled || materials?.hasRounds == true {
                if mode.localEnabled { local = .init(text: "", origin: "Apple Intelligence", pending: true) }
                localTask = Task { await self.generate(question, ticket: ticket, cloud: false) }
            }
        }
        if automatic, match != nil, materials?.share != true { return }
        if mode.onlineEnabled && pausedCloud == nil {
            guard plan.ready, !plan.welcome else {
                online = .init(text: "Connect your plan and review usage in Settings to try ChatGPT.", origin: "ChatGPT", failed: true)
                performance.metrics.event("Skipped a request without an active plan", ["request": sequence], stage: .auth)
                return
            }
            online = .init(text: "", origin: "ChatGPT", pending: true)
            onlineTask = Task { await self.generate(question, ticket: ticket, cloud: true) }
        }
    }

    private struct Ticket: Sendable {
        let id: Int
        let number: Int
        let start: Double
        let speechEnd: Double?
        let previous: String?
        let automatic: Bool
        var conversation: [MeetingExcerpt] = []
        var clarify = false
    }

    func cloudInput(_ question: MeetingQuestion, previous: String? = nil, automatic: Bool = false) async -> MeetingCloudInput {
        guard let sources = materials, sources.share, sources.context == context,
              sources.referenceRevision == references.revision else { return MeetingCloudInput(question, sharing: automatic ? [] : shared) }
        let start = MeetingMetrics.now
        let topic = [previous, question.text].compactMap { $0 }.joined(separator: " ")
        let practice = references.examples(for: topic, first: reference, prep: prep, context: context)
        let excerpts = await sources.excerpts(question: question.text, practice: practice, previous: previous)
        let allowed = question.facts.filter { sources.facts.contains($0) }.map(\.id)
        let ms = MeetingMetrics.elapsed(start)
        performance.record(.matching, ms, warnAbove: 50)
        performance.metrics.event("Selected matching sources", ["elapsed_ms": ms, "facts": allowed.count, "excerpts": excerpts.count,
            "practice": practice.count, "follow_up": previous == nil ? 0 : 1], stage: .matching)
        return MeetingCloudInput(question, sharing: Set(allowed), excerpts: excerpts, previous: previous, adapt: true)
    }

    private func generate(_ question: MeetingQuestion, ticket: Ticket, cloud: Bool) async {
        guard serial == ticket.id, !Task.isCancelled else { return }
        defer {
            if ticket.id == serial {
                if cloud { onlineTask = nil } else { localTask = nil }
            }
        }
        let engine = cloud ? "ChatGPT" : "Apple Intelligence"
        if !cloud, let materials, let answer = await materials.historyAnswer(question: question.text, previous: ticket.previous) {
            guard serial == ticket.id, !Task.isCancelled else { return }
            local = answer
            firstAnswer(ticket, cloud: false)
            finish(ticket, cloud: false, deltas: 0)
            return
        }
        guard cloud || mode.localEnabled else { return }
        let session = ticket.automatic && cloud ? live : nil
        let input = cloud && session == nil ? await cloudInput(question, previous: ticket.previous, automatic: ticket.automatic) : MeetingCloudInput(question, sharing: [])
        let drafts = session.map { $0.brief.items + ticket.conversation } ?? input.drafts
        guard serial == ticket.id, !Task.isCancelled else { return }
        let facts = cloud ? input.facts : question.facts
        let update: @Sendable (String) async -> Void = { [weak self] text in
            await self?.receive(text, ticket: ticket, cloud: cloud, engine: engine, facts: facts, drafts: drafts)
        }
        do {
            let deltas: Int
            if let session {
                deltas = try await session.respond(question: question.text, conversation: ticket.conversation, clarify: ticket.clarify, headers: { [weak self] ms in
                    await self?.headers(ms, ticket: ticket)
                }, update: update)
            } else if cloud {
                let auth = MeetingMetrics.now
                let token = try await plan.token()
                try Task.checkCancellation()
                guard serial == ticket.id, mode.onlineEnabled else { return }
                performance.record(.auth, MeetingMetrics.elapsed(auth))
                let request = try input.request(model: plan.selected, token: token)
                performance.metrics.event("Requested a streaming answer", ["request": ticket.number, "shared_facts": facts.count, "excerpts": input.drafts.count])
                deltas = try await plan.stream(request, headers: { [weak self] ms in
                    await self?.headers(ms, ticket: ticket)
                }, update: update)
            } else {
                try await MeetingResponses.local(question, update: update)
                deltas = 0
            }
            try Task.checkCancellation()
            guard serial == ticket.id else { return }
            complete(ticket, cloud: cloud, engine: engine, deltas: deltas)
        } catch {
            guard serial == ticket.id, !Task.isCancelled else { return }
            let message = (error as? MeetingFailure)?.message ?? "Couldn’t finish the suggestion. Check the engine in Settings."
            if cloud && automatic { pauseCloud(message) }
            let failure = MeetingSuggestion(text: message, origin: engine, failed: true)
            if cloud { online = failure } else { local = failure }
            performance.metrics.event("Couldn’t finish a coaching answer", [
                "request": ticket.number, "cloud": cloud ? 1 : 0, "elapsed_ms": MeetingMetrics.elapsed(ticket.start)
            ], stage: cloud ? .completion : .local, level: .error, error: error)
        }
    }

    private func complete(_ ticket: Ticket, cloud: Bool, engine: String, deltas: Int) {
        guard var answer = cloud ? online : local else { return }
        if ticket.clarify && answer.text.isEmpty {
            online = nil
            pin = nil
            performance.metrics.event("No clarification needed", ["request": ticket.number], stage: .matching)
            return
        }
        if answer.text.isEmpty {
            // Generation completed but there is no safe answer to display. Keep this
            // separate from transport failures, which pause automatic cloud requests.
            var counts = ["request": ticket.number, "cloud": cloud ? 1 : 0, "elapsed_ms": MeetingMetrics.elapsed(ticket.start)]
            if let reason = rejections[engine] { counts["reason_" + reason.rawValue] = 1 }
            performance.metrics.event("Withheld an unverified response format", counts, stage: .matching, level: .warning)
            answer = .unverified(engine)
        }
        answer.pending = false
        answer.elapsedMS = MeetingMetrics.elapsed(ticket.start)
        if cloud { online = answer } else { local = answer }
        if answer.abstained {
            performance.metrics.event("Withheld an unsupported answer", ["request": ticket.number, "cloud": cloud ? 1 : 0], stage: .matching)
        } else if let opening = answer.openingMS {
            firstAnswer(ticket, cloud: cloud, delay: opening)
        }
        finish(ticket, cloud: cloud, deltas: deltas)
    }

    private func headers(_ delay: Int, ticket: Ticket) {
        guard serial == ticket.id else { return }
        performance.record(.headers, delay, warnAbove: 1_500)
        performance.metrics.event("Received response headers", ["request": ticket.number, "elapsed_ms": delay], stage: .headers)
    }

    private func receive(_ text: String, ticket: Ticket, cloud: Bool, engine: String, facts: [MeetingFact], drafts: [MeetingExcerpt]) {
        guard serial == ticket.id, !Task.isCancelled else { return }
        let old = cloud ? online : local
        let suggestion: MeetingSuggestion?
        if ticket.clarify {
            suggestion = MeetingResponses.clarification(text)
        } else {
            let review = Result { try MeetingResponses.review(text, facts: facts, engine: engine, drafts: drafts) }
            suggestion = try? review.get()
            if case .failure(let error) = review { rejections[engine] = error as? MeetingResponses.Rejection }
        }
        guard var answer = suggestion else {
            if old?.text.isEmpty == false {
                let pending = MeetingSuggestion(text: "", origin: engine, pending: true)
                if cloud { online = pending } else { local = pending }
            }
            return
        }
        let now = MeetingMetrics.elapsed(ticket.start)
        answer.pending = true
        answer.firstMS = old?.firstMS ?? now
        if old?.firstMS == nil {
            performance.record(cloud ? .firstText : .local, now, warnAbove: 1_000)
            performance.metrics.event("First readable text", ["request": ticket.number, "cloud": cloud ? 1 : 0, "elapsed_ms": now], stage: .firstText)
        }
        if !answer.abstained && (answer.evidence != nil || answer.text.split(whereSeparator: \.isWhitespace).count >= 6) {
            answer.openingMS = old?.openingMS ?? now
        }
        if cloud { online = answer } else { local = answer }
    }

    private func firstAnswer(_ ticket: Ticket, cloud: Bool, delay: Int? = nil) {
        let ms = delay ?? MeetingMetrics.elapsed(ticket.start)
        let total = ticket.speechEnd.map { max(0, Int((ticket.start - $0).rounded())) + ms }
        let stage: MeetingMetrics.Stage = cloud ? .opening : .localOpening
        performance.record(stage, ms, warnAbove: 1_000)
        if let total { performance.record(cloud ? .cloudEndToEnd : .localEndToEnd, total, warnAbove: 1_000) }
        performance.metrics.event("Usable coaching opening", ["request": ticket.number, "elapsed_ms": ms,
            "from_speech_ms": total ?? -1, "cloud": cloud ? 1 : 0], stage: stage)
    }

    private func finish(_ ticket: Ticket, cloud: Bool, deltas: Int) {
        let ms = MeetingMetrics.elapsed(ticket.start)
        let stage: MeetingMetrics.Stage = cloud ? .completion : .localCompletion
        performance.record(stage, ms)
        performance.metrics.event("Completed a coaching answer", ["request": ticket.number, "elapsed_ms": ms, "deltas": deltas, "cloud": cloud ? 1 : 0], stage: stage)
    }
}
