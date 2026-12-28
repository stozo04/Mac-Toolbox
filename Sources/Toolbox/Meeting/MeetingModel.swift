import AppKit
import Foundation

@MainActor @Observable
final class MeetingModel {
    enum Phase { case idle, starting, checking, live, pausing, paused, stopping }
    let performance: MeetingPerformance
    let library: MeetingLibrary
    let sources: MeetingSources
    let noteMaker: MeetingNoteMaker
    let coach: MeetingCoach
    let review: MeetingSourceReview
    var references: MeetingReferences { coach.references }
    let calendar: MeetingCalendar
    let assets: MeetingSpeechAssets
    let plan: MeetingOpenAI
    let warmup = MeetingWarmup()
    var tab = MeetingTab.current
    var notice: MeetingIssue?
    private var practiceMode: MeetingMode = .local
    var sheet: MeetingSheet? {
        didSet {
            if oldValue == .generateNotes && sheet != .generateNotes { noteMaker.dismiss() }
            if oldValue != sheet {
                if oldValue == .rehearsal { practiceMode = coach.mode }
                if sheet == .rehearsal { coach.mode = practiceMode }
                if sheet == .startAssistant || sheet == .consent {
                    coach.mode = .chatGPT
                    offerSources(coach.context)
                } else {
                    review.clear()
                    assistantOffer = nil
                }
            }
        }
    }
    var invite: MeetingInvite?
    private(set) var checkTrack: MeetingTrack?
    private(set) var checkResults: [MeetingTrack: MeetingAudioLevels] = [:]
    private var checkLevels = MeetingAudioLevels()
    private var checkedMicrophoneID: String?
    private let checkPerformance = MeetingPerformance()
    private var pipelinePerformance: MeetingPerformance { checking ? checkPerformance : performance }
    var assistantForNext = true
    var shareSources = true
    var sharePractice = true
    private struct AssistantApproval: Equatable {
        let mode: MeetingMode
        let account: String?
        let model: String
        let effort: MeetingEffort?
        let shared: Set<UUID>
        let context: MeetingContext
        let prep: MeetingPrep
        let references: Int
        let facts: Int
        let groups: Int
    }

    private var approval: AssistantApproval {
        // Saving a new turn updates this meeting’s group version. It does not change
        // the older meetings offered for review.
        let online = coach.mode.onlineEnabled
        return .init(mode: coach.mode, account: online ? plan.account?.id : nil, model: online ? plan.selected : "",
                     effort: online ? plan.liveEffort : nil, shared: coach.shared,
                     context: coach.context, prep: coach.prep, references: references.revision, facts: sources.revision, groups: library.historyRevision)
    }
    private var startApproval: AssistantApproval?
    private var startSharing = false
    private var assistantOffer: AssistantApproval?
    private var pendingBrief: MeetingBrief?
    var canConfirmAssistant: Bool {
        guard let assistantOffer, (sheet == .startAssistant && ready) || (sheet == .consent && (phase == .live || phase == .paused)),
              assistantOffer == approval, canUsePlan, login == nil, coach.mode == .chatGPT,
              !review.reading, !shareSources || !review.tooLarge else { return false }
        return true
    }

    var groupLocked: Bool { running && !library.currentContext.name.isEmpty }

    func offerSources(_ group: MeetingContext) {
        guard sheet == .startAssistant || sheet == .consent, !groupLocked || library.currentContext == group else { return }
        review.open(group, facts: sources.facts, practice: references.items, checking: library.checkedRounds(in: group))
        assistantOffer = approval
    }

