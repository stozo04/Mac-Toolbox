import Foundation
import XCTest
@testable import Toolbox

/// Drive the same model lifecycle as live audio, without a device, login or speech engine.
actor MeetingFixture: MeetingRunning {
    static let technicalQuestion = """
    Imagine we are designing a retrieval system for a support team that searches policy documents and product manuals across many regions. \
    Some questions depend on an exact identifier while others use wording that differs from the source. \
    We have a small set of labeled queries and limited time before launch. \
    How would you evaluate whether the retriever returns the right documents, separately from the quality of the generated answer?
    """

    typealias Feed = AsyncStream<MeetingSignal>
    let stream: Feed
    let input: Feed.Continuation
    let output: MeetingRun.Output

    init(_ source: (stream: Feed, continuation: Feed.Continuation), output: @escaping MeetingRun.Output) {
        stream = source.stream
        input = source.continuation
        self.output = output
    }

    func run(from frame: Int) async throws {
        for await signal in stream { await output(signal) }
    }

    func stop() async { input.finish() }
}

final class MeetingLifecycleTests: XCTestCase {
    @MainActor private func fixture() async throws -> (MeetingModel, AsyncStream<MeetingSignal>.Continuation) {
        let feed = AsyncStream<MeetingSignal>.makeStream()
        let model = MeetingModel(files: try meetingFiles()) { _, _, _, _, _, output in MeetingFixture(feed, output: output) }
        await model.open(registerQuit: false)
        model.library.settings.system = true
        return (model, feed.continuation)
    }

    @MainActor func testMicResultSurvivesQuietSystemCheckAndFinalFramesCountWithoutMeterRefresh() async throws {
        let model = MeetingModel(files: try meetingFiles()) { settings, file, _, _, checking, output in
            XCTAssertTrue(checking)
            XCTAssertNil(file)
            XCTAssertNotEqual(settings.microphone, settings.system)
            let feed = MeetingFixture.Feed.makeStream()
            feed.continuation.yield(.ready(MeetingMetrics.now, microphoneID: settings.microphone ? "fixture-input" : nil))
            feed.continuation.yield(.levels(0, 0))
            var health = MeetingSignal.Health()
            if settings.microphone {
                // Reproduce a mic with 113 active frames followed by an all-quiet system audio check.
                for _ in 0..<138 { health.levels.add(0) }
                for _ in 0..<113 { health.levels.add(0.02) }
                health.microphone = 251
            } else {
                for _ in 0..<260 { health.levels.add(0) }
                health.call = 260
            }
            feed.continuation.yield(.health(health))
            feed.continuation.finish()
            return MeetingFixture(feed, output: output)
        }
        await model.open(registerQuit: false)
        model.library.settings.system = true
        let original = model.library.settings
        let run = model.performance.metrics.run
        for track in [MeetingTrack.microphone, .system] {
            model.start(test: track)
            XCTAssertEqual(model.checkTrack, track)
            try await waitUntil("finished checking levels") { !model.running }
            XCTAssertNil(model.checkTrack)
            XCTAssertEqual(model.checkResults[.microphone]?.result, .detected)
            XCTAssertEqual(model.checkResults[.microphone]?.active, 113)
        }
        XCTAssertEqual(model.checkResults[.system]?.result, .silent)
        XCTAssertEqual(model.checkResults[.system]?.frames, 260)
        XCTAssertEqual(model.library.settings, original)
        XCTAssertEqual(model.performance.metrics.run, run)
        XCTAssertTrue(model.performance.stats.isEmpty)
        XCTAssertTrue(model.library.history.isEmpty)
        XCTAssertNil(model.library.record)
        XCTAssertFalse(model.coach.automatic)
        model.validateMicrophone("fixture-input")
        XCTAssertEqual(model.checkResults[.microphone]?.result, .detected)
        model.validateMicrophone("different-input")
        XCTAssertNil(model.checkResults[.microphone])
        XCTAssertEqual(model.checkResults[.system]?.result, .silent)
    }

