import AVFoundation
import CryptoKit
import XCTest
@testable import Toolbox

final class MeetingSignalTests: XCTestCase {
    func testEarlySystemAudioCannotAdvanceTheSpeechClockPastConsent() throws {
        let ready = 1_000.0
        let enabled = ready + 10_000
        var stream = MeetingFrameBuffer()
        let before = [Float](repeating: 1, count: 96 * 20)
        for n in 1...20 {
            XCTAssertTrue(stream.stereo48k(before, track: .system, at: ready - 400 + Double(n * 20), since: .infinity).isEmpty)
        }
        XCTAssertTrue(stream.stereo48k(before, track: .system, at: ready + 10, since: ready).isEmpty)
        let phrase = [Float](repeating: 0.125, count: 96 * 20)
        var last: MeetingAudioFrame?
        for n in 1...490 {
            let end = ready + 10 + Double(n * 20)
            last = try XCTUnwrap(stream.stereo48k(phrase, track: .system, at: end, since: ready).first)
            XCTAssertEqual(last?.number, n)
            XCTAssertEqual(last?.samples.first, 0.125)
        }
        let frame = try XCTUnwrap(last)
        let speechStart = ready + Double(frame.number - 1) * 20
        XCTAssertLessThan(speechStart, enabled)
        XCTAssertLessThan(frame.end, enabled)
        XCTAssertGreaterThan(speechStart + 400, enabled, "Retaining the old buffers would have passed the sharing cutoff")
    }

    func testFrameBufferInterleavedAudioSplitAcrossCallbacks() throws {
        var mono = MeetingFrameBuffer()
        let stereo = Array(repeating: [Float(0.6), Float(0.2)], count: 1_999).flatMap { $0 }
        XCTAssertTrue(mono.stereo48k(Array(stereo.prefix(53)), track: .system, at: 50).isEmpty)
        let chunks = mono.stereo48k(Array(stereo.dropFirst(53)), track: .system, at: 100)
        XCTAssertEqual(chunks.count, 2)
        let one = try XCTUnwrap(chunks.first)
        let two = try XCTUnwrap(chunks.last)
        XCTAssertEqual(one.samples.count, 320)
        XCTAssertEqual(one.level, 0.4, accuracy: 0.0001)
        XCTAssertEqual(two.number, 2)
        XCTAssertEqual(two.end - one.end, 20, accuracy: 0.0001)
        let tail = mono.append([], track: .system, at: 120, flush: true)
        XCTAssertEqual(tail.count, 1)
        XCTAssertEqual(tail.first?.samples.last, 0)
    }

    func testAudioCheckCountsAllFramesIncludingThresholdAndDistinguishesQuietFromMissing() {
        var levels = MeetingAudioLevels()
        XCTAssertEqual(levels.result, .noFrames)
        levels.add(0)
        XCTAssertEqual(levels.result, .silent)
        levels.add(0.0005)
        XCTAssertEqual(levels.result, .low)
        XCTAssertEqual(levels.peakDB, -66)
        var last = MeetingAudioLevels()
        last.add(MeetingAudioLevels.threshold)
        levels.merge(last)
        XCTAssertEqual(levels.result, .detected)
        XCTAssertEqual(levels.frames, 3)
        XCTAssertEqual(levels.active, 1)
        XCTAssertEqual(levels.peakDB, -55)
        XCTAssertEqual(MeetingAudioLevels.meter(0), 0)
        XCTAssertEqual(MeetingAudioLevels.meter(.nan), 0)
        XCTAssertEqual(MeetingAudioLevels.meter(3), 1)
        XCTAssertGreaterThan(MeetingAudioLevels.meter(MeetingAudioLevels.threshold), 0.2)
    }

    func testPracticeFramesPreserveChannelAndTimeWithoutDevices() async throws {
        let files = try meetingFiles()
        let url = files.root.appendingPathComponent("question.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_920))
        buffer.frameLength = 1_920
        let samples = try XCTUnwrap(buffer.floatChannelData)
        for ch in 0..<2 {
            for frame in 0..<1_920 { samples[ch][frame] = ch == 0 ? 0.5 : 0.25 }
        }
        do {
            let writer = try AVAudioFile(forWriting: url, settings: format.settings)
            try writer.write(from: buffer)
        }
        let (stream, feed) = MeetingFrameStream.makeStream()
        let replay = MeetingReplay(url)
        try await replay.prepare(from: 0)
        try await replay.feed(to: feed)
        var list: [MeetingAudioFrame] = []
        for try await item in stream { list.append(item) }
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.first?.source, .system)
        XCTAssertEqual(try XCTUnwrap(list.first?.level), 0.375, accuracy: 0.001)
    }