    func confirmAssistant() {
        guard canConfirmAssistant else { return }
        let startNow = sheet == .startAssistant
        let brief = shareSources ? review.chosen : MeetingBrief(group: review.group, items: [])
        coach.context = brief.group
        assistantForNext = true
        sheet = nil
        if startNow {
            start(assistant: true, approvingSources: shareSources, brief: brief)
        } else {
            coach.activate(brief, at: MeetingMetrics.now, paused: phase == .paused)
        }
    }
    var assistantOn: Bool {
        if phase == .idle { return !finished && assistantForNext && serviceAvailable }
        if phase == .starting && session.parts == 0 { return startApproval == approval }
        if case .failed = coach.live?.status { return false }
        return coach.automatic && coach.pausedCloud == nil && (coach.live?.connected ?? !coach.mode.onlineEnabled)
    }
    var usingCall: Bool { practice || library.settings.system }
    private(set) var login: Task<Void, Never>?
    private(set) var disconnecting = false
    private(set) var connectionIssue: String?
    var connectingCalendar: Task<Void, Never>?
    var compact: MeetingCompact?
    private(set) var phase = Phase.idle { didSet { if notice == .waitingForAudio { notice = nil } } }
    private var session = MeetingSessionClock()
    var elapsed: Double { session.elapsed }
    var focused: Bool { !checking && (running || finished) }
    private(set) var micLevel: Float = 0
    private(set) var callLevel: Float = 0
    var checking: Bool { checkTrack != nil }
    private(set) var practice = false
    private(set) var warming = false
    private(set) var warm = false
    private(set) var frames = 0
    private(set) var totalDrops = 0
    private var manualInvite = false
    private var opened = false
    typealias RunFactory = (MeetingSettings, MeetingReplay?, MeetingWarmup, URL, Bool, @escaping MeetingRun.Output) -> any MeetingRunning
    private let makeRun: RunFactory
    private let logStore: LogStore?
    private var current: (any MeetingRunning)?
    private var work: Task<Void, Never>?
    private var warmTask: Task<Void, Never>?
    private var generation = UUID()
    private var lastDraft = [MeetingTrack: Double]()
    private var speechWindow = MeetingSpeechWindow()
    private var tentative = [MeetingTrack: String]()
    private var turns = 0
    private var assistantOffTurns = 0
    private var uncertain = 0
    private var partStart = 0.0
    private var pauseStart = 0.0
    private var actionStart = 0.0
    private var lastRefresh = 0.0

    var running: Bool { phase != .idle }
    var finished: Bool { !running && library.record != nil }
    var ready: Bool { !running && !warming && !library.blocked && assets.step == nil && !finished && connectingCalendar == nil }
    var cards: [MeetingCard] { coach.context.kind == .interview ? MeetingCard.prepared(for: coach.prep, facts: activeFacts) : [] }
    var input: String { practice ? "Practice audio" : library.settings.input }
    var status: String {
        switch phase {
        case .starting: session.parts > 0 ? "Resuming…" : "Preparing audio…"
        case .pausing: "Pausing…"
        case .paused: "Paused"
        case .checking: checkTrack == .microphone ? "Checking microphone…" : "Checking system audio…"
        case .stopping: checking ? "Stopping check…" : "Finishing transcript…"
        case .live: practice ? "Practice in progress" : "Transcribing"
        case .idle: finished ? "Meeting ended" : "Ready"
        }
    }

    init(files: MeetingFiles = .launch, logStore: LogStore? = nil, planServices: MeetingOpenAI.Services = .live,
         makeRun: @escaping RunFactory = MeetingRun.init) {
        self.logStore = logStore
        self.makeRun = makeRun
        let metrics = MeetingPerformance()
        let plan = MeetingOpenAI(files: files, services: planServices)
        let coach = MeetingCoach(plan: plan, performance: metrics, files: files)
        self.plan = plan
        review = MeetingSourceReview(files, performance: metrics)
        self.coach = coach
        performance = metrics
        library = MeetingLibrary(files, performance: metrics)
        noteMaker = MeetingNoteMaker(plan: plan, library: library)
        sources = MeetingSources(files: files, coach: coach)
        calendar = MeetingCalendar(performance: metrics)
        assets = MeetingSpeechAssets(directory: files.speech, performance: metrics)
    }

