import AVFoundation
import XCTest
@testable import Toolbox

private actor FailedResume: MeetingRunning {
    func run(from frame: Int) async throws { throw MeetingFailure("The selected input is unavailable.") }
    func stop() async {}
}

final class MeetingSessionTests: XCTestCase {
    @MainActor func testPauseSavesReleasesAndResumesSameMeetingWithoutReusingSpeakerNames() async throws {
        let first = MeetingFixture.Feed.makeStream()
        let second = MeetingFixture.Feed.makeStream()
        defer { first.continuation.finish(); second.continuation.finish() }
        let resumed = Locked(false)
        let model = MeetingModel(files: try meetingFiles()) { _, _, _, _, _, output in
            MeetingFixture(resumed.value ? second : first, output: output)
        }
        await model.open(registerQuit: false)
        model.library.settings.system = true
        model.library.settings.name = "Taylor"
        model.library.draft.title = "Example"
        model.start(assistant: true)
        first.continuation.yield(.ready(MeetingMetrics.now - 10_000))
        try await waitUntil("first audio started") { model.phase == .live }
        let run = model.performance.metrics.run
        let id = try XCTUnwrap(model.library.record?.id)
        first.continuation.yield(.text(.init(track: .system, text: "How would you merge intervals?", final: true, offset: 2, speaker: 1)))
        try await waitUntil("named question appeared") { model.coach.local != nil }
        let turn = try XCTUnwrap(model.library.record?.segments.first)
        model.library.name(turn, as: "Morgan")
        let answer = try XCTUnwrap(model.coach.advice(for: turn.id)?.local)
        XCTAssertEqual(answer.origin, "Prepared cue")
        first.continuation.yield(.text(.init(track: .microphone, text: "Start by sorting.", final: true, offset: 6)))
        model.pause()
        try await waitUntil("both tracks drained") { model.phase == .paused }
        XCTAssertEqual(model.library.record?.status, "paused")
        XCTAssertEqual(model.library.record?.segments.count, 2)
        XCTAssertTrue(model.library.saved)
        XCTAssertTrue(model.focused)
        XCTAssertTrue(model.assistantOn)
        XCTAssertFalse(model.ready)
        XCTAssertEqual(model.micLevel, 0)
        XCTAssertEqual(model.callLevel, 0)
        let clock = model.elapsed
        XCTAssertGreaterThanOrEqual(clock, 10)
        model.library.draft.notes = "A typed note while paused"
        model.setAssistant(false)
        XCTAssertFalse(model.assistantOn)
        XCTAssertNil(model.coach.advice(for: turn.id))
        model.coach.automatic = true
        await model.library.flush()
        XCTAssertEqual(model.elapsed, clock)
        resumed.set(true)
        model.resume()
        second.continuation.yield(.ready(MeetingMetrics.now))
        try await waitUntil("input resumed") { model.phase == .live }
        second.continuation.yield(.text(.init(track: .system, text: "How would you implement an LRU cache?", final: true, offset: 0.2, speaker: 1)))
        try await waitUntil("resumed answer") { model.coach.local?.origin == "Prepared cue" }
        let record = try XCTUnwrap(model.library.record)
        let final = try XCTUnwrap(record.segments.last)
        XCTAssertNotEqual(turn.speaker, final.speaker)
        XCTAssertEqual(record.name(for: turn), "Morgan")
        XCTAssertEqual(record.name(for: final), "Speaker 2")
        XCTAssertEqual(record.name(for: try record.segments.element(at: 1)), "Taylor")
        XCTAssertFalse(model.requiresName, "A restarted speaker index by itself doesn't establish multiple callers.")
        XCTAssertGreaterThanOrEqual(final.offset, clock)
        XCTAssertNotNil(final.spokenAt)
        XCTAssertEqual(model.performance.metrics.run, run)
        XCTAssertEqual(model.performance.stats[.resume]?.count, 1)
        model.stop()
        try await waitUntil("one durable meeting") { model.finished && model.library.saved }
        let reopened = MeetingModel(files: model.library.files)
        await reopened.open(registerQuit: false)
        XCTAssertEqual(reopened.library.history.count, 1)
        let saved = try XCTUnwrap(reopened.library.history.first)
        XCTAssertEqual(saved.id, id)
        XCTAssertEqual(saved.title, "Example")
        XCTAssertEqual(saved.notes, "A typed note while paused")
        XCTAssertEqual(saved.segments.count, 3)
        XCTAssertEqual(saved.name(for: turn), "Morgan")
        let json = try XCTUnwrap(String(bytes: JSONEncoder().encode(saved), encoding: .utf8))
        XCTAssertFalse(json.contains(answer.text))
    }

    @MainActor func testFailedResumeStaysPausedThenEndClosesCleanly() async throws {
        let first = MeetingFixture.Feed.makeStream()
        let unavailable = Locked(false)
        let model = MeetingModel(files: try meetingFiles()) { _, _, _, _, _, output in
            if unavailable.value { return FailedResume() }
            return MeetingFixture(first, output: output)
        }
        await model.open(registerQuit: false)
        model.start()
        first.continuation.yield(.ready(MeetingMetrics.now))
        first.continuation.yield(.text(.init(track: .microphone, text: "Before the pause", final: true, offset: 0)))
        try await waitUntil("audio started") { model.library.record?.segments.count == 1 }
        model.pause()
        try await waitUntil("audio paused") { model.phase == .paused }
        unavailable.set(true)
        model.resume()
        try await waitUntil("resume failure shown") { model.phase == .paused && model.notice != nil }
        XCTAssertEqual(model.library.record?.status, "paused")
        let closed = await model.shutdown()
        XCTAssertTrue(closed)
        XCTAssertTrue(model.finished)
        XCTAssertEqual(model.library.history.first?.segments.first?.text, "Before the pause")
        XCTAssertEqual(model.library.history.first?.status, "complete")
    }