    @MainActor func testStoppedLevelCheckDoesNotReportNoAudio() async throws {
        let (model, input) = try await fixture()
        defer { input.finish() }
        model.start(test: .microphone)
        input.yield(.ready(MeetingMetrics.now))
        try await waitUntil("mic level check running") { model.phase == .checking }
        // Stay on the main actor and clean up the pending request before any engine gets to run.
        model.coach.prep = .none
        model.coach.ask("Can you outline a fictional city?", profile: [])
        XCTAssertEqual(model.coach.local?.pending, true)
        model.stop()
        XCTAssertEqual(model.coach.local?.pending, true)
        XCTAssertEqual(model.performance.cancelled, 0)
        model.coach.cancel()
        try await waitUntil("mic level check stopped") { !model.running }
        XCTAssertTrue(model.checkResults.isEmpty)
        XCTAssertTrue(model.library.history.isEmpty)
        XCTAssertNil(model.notice)
    }

    @MainActor func testMissingDiagnosticFramesRequestAnotherCheckWithoutClaimingAResult() async throws {
        let (model, input) = try await fixture()
        defer { input.finish() }
        model.start(test: .system)
        XCTAssertEqual(model.phase, .starting)
        input.yield(.ready(MeetingMetrics.now))
        input.yield(.missing(3))
        var health = MeetingSignal.Health()
        health.levels.add(0.1)
        input.yield(.health(health))
        input.finish()
        try await waitUntil("incomplete system check ended") { !model.running }
        XCTAssertEqual(model.totalDrops, 3)
        XCTAssertEqual(model.performance.dropped, 0)
        XCTAssertEqual(model.notice?.message, "Some audio was lost during the level check. Run the check again.")
        XCTAssertNil(model.checkResults[.system])
        XCTAssertNil(model.library.record)
    }