    func open(registerQuit: Bool = true) async {
        if !opened {
            opened = true
            library.onFailure = { [weak self] in self?.stop() }
            library.onHistoryChange = { [weak self] in self?.coach.changedSources() }
            if registerQuit {
                QuitPreparation.shared.add(patience: .seconds(15), mayQuitUnfinished: { false }) { [weak self] in
                    guard let self else { return nil }
                    return Task { await self.shutdown() }
                }
            }
            await library.open(logStore: logStore)
            review.projects.load()
            sources.load()
            references.load()
            assets.check()
            loadAccounts()
            performance.metrics.event("Opened Meeting", ["approved": sources.facts.count, "audio_assets": assets.ready ? 1 : 0])
        }
        if !running, plan.account == nil, case .saved(let account) = plan.registrations {
            connect(account, automatic: true)
        }
        await refreshIfNeeded()
    }

    func shutdown() async -> Bool {
        compact?.close()
        assets.cancel()
        noteMaker.cancel()
        login?.cancel()
        connectingCalendar?.cancel()
        let hadWarmup = warming || warm
        let release = clearWarmup()
        if checking { coach.cancel() }
        stop()
        await work?.value
        await release.value
        await login?.value
        await plan.finishRenewal()
        if hadWarmup { performance.metrics.event("Finished speech cleanup before quitting", stage: .modelLoad) }
        await library.flush()
        if library.critical {
            let alert = NSAlert()
            alert.messageText = "Meeting still has unsaved text"
            alert.informativeText = "Keep Toolbox open to copy your notes and transcript or retry the failed save."
            alert.addButton(withTitle: "Keep Open")
            alert.addButton(withTitle: "Quit Without Saving")
            return alert.runModal() == .alertSecondButtonReturn
        }
        return true
    }

    func closing(_ window: NSWindow) {
        guard opened, window.isToolboxWorkspace else { return }
        let other = NSApp.windows.contains { $0 !== window && $0.isToolboxWorkspace && ($0.isVisible || $0.isMiniaturized) }
        guard !other else { return }
        compact?.close()
        if checking { coach.cancel() }
        stop()
        Task { await library.flush() }
    }

    func select(_ item: MeetingInvite?, manually: Bool = true) {
        guard !running, !finished else { return }
        if manually { manualInvite = true }
        let old = invite
        invite = item
        if !library.draft.edited && (item != nil || old != nil) {
            library.draft.title = item?.title ?? ""
        }
        if old?.id != item?.id || old?.title != item?.title {
            let title = item?.title ?? ""
            let proposed = MeetingContext.suggestion(title, groups: groups)
            selectContext(proposed)
            let pack = MeetingPrep.suggestion(title)
            coach.prep = proposed.kind == .interview && pack == .none ? .both : pack
        }
    }

    func refreshIfNeeded(force: Bool = false) async {
        guard let id = library.settings.calendarID, !calendar.busy, library.prepared else { return }
        if force || lastRefresh == 0 || MeetingMetrics.now - lastRefresh > 60_000 {
            lastRefresh = MeetingMetrics.now
            await calendar.refresh(id)
        }
        guard !running, !finished, sheet == nil, library.settings.calendarID == id else { return }
        if calendar.error != nil {
            if !manualInvite { select(nil, manually: false) }
            return
        }
        if manualInvite {
            if let invite { select(calendar.events.first { $0.id == invite.id }, manually: false) }
        } else if library.settings.autofill {
            select(MeetingCalendar.imminent(calendar.events, at: Date()), manually: false)
        } else {
            select(nil, manually: false)
        }
    }

    func chooseCalendar(_ id: String?) async {
        guard !calendar.busy, !running else { return }
        let old = library.settings.calendarID
        if let old, old != id { await calendar.disconnect(old) }
        library.settings.calendarID = id
        manualInvite = false
        select(nil, manually: false)
        await refreshIfNeeded(force: true)
    }