    func testBriefSoundIsDistinguishedFromSustainedMicActivity() {
        var levels = MeetingAudioLevels()
        for _ in 0..<248 { levels.add(0) }
        for _ in 0..<4 { levels.add(0.0045) }
        XCTAssertEqual(levels.peakDB, -47)
        XCTAssertTrue(levels.brief)
        XCTAssertEqual(levels.result, .detected)

        var spoken = MeetingAudioLevels()
        for _ in 0..<133 { spoken.add(0) }
        for _ in 0..<132 { spoken.add(0.08) }
        XCTAssertEqual(spoken.peakDB, -22)
        XCTAssertFalse(spoken.brief)
        XCTAssertEqual(spoken.result, .detected)
    }

    @MainActor func testVeryLastAudioFrameRegistersInRealPipelineBeforeNextVisibleMeterUpdate() async throws {
        let files = try meetingFiles()
        let url = files.root.appendingPathComponent("short-pulse.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 640))
        buffer.frameLength = 640
        let samples = try XCTUnwrap(buffer.floatChannelData).pointee
        for frame in 0..<640 { samples[frame] = frame < 320 ? 0 : 0.03 }
        do {
            let writer = try AVAudioFile(forWriting: url, settings: format.settings)
            try writer.write(from: buffer)
        }
        let model = MeetingModel(files: files) { settings, _, warmup, folder, checking, output in
            MeetingRun(settings: settings, file: MeetingReplay(url), warmup: warmup, folder: folder, checkLevels: checking, output: output)
        }
        await model.open(registerQuit: false)
        model.start(test: .system)
        try await waitUntil("two frames measured") { !model.running }
        let result = try XCTUnwrap(model.checkResults[.system])
        XCTAssertEqual(result.result, .detected)
        XCTAssertEqual(result.frames, 2)
        XCTAssertEqual(result.active, 1)
        XCTAssertEqual(result.peakDB, -30)
        XCTAssertTrue(model.library.history.isEmpty)
    }

    func testSpeechModelsArePinnedAndWrongBytesRejected() throws {
        let files = try meetingFiles()
        XCTAssertEqual(MeetingSpeechAsset.required.count, 3)
        for asset in MeetingSpeechAsset.required {
            XCTAssertEqual(asset.sha256.count, 64)
            XCTAssertEqual(asset.revision.count, 40)
            XCTAssertTrue(asset.name.hasSuffix(".gguf"))
        }
        let valid = Data("model".utf8)
        let hash = SHA256.hash(data: valid).map { String(format: "%02x", $0) }.joined()
        let asset = MeetingSpeechAsset(model: "example", revision: "test", bytes: valid.count, sha256: hash)
        let file = files.root.appendingPathComponent(asset.name)
        try valid.write(to: file)
        XCTAssertNoThrow(try asset.verify(file))
        try Data("wrong".utf8).write(to: file)
        XCTAssertThrowsError(try asset.verify(file))
        let link = files.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertFalse(asset.matchesSize(at: link))
    }

    func testLatencySummaryUsesBoundedWindowAndMonotonicMeasurements() {
        var stats = MeetingMetrics.Distribution()
        XCTAssertTrue(stats.summary.isEmpty)
        stats.add(-1)
        for i in 1...100 { stats.add(i) }
        XCTAssertEqual(stats.count, 100)
        XCTAssertEqual(stats.summary["median_ms"], 50)
        XCTAssertEqual(stats.summary["p95_ms"], 95)
        stats.add(20_000)
        for _ in 0..<256 { stats.add(4) }
        XCTAssertEqual(stats.summary["samples"], 357)
        XCTAssertEqual(stats.summary["window"], 256)
        XCTAssertEqual(stats.summary["p95_ms"], 4)
        XCTAssertEqual(stats.worst, 20_000)
        XCTAssertEqual(MeetingMetrics.elapsed(MeetingMetrics.now + 100), 0)
    }

    func testLogDetailsDoNotEmitTranscriptsEmailOrCredentials() {
        let sentinel = "private-sentinel-speech-94711"
        let underlying = NSError(domain: sentinel, code: 73, userInfo: [
            NSLocalizedDescriptionKey: sentinel, NSFilePathErrorKey: "/tmp/\(sentinel)/demo",
            NSURLErrorKey: "https://host.invalid/?token=\(sentinel)", NSUnderlyingErrorKey: NSError(domain: sentinel, code: 19)
        ])
        let details = MeetingMetrics.safeDetails(underlying)
        XCTAssertFalse(String(describing: details).contains(sentinel))
        XCTAssertTrue(String(describing: details).contains("73"))
        let failed = MeetingMetrics.safeDetails(MeetingFailure(sentinel, httpStatus: 429))
        XCTAssertFalse(String(describing: failed).contains(sentinel))
        XCTAssertTrue(String(describing: failed).contains("429"))
        XCTAssertTrue(String(describing: failed).contains("MeetingHTTP"))
    }

    @MainActor func testPerformanceResetsAndSummariesAreContentFree() {
        let stats = MeetingPerformance()
        let old = stats.metrics.run
        stats.record(.localOpening, 4)
        stats.record(.localOpening, 5)
        stats.record(.firstText, 700)
        stats.cancelledReply()
        stats.summarize()
        XCTAssertEqual(stats.stats[.localOpening]?.count, 2)
        XCTAssertEqual(stats.cancelled, 1)
        stats.begin()
        XCTAssertNotEqual(old, stats.metrics.run)
        XCTAssertEqual(stats.cancelled, 0)
        XCTAssertTrue(stats.stats.isEmpty)
    }

    func testChatExportUsesOnlyVisibleUserBranch() throws {
        let files = try meetingFiles()
        let url = files.root.appendingPathComponent("conversations.json")
        func node(_ who: String, _ text: String, _ parent: String?) -> [String: Any] {
            let message: [String: Any] = ["author": ["role": who], "content": ["content_type": "text", "parts": [text]] as [String: Any]]
            var value: [String: Any] = ["message": message]
            if let parent { value["parent"] = parent }
            return value
        }
        let chat: [String: Any] = [
            "title": "Sample", "current_node": "assistant",
            "mapping": ["assistant": node("assistant", "fabricated", "user"), "old": node("user", "obsolete", nil),
                        "system": node("system", "ignore", nil), "user": node("user", "verified by me", "system")]
        ]
        try JSONSerialization.data(withJSONObject: [chat]).write(to: url)
        let facts = try MeetingSourceImport.load(url)
        XCTAssertEqual(facts.map(\.fact), ["verified by me"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.root.appendingPathComponent("reviewed.json").path))
    }

    @MainActor func testExplicitApprovalEditAndRemovalRevokeSharing() async throws {
        let files = try meetingFiles()
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        var example = MeetingFact(topic: "Team", fact: "Worked with one team.", origin: "My notes", question: "Which team?")
        model.sources.save(example)
        XCTAssertEqual(model.sources.facts, [example])
        model.coach.shared.insert(example.id)
        example.fact = "Worked with two teams."
        model.sources.save(example)
        XCTAssertEqual(model.sources.facts, [example])
        XCTAssertTrue(model.coach.shared.isEmpty)
        model.coach.shared.insert(example.id)
        model.sources.remove(example)
        XCTAssertTrue(model.coach.shared.isEmpty)
        let reopened = MeetingModel(files: files)
        await reopened.open(registerQuit: false)
        XCTAssertTrue(reopened.sources.facts.isEmpty)
    }

    @MainActor func testGoogleGuestsExcludeMeResourcesDeclinedAndCancelled() throws {
        let event = """
        {"id":"item","summary":"Planning","start":{"dateTime":"2026-12-20T19:00:00Z"},"end":{"dateTime":"2026-12-20T19:30:00Z"},
        "attendees":[{"displayName":"Myself","self":true},{"displayName":"Guest"},{"displayName":"Room","resource":true},
        {"displayName":"Busy","responseStatus":"declined"}],"status":"confirmed"}
        """
        func decode(_ value: String) throws -> MeetingInvite? {
            try JSONDecoder().decode(MeetingGoogle.Event.self, from: Data(value.utf8)).invite
        }
        let invite = try XCTUnwrap(decode(event))
        XCTAssertEqual(invite.guests, ["Guest"])
        XCTAssertNil(try decode(event.replacingOccurrences(of: "confirmed", with: "cancelled")))
        XCTAssertNil(try decode(event.replacingOccurrences(of: "dateTime", with: "date")))
        XCTAssertNil(try decode(event.replacingOccurrences(of: #""self":true"#, with: #""self":true,"responseStatus":"declined""#)))
        XCTAssertEqual(MeetingCalendar.imminent([invite], at: invite.start.addingTimeInterval(-60)), invite)
        XCTAssertNil(MeetingCalendar.imminent([invite, invite], at: invite.start))
        XCTAssertNil(MeetingCalendar.imminent([invite], at: invite.end))
        XCTAssertNil(MeetingCalendar.imminent([invite], at: invite.start.addingTimeInterval(-601)))
    }

    @MainActor func testAutofillSurvivesChangesButRespectsTitleOverride() async throws {
        let files = try meetingFiles()
        let model = MeetingModel(files: files)
        await model.open(registerQuit: false)
        var invite = MeetingInvite(id: "meeting", title: "Recruiter interview", start: Date(), end: Date().addingTimeInterval(600))
        model.select(invite, manually: false)
        XCTAssertEqual(model.library.draft.title, "Recruiter interview")
        XCTAssertEqual(model.coach.prep, .hr)
        await model.library.flush()
        XCTAssertEqual(try files.read("draft.json", fallback: MeetingDraft()).title, "")
        invite.title = "Technical review"
        model.select(invite, manually: false)
        XCTAssertEqual(model.library.draft.title, "Technical review")
        model.library.draft.edited = true
        model.library.draft.title = "Custom"
        model.select(nil)
        XCTAssertEqual(model.library.draft.title, "Custom")
        await model.library.flush()
    }
}