    @MainActor func testDraftReplacementAndSpeakerIdentityStopAtAPauseBoundary() async throws {
        let store = MeetingLibrary(try meetingFiles(), performance: MeetingPerformance())
        await store.open()
        store.begin(invite: nil, replay: false)
        let one = try XCTUnwrap(store.receive(.init(track: .system, text: "unfinished", final: false, offset: 9.8)))
        store.setPaused(true)
        await store.flush()
        let copy = try XCTUnwrap(store.record).validated()
        XCTAssertEqual(copy.status, "interrupted")
        XCTAssertNil(store.receive(.init(track: .system, text: "ignored", final: false, offset: 10)))
        store.setPaused(false)
        let draft = try XCTUnwrap(store.receive(.init(track: .system, text: "new", final: false, offset: 10.1)))
        let last = try XCTUnwrap(store.receive(.init(track: .system, text: "new speech", final: true, offset: 10.1)))
        XCTAssertEqual(last.id, draft.id)
        XCTAssertNotEqual(last.id, one.id)
        XCTAssertEqual(store.record?.segments.map(\.text), ["unfinished", "new speech"])
        await store.finish(failed: false)
    }

    @MainActor func testTwoQuestionsKeepAdviceUnderTheirOwnTurnAndOutOfNotes() async throws {
        let feed = MeetingFixture.Feed.makeStream()
        let model = MeetingModel(files: try meetingFiles()) { _, _, _, _, _, output in MeetingFixture(feed, output: output) }
        await model.open(registerQuit: false)
        model.library.settings.system = true
        model.start(assistant: true)
        feed.continuation.yield(.ready(MeetingMetrics.now))
        let first = "How would you implement an LRU cache?"
        let second = "How would you merge intervals?"
        feed.continuation.yield(.text(.init(track: .system, text: "How would", final: false, offset: 2)))
        feed.continuation.yield(.text(.init(track: .system, text: first, final: true, offset: 2)))
        feed.continuation.yield(.text(.init(track: .system, text: second, final: true, offset: 4)))
        try await waitUntil("two questions routed") { model.coach.last == second }
        let record = try XCTUnwrap(model.library.record)
        let one = try XCTUnwrap(record.segments.first)
        let two = try XCTUnwrap(record.segments.last)
        let reply = try XCTUnwrap(model.coach.advice(for: one.id)?.local?.text)
        XCTAssertNotEqual(reply, model.coach.advice(for: two.id)?.local?.text)
        XCTAssertEqual(record.segments.map(\.text), [first, second])
        model.noteMaker.prepare()
        let review = try XCTUnwrap(model.noteMaker.review)
        XCTAssertFalse(review.transcript.contains(reply))
        XCTAssertTrue(review.transcript.contains(second))
        model.sheet = .generateNotes
        model.sheet = nil
        XCTAssertNil(model.noteMaker.review)
        model.stop()
        try await waitUntil("ended") { model.finished }
        model.newMeeting()
        XCTAssertFalse(model.focused)
        XCTAssertNil(model.coach.advice(for: one.id))
        await model.library.flush()
    }

    @MainActor func testSkipCountsSurviveAccountSetupButNotAnotherMeeting() throws {
        let coach = MeetingModel(files: try meetingFiles()).coach
        let turn = MeetingTurn(text: "Good afternoon.", final: true, offset: 1, sequence: 0, track: .system)
        coach.automatic = true
        coach.autoSuggest(turn, name: "", invite: nil, profile: [], speechEnd: nil, started: coach.enabledAt)
        coach.reset(keepingCount: true)
        XCTAssertEqual(coach.withheld, 1)
        XCTAssertFalse(coach.automatic)
        coach.reset()
        XCTAssertEqual(coach.withheld, 0)
    }

    func testPracticeSeeksByAudioFramesAndRejectsReplacementFiles() async throws {
        let files = try meetingFiles()
        let url = files.root.appendingPathComponent("fixture.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960))
        buffer.frameLength = 960
        let samples = try XCTUnwrap(buffer.floatChannelData).pointee
        for index in 0..<960 { samples[index] = index < 640 ? 0.10 : 0.45 }
        do {
            let writer = try AVAudioFile(forWriting: url, settings: format.settings)
            try writer.write(from: buffer)
        }
        let source = MeetingReplay(url)
        try await source.prepare(from: 0)
        try await source.prepare(from: 2)
        let (stream, feed) = MeetingFrameStream.makeStream()
        try await source.feed(to: feed)
        var frames = [MeetingAudioFrame]()
        for try await frame in stream { frames.append(frame) }
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(try XCTUnwrap(frames.first?.level), 0.45, accuracy: 0.001)
        let moved = files.root.appendingPathComponent("moved.wav")
        try FileManager.default.moveItem(at: url, to: moved)
        try FileManager.default.copyItem(at: moved, to: url)
        do {
            try await source.prepare(from: 1)
            XCTFail("A replacement file must never be replayed under the old approval")
        } catch { XCTAssertTrue(error is MeetingFailure) }
    }
}