    func connectCalendar(_ url: URL) {
        guard !running, library.prepared, connectingCalendar == nil, !calendar.busy, library.settings.calendarID == nil else { return }
        connectingCalendar = Task {
            defer { connectingCalendar = nil }
            guard await calendar.connect(url) else { return }
            if !Task.isCancelled { await chooseCalendar(MeetingCalendar.direct) }
            if library.settings.calendarID != MeetingCalendar.direct { await calendar.disconnect(MeetingCalendar.direct) }
        }
    }

    func reviewUsage() {
        do {
            try plan.acknowledgeUsage()
            connectionIssue = nil
        } catch {
            connectionIssue = "Couldn’t save the usage review. Unlock your keychain and try again."
            performance.metrics.event("Couldn’t save ChatGPT usage review", stage: .auth, level: .error, error: error)
        }
        sheet = nil
    }

    func loadAccounts() {
        guard login == nil, plan.account == nil else { return }
        connectionIssue = nil
        do {
            try plan.loadAccounts()
            if case .multiple(let accounts) = plan.registrations {
                performance.metrics.event("Multiple saved ChatGPT sign-ins need review", ["count": accounts.count], stage: .auth, level: .warning)
            }
        } catch {
            performance.metrics.event("Couldn’t load saved ChatGPT accounts", stage: .auth, level: .error, error: error)
        }
    }

    func connect(_ account: MeetingAccount?, disconnect: Bool = false, automatic: Bool = false) {
        guard login == nil, !plan.busy else { return }
        if !disconnect {
            guard plan.account == nil, plan.registrations.permits(account), !automatic || account != nil else { return }
        }
        if !automatic {
            startApproval = nil
            noteMaker.cancel()
            coach.reset(keepingCount: running)
            coach.shared = []
        }
        connectionIssue = nil
        disconnecting = disconnect
        login = Task {
            defer { login = nil; disconnecting = false }
            let before = MeetingMetrics.now
            defer { performance.record(.auth, MeetingMetrics.elapsed(before)) }
            do {
                if disconnect, let account {
                    try await plan.disconnect(account) { library.settings.forgetChatPreferences() }
                    performance.metrics.event("Disconnected ChatGPT", stage: .auth)
                } else {
                    try await plan.connect(account, interactive: !automatic)
                    plan.restorePreferences(from: library.settings)
                    performance.metrics.event("Connected ChatGPT", ["models": plan.models.count, "automatic": automatic ? 1 : 0,
                                                                     "elapsed_ms": MeetingMetrics.elapsed(before)], stage: .auth)
                    if plan.welcome && !automatic && sheet == nil { sheet = .welcome }
                }
            } catch {
                guard !Task.isCancelled else { return }
                connectionIssue = (error as? MeetingFailure)?.message ?? (disconnect
                    ? "Couldn’t disconnect ChatGPT. Try again."
                    : "Couldn’t connect to ChatGPT. Check your connection and try again.")
                performance.metrics.event("ChatGPT account operation failed", ["disconnect": disconnect ? 1 : 0, "automatic": automatic ? 1 : 0],
                                          stage: .auth, level: automatic ? .warning : .error, error: error)
            }
        }
    }

    func prepareSpeech() {
        guard library.settings.nvidia, !running, !warming, !warm, assets.step == nil else { return }
        warming = true
        let before = MeetingMetrics.now
        let detect = library.settings.labelSpeakers
        warmTask = Task {
            defer { warming = false; warmTask = nil }
            do {
                try await warmup.load(folder: library.files.speech, speakers: detect)
                try Task.checkCancellation()
                warm = true
                let duration = MeetingMetrics.elapsed(before)
                library.settings.lastWarmup = MeetingWarmupRecord(date: .now, milliseconds: duration)
                performance.metrics.event(MeetingWarmupRecord.message, ["elapsed_ms": duration], stage: .modelLoad)
            } catch {
                guard !Task.isCancelled else { return }
                notice = MeetingIssue((error as? MeetingFailure)?.message ?? "Couldn’t prepare the local speech engine.")
                performance.metrics.event("Speech preparation failed", stage: .modelLoad, level: .error, error: error)
            }
        }
    }