    @MainActor func testShutdownJoinsCancelledSpeechWarmupAndCanRunTwice() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        model.library.settings.nvidia = true
        model.prepareSpeech()
        XCTAssertTrue(model.warming)
        let closed = await model.shutdown()
        XCTAssertTrue(closed)
        XCTAssertFalse(model.warming)
        XCTAssertFalse(model.warm)
        XCTAssertNil(model.notice)
        let second = await model.shutdown()
        XCTAssertTrue(second)
    }

    @MainActor func testShutdownDrainsLiveAudioAndPersistsTheLastTurn() async throws {
        let (model, input) = try await fixture()
        defer { input.finish() }
        model.start(assistant: true)
        input.yield(.ready(MeetingMetrics.now))
        try await waitUntil("started before shutdown") { model.phase == .live }
        input.yield(.text(.init(track: .system, text: "Fictional final turn", final: true, offset: 0)))
        let closed = await model.shutdown()
        XCTAssertTrue(closed)
        XCTAssertFalse(model.running)
        XCTAssertFalse(model.coach.automatic)
        let reopened = MeetingModel(files: model.library.files)
        await reopened.open(registerQuit: false)
        XCTAssertEqual(reopened.library.history.count, 1)
        let saved = try XCTUnwrap(reopened.library.history.first)
        XCTAssertEqual(saved.segments.last?.text, "Fictional final turn")
    }

    @MainActor func testLocalCueEngineStopsAndRestartsWithoutLosingText() async throws {
        let (model, input) = try await fixture()
        defer { input.finish() }
        model.library.draft.notes = "Before"
        model.start(assistant: true)
        input.yield(.ready(MeetingMetrics.now))
        try await waitUntil("live with assistance") { model.phase == .live && model.assistantOn }
        let id = try XCTUnwrap(model.library.record?.id)
        input.yield(.text(.init(track: .system, text: "How would you merge intervals?", final: true, offset: 0)))
        try await waitUntil("a local cue") { model.coach.local?.origin == "Prepared cue" }
        model.setAssistant(false)
        XCTAssertNil(model.coach.local)
        model.library.draft.notes = "Still transcribing"
        input.yield(.text(.init(track: .system, text: "How would you implement an LRU cache?", final: true, offset: 2)))
        try await waitUntil("second turn saved with the assistant off") {
            model.library.record?.segments.count == 2 && model.library.saved
        }
        XCTAssertNil(model.coach.local)
        XCTAssertEqual(model.library.record?.id, id)
        XCTAssertTrue(model.running)
        model.coach.automatic = true
        input.yield(.text(.init(track: .system, text: "How would you solve two sum?", final: true, offset: 5)))
        try await waitUntil("new questions enabled") { model.coach.local?.text.contains("complement") == true }
        model.stop()
        try await waitUntil("audio and storage drained") { model.finished }
        XCTAssertEqual(model.library.record?.status, "complete")
        XCTAssertFalse(model.assistantOn)
        let reopened = MeetingModel(files: model.library.files)
        await reopened.open(registerQuit: false)
        let saved = try XCTUnwrap(reopened.library.history.first)
        XCTAssertEqual(saved.id, id)
        XCTAssertEqual(saved.notes, "Still transcribing")
        XCTAssertEqual(saved.segments.count, 3)
        XCTAssertEqual(saved.segments.compactMap(\.track), [.system, .system, .system])
    }

    @MainActor func testDisconnectedAssistantStaysOffWithoutLosingMicText() async throws {
        let (model, input) = try await fixture()
        defer { input.finish() }
        model.beginSetup()
        model.chooseAssistant(false)
        model.startTranscript()
        input.yield(.ready(MeetingMetrics.now))
        try await waitUntil("transcription only") { model.phase == .live }
        XCTAssertFalse(model.assistantOn)
        model.setAssistant(true)
        input.yield(.text(.init(track: .microphone, text: "How would you merge intervals?", final: true, offset: 1)))
        try await waitUntil("mic text") { model.library.record?.segments.count == 1 }
        XCTAssertNil(model.coach.local)
        model.coach.mode = .both
        XCTAssertFalse(model.assistantOn)
        model.setAssistant(true)
        XCTAssertNil(model.sheet)
        XCTAssertFalse(model.canToggleAssistant)
        XCTAssertFalse(model.coach.automatic)
        XCTAssertTrue(model.running)
        model.sheet = nil
        model.stop()
        try await waitUntil("meeting saved") { model.finished }
    }

    @MainActor func testPracticeStartCannotAuthorizeAnotherModeOrAccountDuringWarmup() async throws {
        let (model, input) = try await fixture()
        defer { input.finish() }
        model.start(file: model.library.files.root.appendingPathComponent("fixture.wav"), assistant: true)
        XCTAssertEqual(model.phase, .starting)
        XCTAssertFalse(model.canSelectMode)
        model.coach.mode = .both
        input.yield(.ready(MeetingMetrics.now))
        try await waitUntil("practice becomes live") { model.phase == .live }
        XCTAssertFalse(model.assistantOn)
        XCTAssertNotNil(model.notice)
        input.yield(.text(.init(track: .system, text: "How would you implement an LRU cache?", final: true, offset: 1)))
        try await waitUntil("local transcript") { model.library.record?.segments.count == 1 }
        XCTAssertNil(model.coach.online)
        XCTAssertNil(model.coach.local)
        model.stop()
        try await waitUntil("practice finished") { model.finished }
        model.newMeeting()
        XCTAssertFalse(model.practice)
        await model.library.flush()
    }

    @MainActor func testChangedSharingDuringSetupRequiresNewApprovalEvenWithValidMode() async throws {
        let (model, input) = try await fixture()
        defer { input.finish() }
        model.start(assistant: true)
        model.coach.shared.insert(UUID())
        input.yield(.ready(MeetingMetrics.now))
        try await waitUntil("ready") { model.phase == .live }
        XCTAssertFalse(model.assistantOn)
        XCTAssertNotNil(model.notice)
        model.stop()
        try await waitUntil("all sharing cleared") { model.finished && model.coach.shared.isEmpty }
    }

    @MainActor func testCancellationBeforeReadyResetsPracticeAndNoMeetingIsSaved() async throws {
        let (model, input) = try await fixture()
        defer { input.finish() }
        model.library.settings.system = false
        model.start(file: model.library.files.root.appendingPathComponent("fixture.wav"), assistant: true)
        XCTAssertTrue(model.practice)
        model.stop()
        try await waitUntil("practice cancelled") { model.phase == .idle }
        XCTAssertFalse(model.practice)
        XCTAssertFalse(model.usingCall)
        XCTAssertTrue(model.library.history.isEmpty)
        XCTAssertNil(model.library.record)
        model.beginSetup()
        model.chooseAssistant(true)
        XCTAssertEqual(model.sheet, .setup)
        XCTAssertFalse(model.canConfirmAssistant)
    }

    @MainActor func testNamePreferencePersistsAndCannotBeResetByCalendar() async throws {
        let (model, input) = try await fixture()
        defer { input.finish() }
        let single = MeetingInvite(id: "a", title: "Call", start: .now, end: Date().addingTimeInterval(600), guests: ["Sam"])
        model.library.settings.requireName = true
        model.select(single)
        XCTAssertTrue(model.requiresName)
        model.newMeeting()
        XCTAssertTrue(model.requiresName)
        await model.library.flush()
        let reopened = MeetingModel(files: model.library.files)
        await reopened.open(registerQuit: false)
        XCTAssertTrue(reopened.requiresName)
        reopened.library.settings.requireName = false
        reopened.select(single)
        XCTAssertFalse(reopened.requiresName)
        var group = single
        group.guests.append("Alex")
        reopened.select(group)
        XCTAssertFalse(reopened.requiresName)
        XCTAssertFalse(reopened.missingName)
        reopened.library.settings.requireName = true
        XCTAssertTrue(reopened.missingName)
        reopened.library.settings.name = "Taylor"
        XCTAssertTrue(reopened.requiresName)
        XCTAssertFalse(reopened.missingName)
        await reopened.library.flush()
    }

    @MainActor func testCloudFailureKeepsLocalAnswersAndRequiresDeliberateResume() throws {
        let coach = MeetingModel(files: try meetingFiles()).coach
        coach.mode = .both
        coach.automatic = true
        coach.ask("How would you solve two sum?", profile: [])
        coach.pauseCloud("Check plan usage.")
        XCTAssertTrue(coach.automatic)
        XCTAssertNotNil(coach.local)
        coach.ask("How would you implement an LRU cache?", profile: [], automatic: true)
        XCTAssertNotNil(coach.local)
        XCTAssertNil(coach.online)
        coach.ask("How would you merge intervals?", profile: [])
        XCTAssertNil(coach.online)
        XCTAssertNotNil(coach.pausedCloud)
        coach.allowAutomaticReplies()
        XCTAssertNil(coach.pausedCloud)
        coach.mode = .chatGPT
        coach.automatic = true
        coach.pauseCloud("Check plan usage.")
        XCTAssertTrue(coach.automatic)
        XCTAssertNotNil(coach.pausedCloud)
        let saved = MeetingFact(topic: "Role", fact: "An engineer.", origin: "Practice", question: "What do you do?")
        coach.ask(saved.question, profile: [saved], automatic: true)
        XCTAssertEqual(coach.local?.evidence, saved)
        XCTAssertNil(coach.online)
    }

    func testReviewedCodingQuestionBeatsRelatedTopicsAndGenericHints() {
        let one = MeetingFact(topic: "Caching", fact: "Used a bounded map.", origin: "Practice", question: "Why did you implement an LRU cache?")
        let two = MeetingFact(topic: "Cache", fact: "Added an eviction list.", origin: "Practice", question: "How did you implement your LRU cache?")
        for pack in [MeetingPrep.coding, .both] {
            let exact = MeetingQuestion(one.question, prep: pack, profile: [two, one])
            XCTAssertEqual(exact.instant?.evidence, one)
            XCTAssertEqual(exact.facts, [one])
        }
        XCTAssertNil(MeetingQuestion(one.question, prep: .hr, profile: [one]).instant)
        var duplicate = two
        duplicate.question = one.question
        XCTAssertNil(MeetingQuestion(one.question, prep: .both, profile: [one, duplicate]).instant)
    }
}