    @discardableResult
    func clearWarmup() -> Task<Void, Never> {
        warmTask?.cancel()
        warm = false
        // Cancellation cannot interrupt native model creation. Quit must wait for it and the Metal resources it owns.
        return Task { [warmTask, warmup] in
            await warmTask?.value
            await warmup.release()
        }
    }

    func newMeeting() {
        guard !running, !library.editingSaved, !library.critical, !library.recovering, library.record == nil || library.saved else { return }
        noteMaker.reset()
        library.newDraft()
        coach.reset()
        coach.context = .interview
        coach.prep = .both
        shareSources = true
        coach.shared = []
        invite = nil
        manualInvite = false
        session = MeetingSessionClock()
        tab = .current
        notice = nil
        practice = false
        Task { await refreshIfNeeded() }
    }

    func setAssistant(_ enabled: Bool) {
        if phase == .starting && !enabled {
            startApproval = nil
        } else if phase == .idle {
            assistantForNext = enabled
            if !enabled { coach.clear() }
        } else if phase == .live || phase == .paused {
            if !enabled {
                coach.automatic = false
                coach.clear()
            } else if canUsePlan, login == nil, !practice {
                shareSources = true
                sheet = .consent
            }
        }
    }

    func resetMicrophoneCheck() {
        if notice?.missingMicrophone == true { notice = nil }
        checkResults[.microphone] = nil
        checkedMicrophoneID = nil
    }

    func validateMicrophone(_ currentID: String?) {
        if currentID != nil && notice?.missingMicrophone == true { notice = nil }
        if checkResults[.microphone] != nil && checkedMicrophoneID != currentID { resetMicrophoneCheck() }
    }
}

extension MeetingModel {
    func start(file: URL? = nil, test: MeetingTrack? = nil, assistant: Bool = false, approvingSources: Bool = false, brief: MeetingBrief? = nil) {
        guard ready else { return }
        var settings = library.settings
        if let test {
            settings.microphone = test == .microphone
            settings.system = test == .system
            checkResults[test] = nil
            if test == .microphone { checkedMicrophoneID = nil }
            checkLevels = MeetingAudioLevels()
        } else if file == nil && !settings.microphone && !settings.system {
            notice = MeetingIssue("Choose a microphone or system audio in Settings.", recovery: .inputs)
            return
        }
        if file != nil { settings.microphone = false; settings.system = true }
        checkTrack = test
        practice = file != nil
        if !checking {
            guard !assistant || !needsPlan else { return }
            pendingBrief = assistant && file == nil ? brief : nil
            startSharing = approvingSources && file == nil
            startApproval = assistant && (file == nil || coach.mode == .local) ? approval : nil
            coach.reset()
            tab = .current
        }
        let performance = pipelinePerformance
        performance.begin()
        actionStart = MeetingMetrics.now
        micLevel = 0
        callLevel = 0
        frames = 0
        totalDrops = 0
        turns = 0
        assistantOffTurns = 0
        uncertain = 0
        session = MeetingSessionClock(file: file)
        launch(settings)
    }

    func pause() {
        guard phase == .live, let current else { return }
        session.freeze()
        phase = .pausing
        if coach.automatic, coach.pausedCloud == nil { coach.live?.close(pausing: true) }
        pauseStart = MeetingMetrics.now
        coach.cancel()
        performance.metrics.event("Requested meeting pause", ["part": session.parts], stage: .capture)
        Task { await current.stop() }
    }

    func resume() {
        guard phase == .paused, !library.blocked, library.saved else { return }
        var settings = library.settings
        if practice { settings.microphone = false; settings.system = true }
        launch(settings)
    }

    private func launch(_ settings: MeetingSettings) {
        let performance = pipelinePerformance
        let file = session.file
        let resuming = session.parts > 0
        partStart = MeetingMetrics.now
        lastDraft = [:]
        speechWindow = MeetingSpeechWindow()
        tentative = [:]
        notice = nil
        phase = .starting
        generation = UUID()
        let generation = self.generation
        let runner = makeRun(settings, file, warmup, library.files.speech, checking) { [weak self] signal in
            await self?.receive(signal, generation: generation)
        }
        current = runner
        performance.metrics.event(resuming ? "Resuming audio pipeline" : "Starting audio pipeline", ["mic": settings.microphone ? 1 : 0, "call": settings.system ? 1 : 0,
            "file": practice ? 1 : 0, "nvidia": settings.nvidia ? 1 : 0, "warmed": warm ? 1 : 0, "check": checking ? 1 : 0,
            "audio_tap": !practice && settings.system && MeetingCapture.usesAudioTap ? 1 : 0], stage: .startup)
        work = Task {
            var failed = false
            var verifyingFolder = !checking
            do {
                if verifyingFolder {
                    try await library.preflight()
                    verifyingFolder = false
                }
                try Task.checkCancellation()
                try await runner.run(from: practice ? frames + totalDrops : 0)
            } catch {
                if !Task.isCancelled {
                    failed = true
                    let issue = MeetingIssue.failure(error, storage: verifyingFolder, practice: practice)
                    if verifyingFolder && library.historyUnavailable { library.showUnavailableFolder() }
                    else { notice = issue }
                    let message: StaticString = verifyingFolder ? "Meeting storage check failed" : "Meeting audio pipeline failed"
                    performance.metrics.event(message, ["started": phase == .starting ? 0 : 1, "resuming": resuming ? 1 : 0,
                        "elapsed_ms": MeetingMetrics.elapsed(partStart), "warmed": warm ? 1 : 0,
                        "reason": issue.reason], stage: verifyingFolder ? .saving : .capture, level: .error, error: error)
                }
            }
            await end(failed: failed)
        }
    }

    func stop() {
        pendingBrief = nil
        startApproval = nil
        if sheet == .consent { sheet = nil }
        if !checking {
            coach.automatic = false
            coach.cancel()
        }
        guard running, phase != .stopping else { return }
        let preparing = phase == .starting
        let paused = phase == .paused
        if phase == .live { session.freeze() }
        phase = .stopping
        if paused { work = Task { await end(failed: false) } }
        else if preparing { work?.cancel() }
        else if let current { Task { await current.stop() } }
        pipelinePerformance.metrics.event("Requested stop", ["during_startup": preparing ? 1 : 0], stage: .capture)
    }

    private func end(failed: Bool) async {
        let resumeFailed = phase == .starting && session.parts > 0 && failed
        if (phase == .pausing && !failed) || resumeFailed {
            generation = UUID()
            current = nil
            micLevel = 0
            callLevel = 0
            if !resumeFailed {
                library.setPaused(true)
                await library.flush()
            }
            // A quit or End Meeting may arrive while the final frames are saving.
            if phase != .stopping && !library.critical {
                if !resumeFailed {
                    performance.metrics.event("Paused meeting", ["elapsed_ms": MeetingMetrics.elapsed(pauseStart), "part": session.parts], stage: .capture)
                }
                phase = .paused
                work = nil
                return
            }
        }
        if phase == .live { session.freeze() }
        let stopped = phase == .stopping
        let performance = pipelinePerformance
        pendingBrief = nil
        startApproval = nil
        phase = .stopping
        if let track = checkTrack {
            if !failed && !stopped && totalDrops == 0 {
                checkResults[track] = checkLevels
                let empty = checkLevels.result == .noFrames
                performance.metrics.event("Audio level check finished", [
                    "mic": track == .microphone ? 1 : 0, "call": track == .system ? 1 : 0,
                    "frames": checkLevels.frames, "active_frames": checkLevels.active, "peak_dbfs": checkLevels.peakDB,
                    "detected": checkLevels.result == .detected ? 1 : 0, "elapsed_ms": MeetingMetrics.elapsed(actionStart)
                ], stage: .capture, level: empty ? .warning : .info)
            }
        } else {
            coach.automatic = false
            coach.cancel()
            if library.record != nil {
                coach.shared = []
                await library.finish(failed: failed || library.critical)
            }
        }
        performance.metrics.event("Closed audio pipeline", ["frames": frames, "turns": turns, "uncertain": uncertain,
            "speakers": session.speakers, "parts": session.parts, "dropped": totalDrops, "withheld": checking ? 0 : coach.withheld,
            "assistant_off_turns": assistantOffTurns, "cancelled": performance.cancelled,
            "elapsed_ms": MeetingMetrics.elapsed(actionStart)], stage: .capture)
        performance.summarize()
        generation = UUID()
        if !checking { compact?.close() }
        current = nil
        work = nil
        micLevel = 0
        callLevel = 0
        session.file = nil
        if library.record == nil { practice = false }
        phase = .idle
        checkTrack = nil
    }

    private func receive(_ signal: MeetingSignal, generation: UUID) {
        guard generation == self.generation else { return }
        let performance = pipelinePerformance
        switch signal {
        case .waitingForAudio:
            if phase == .starting { notice = .waitingForAudio }
        case .ready(let clock, let microphoneID):
            guard phase == .starting else { return }
            if checkTrack == .microphone { checkedMicrophoneID = microphoneID }
            let resuming = session.parts > 0
            session.begin(at: clock)
            phase = checking ? .checking : .live
            if resuming {
                library.setPaused(false)
                if coach.automatic && coach.pausedCloud == nil {
                    coach.enableAtStart(clock)
                    coach.live?.start()
                }
            } else if !checking {
                library.begin(invite: invite, replay: practice, context: coach.context)
                // Permission covers only the mode, account, model and facts selected at Start.
                if let approved = startApproval {
                    if approved == approval && !needsPlan {
                        if let pendingBrief { coach.activate(pendingBrief, at: clock) }
                        else {
                            prepareMaterials(sharing: startSharing)
                            coach.enableAtStart(clock)
                        }
                    } else {
                        notice = MeetingIssue("Assistant settings changed during startup. Turn Assistant on to use the new settings.", isError: false)
                        performance.metrics.event("Withheld automatic replies after a settings change", stage: .auth)
                    }
                    startApproval = nil
                }
                pendingBrief = nil
            }
            let startup = MeetingMetrics.elapsed(partStart)
            performance.record(resuming ? .resume : .startup, startup)
            performance.metrics.event(resuming ? "Audio input resumed" : "Audio input started", ["elapsed_ms": startup, "part": session.parts], stage: resuming ? .resume : .startup)
        case .text(let turn): accept(turn)
        case .speech(let track, let activity):
            if phase == .live { coach.live?.guidance.activity(activity, on: track) }
        case .levels(let microphone, let call):
            micLevel = microphone
            callLevel = call
        case .health(let health):
            if checking { checkLevels.merge(health.levels) }
            frames += health.frames
            performance.record(.audioQueue, health.peakQueue, warnAbove: 500)
            performance.record(.capture, health.peakProcessing, warnAbove: 400)
            performance.metrics.event("Audio buffer health", health.counts, stage: .capture)
        case .waitForModel(let ms):
            // Only the runner has taken the engine at this point. A failed storage check leaves it ready for retry.
            let reused = warm
            warm = false
            performance.record(.modelLoad, ms)
            performance.metrics.event("Speech model ready", ["elapsed_ms": ms, "warmed": reused ? 1 : 0], stage: .modelLoad)
        case .missing(let count):
            totalDrops += count
            performance.missed(count)
            if checking {
                notice = MeetingIssue("Some audio was lost during the level check. Run the check again.")
                return
            }
            coach.automatic = false
            notice = MeetingIssue("Some audio was lost. Automatic suggestions are paused. Check the transcript before resuming.")
        }
    }

    private func accept(_ input: MeetingUtterance) {
        guard !checking, session.start > 0, phase == .live || phase == .pausing || phase == .stopping else { return }
        let before = MeetingMetrics.now
        let turn = session.adjusted(input)
        let started = session.start - session.offset * 1_000
        let completed = library.receive(turn, spokenAt: session.wallStart.addingTimeInterval(input.offset))
        if phase == .live {
            let speaking = lastDraft[.microphone] != nil || micLevel >= MeetingAudioLevels.threshold
            speechWindow.receive(turn, segment: completed, session: session, model: self, speaking: speaking)
        }
        guard !turn.text.isEmpty else {
            lastDraft[turn.track] = nil
            tentative[turn.track] = nil
            return
        }
        if !turn.final {
            if lastDraft[turn.track] == nil {
                lastDraft[turn.track] = before
                performance.record(.draft, MeetingMetrics.elapsed(started + turn.offset * 1_000))
            }
            if turn.track == .system, coach.automatic, !turn.overlap {
                tentative[turn.track] = MeetingTopic.detect(turn.text)?.rawValue
            }
            return
        }
        turns += 1
        if turn.overlap { uncertain += 1 }
        if let ms = turn.recognitionMS { performance.record(.transcription, ms, warnAbove: 300) }
        if let ms = turn.speakerMS { performance.record(.speaker, ms) }
        if let end = turn.speechEnd { performance.record(.endpoint, MeetingMetrics.elapsed(end), warnAbove: 800) }
        let same = tentative[turn.track].map { $0 == MeetingTopic.detect(turn.text)?.rawValue }
        performance.metrics.event("Final transcript turn", [
            "turn": turns, "mic": turn.track == .microphone ? 1 : 0, "label": turn.speaker == nil ? 0 : 1,
            "words": turn.text.split(whereSeparator: \.isWhitespace).count, "short_reply": completed?.isShortReply == true ? 1 : 0,
            "overlap": turn.overlap ? 1 : 0, "forced_cut": turn.forced ? 1 : 0, "quiet_ms": turn.quietMS ?? -1,
            "asr_ms": turn.recognitionMS ?? -1, "speaker_ms": turn.speakerMS ?? -1,
            "draft_to_final_ms": lastDraft[turn.track].map(MeetingMetrics.elapsed) ?? -1,
            "from_speech_ms": turn.speechEnd.map(MeetingMetrics.elapsed) ?? -1, "topic_stable": same.map { $0 ? 1 : 0 } ?? -1
        ], stage: .transcription)
        lastDraft[turn.track] = nil
        tentative[turn.track] = nil
        guard phase == .live, coach.live == nil, var completed else { return }
        // A revised start must never move pre-approval speech into the approved interval.
        completed.offset = min(turn.offset, completed.offset)
        if usingCall, !practice, library.settings.microphone, !turn.forced || turn.track == .microphone,
           started + completed.offset * 1_000 >= coach.enabledAt {
            let speaking = lastDraft[.microphone] != nil || micLevel >= MeetingAudioLevels.threshold
            let end = turn.speechEnd.map { ($0 - started) / 1_000 } ?? turn.endOffset
            coach.observeReply(completed, end: end, speaking: speaking)
        }
        guard !turn.forced, turn.track == (usingCall ? .system : .microphone) else { return }
        guard coach.automatic, !coach.mode.onlineEnabled || coach.live != nil else { assistantOffTurns += 1; return }
        guard !completed.isShortReply else { return }
        // Apple reports a time on the meeting clock. NVIDIA reports the same instant on the uptime clock.
        let speechEnd = turn.speechEnd ?? turn.endOffset.map { started + $0 * 1_000 }
        coach.autoSuggest(completed, name: library.settings.name, invite: invite, profile: sources.facts,
                          speechEnd: speechEnd, started: started, group: requiresName,
                          microphoneOnly: !usingCall, speakerNames: library.record?.speakerNames ?? [:])
    }
}
