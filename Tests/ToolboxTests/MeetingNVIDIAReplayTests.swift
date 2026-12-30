import XCTest
@testable import Toolbox

/// Opt-in hardware regression. The app's actual speech bridge and all three
/// verified NVIDIA weights run locally. Only the ChatGPT transport is a fixture.
@MainActor
final class MeetingNVIDIAReplayTests: MeetingCoachingTestCase {
    func testSyntheticAudioThroughThePackagedRecognizerAndVisibleAnswer() async throws {
        guard let directory = ProcessInfo.processInfo.environment["MEETING_NVIDIA_MODELS"] else {
            throw XCTSkip("Requires the packaged debug app and local speech models. See features/Meeting/README.md.")
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = try XCTUnwrap(Bundle(url: root.appendingPathComponent(".build/interactive/Toolbox.app")))
        let bridge = try XCTUnwrap(MeetingNVIDIABridge.bundled(in: app))
        let audio = try await fixtureAudio()
        let engine = try MeetingNVIDIA(folder: URL(fileURLWithPath: directory), speakers: true, bridge: bridge)
        let model = try await meeting()
        let expected = MeetingTopic.normalized(MeetingFixture.technicalQuestion)
        requests.respond = { [answer] input in
            MeetingTopic.normalized(input.utterance) == expected ? "IDEA|" + answer : "SKIP|"
        }

        // Accelerate the replay while preserving timestamps and speech order.
        let origin = MeetingMetrics.now
        var finals = [MeetingUtterance]()
        var attributedDraft = false
        var detectedStart = false
        var firstWord = true
        for frame in 0..<(audio.count / 320) {
            let index = frame * 320
            let chunk = MeetingAudioFrame(source: .system, samples: Array(audio[index..<(index + 320)]), end: origin + Double((frame + 1) * 20), number: frame + 1)
            guard let signal = try await engine.consume(chunk, started: origin) else { continue }
            if case .speech(.system, .continuing) = signal, finals.isEmpty { detectedStart = true }
            if case .text(var turn) = signal {
                if firstWord {
                    XCTAssertTrue(detectedStart, "Speech onset must precede the first decoded word")
                    firstWord = false
                }
                if let end = turn.speechEnd { turn.speechEnd = start + (end - origin) }
                if turn.final { finals.append(turn) }
                else if !turn.preview && turn.speaker == 1 && turn.text.split(separator: " ").count >= 8 {
                    attributedDraft = true
                }
                feed.continuation.yield(.text(turn))
            } else { feed.continuation.yield(signal) }
        }
        XCTAssertTrue(attributedDraft, "Check the live speaker before sending a stable draft, even without a pause")
        XCTAssertEqual(finals.map(\.forced), [true, false])
        XCTAssertEqual(finals.map(\.speaker), [1, 1])
        XCTAssertEqual(finals.map { MeetingTopic.normalized($0.text) }, [expected, "yeah"])
        try await waitUntil("both final rows and one answer") {
            model.library.record?.segments.last?.final == true && model.library.record?.segments.count == 2 && model.coach.online?.pending == false
        }
        XCTAssertEqual(model.library.record?.segments.map(\.text), finals.map(\.text))
        XCTAssertEqual(model.library.record?.segments.map(\.offset), finals.map(\.offset))
        let inputs = requests.sent.map { MeetingTopic.normalized($0.utterance) }
        XCTAssertEqual(inputs.filter { $0 == expected }.count, 1)
        XCTAssertFalse(inputs.contains("yeah"))
        XCTAssertEqual(model.coach.pin?.visible, true)
        XCTAssertEqual(model.coach.pin?.question, finals.first?.text)
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    private func sharedEngine() async throws -> MeetingNVIDIA {
        guard let directory = ProcessInfo.processInfo.environment["MEETING_NVIDIA_MODELS"] else {
            throw XCTSkip("Requires the packaged debug app and local speech models. See features/Meeting/README.md.")
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = try XCTUnwrap(Bundle(url: root.appendingPathComponent(".build/interactive/Toolbox.app")))
        let bridge = try XCTUnwrap(MeetingNVIDIABridge.bundled(in: app))
        return try await MeetingWarmup().take(folder: URL(fileURLWithPath: directory), speakers: true, remote: false, bridge: bridge)
    }

    func testSharedMicrophonePreservesBothVoicesAcrossARapidReply() async throws {
        let engine = try await sharedEngine()
        let model = try await meeting { $0.library.settings.system = false }
        let question = "Two customers try to buy the last seat at the same time. How would you prevent a double sale?"
        let reply = "I would use an atomic conditional update in the database so only one customer can hold the seat. The hold expires if the buyer leaves."
        let texts = ["Good morning and thanks for joining the call.", "Thanks for inviting me.", question, reply]
        let audio = try await sharedAudio(texts)
        requests.respond = { input in
            MeetingTopic.normalized(input.utterance) == MeetingTopic.normalized(question) ? "IDEA|Reserve the seat in one atomic update." : "SKIP|"
        }
        let origin = MeetingMetrics.now
        var finals = [MeetingUtterance]()
        for index in stride(from: 0, through: audio.count - 320, by: 320) {
            let frame = MeetingAudioFrame(source: .microphone, samples: Array(audio[index..<(index + 320)]),
                                          end: origin + Double(index / 16 + 20), number: index / 320 + 1)
            guard let signal = try await engine.consume(frame, started: origin) else { continue }
            if case .text(var turn) = signal {
                if let end = turn.speechEnd { turn.speechEnd = start + (end - origin) }
                if turn.final { finals.append(turn) }
                feed.continuation.yield(.text(turn))
            } else { feed.continuation.yield(signal) }
        }
        XCTAssertEqual(finals.map { MeetingTopic.normalized($0.text) }, texts.map { MeetingTopic.normalized($0) })
        XCTAssertEqual(finals.map(\.speaker), [1, 2, 1, 2])
        XCTAssertFalse(finals.contains { $0.overlap || $0.forced || $0.track != .microphone })
        let prompt = try finals.element(at: 2)
        let answer = try finals.element(at: 3)
        XCTAssertLessThan(try XCTUnwrap(prompt.speechEnd), start + answer.offset * 1_000)
        try await waitUntil("separate question and reply") { model.library.record?.segments.filter(\.final).count == 4 && model.coach.online?.pending == false }
        let record = try XCTUnwrap(model.library.record)
        XCTAssertEqual(record.segments.map(\.text), finals.map(\.text))
        XCTAssertNotEqual(record.name(for: try record.segments.element(at: 2)), record.name(for: try record.segments.element(at: 3)))
        XCTAssertEqual(model.coach.pin?.question, prompt.text)
        XCTAssertFalse(requests.sent.contains { $0.speaker == "You" || ($0.utterance.contains("double sale") && $0.utterance.contains("conditional update")) })
    }

    func testSharedMicrophoneDoesNotGiveAShortReplyToTheLongerSpeaker() async throws {
        let engine = try await sharedEngine()
        let lines = ["Good morning and thanks for joining the call.", "Thanks for inviting me.",
                     "It's opening night. After a release, checkout failures spike. How would you protect sales and keep the business informed?",
                     "I would stop the rollout."]
        let audio = try await sharedAudio(lines, handoff: 640)
        let turns = try await transcribe(engine, audio)
        let finals = turns.filter(\.final)
        XCTAssertEqual(finals.map(\.speaker), [1, 2, 1, 2])
        XCTAssertEqual(MeetingTopic.normalized(try XCTUnwrap(finals.last).text), "i would stop the rollout")
        XCTAssertFalse(turns.contains { !$0.overlap && $0.text.contains("sales") && $0.text.contains("rollout") })
    }

    func testStoppingAtTheEndOfAShortReplyDrainsBothSides() async throws {
        let engine = try await sharedEngine()
        let lines = ["Good morning and thanks for joining the call.", "Thanks for inviting me.",
                     "I would like to start with our deployment. Is the latest release already in production?", "No."]
        let audio = try await sharedAudio(lines, handoff: 3_200, tail: 0, lastRate: 320)
        let turns = try await transcribe(engine, audio)
        let finals = turns.filter(\.final)
        XCTAssertEqual(finals.map(\.speaker), [1, 2, 1, 2])
        XCTAssertTrue(try finals.element(at: 2).text.lowercased().contains("production"))
        XCTAssertEqual(MeetingTopic.normalized(try XCTUnwrap(finals.last).text), "no")
    }

    private let exchange = [
        "Hi Robin. Good morning, and thanks for making the time today.", "Of course. Thanks for inviting me.",
        "To start, could you briefly describe the product you worked on and your personal role?",
        "I worked on a ticket exchange for local festivals. I built the checkout service and a seat map. A separate team handled payments."
    ]

    func testImmediateReplyWithoutSilenceDoesNotMergeTwoDistinctVoices() async throws {
        let engine = try await sharedEngine()
        let audio = try await sharedAudio(exchange, handoff: 0)
        let finals = try await transcribe(engine, audio).filter(\.final)
        XCTAssertEqual(finals.map(\.speaker), [1, 2, 1, 2])
        XCTAssertEqual(finals.map { MeetingTopic.normalized($0.text) }, exchange.map { MeetingTopic.normalized($0) })
    }

    func testOverlapAcrossTheLimitDoesNotHideTheSameSpeakersNextSentence() async throws {
        let engine = try await sharedEngine()
        var audio = try await sharedAudio(Array(exchange.prefix(2)))
        let lead = try await spokenLine(MeetingFixture.technicalQuestion, voice: "Daniel")
        let question = try await spokenLine(try exchange.element(at: 2), voice: "Daniel")
        let answer = try await spokenLine("I worked on a ticket exchange for local festivals.", voice: "Samantha")
        let next = "I built the checkout service and a seat map."
        // With 220 ms of pre-roll, the cut lands 23.78 s into speech.
        // Overlap that point, then leave a 300 ms pause before resuming.
        let overlap = 640
        let length = 23_800 * 16 - question.count
        XCTAssertGreaterThanOrEqual(lead.count, length)
        audio.append(contentsOf: lead.prefix(length))
        audio.append(contentsOf: question)
        for (index, value) in answer.prefix(overlap).enumerated() { audio[audio.count - overlap + index] += value }
        audio.append(contentsOf: answer.dropFirst(overlap))
        audio.append(contentsOf: repeatElement(0, count: 4_800))
        audio.append(contentsOf: try await spokenLine(next, voice: "Samantha"))

        let finals = try await transcribe(engine, audio).filter(\.final)
        let cut = try finals.element(at: 2)
        let continuation = try finals.element(at: 3)
        XCTAssertTrue(cut.forced && cut.overlap && cut.speaker == nil)
        XCTAssertTrue(continuation.overlap && continuation.speaker == nil)
        let clear = try XCTUnwrap(finals.last)
        XCTAssertFalse(clear.overlap)
        XCTAssertEqual(clear.speaker, 2)
        XCTAssertEqual(MeetingTopic.normalized(clear.text), MeetingTopic.normalized(next))
    }

    func testOverlappingSpeechDoesNotHideTheNextClearQuestion() async throws {
        let engine = try await sharedEngine()
        let question = "Now the buyer's payment request times out. What would you do before retrying and why?"
        let audio = try await sharedAudio(exchange + [question], handoff: -8_960, nextGap: 4_800)
        let finals = try await transcribe(engine, audio).filter(\.final)
        XCTAssertTrue(finals.contains { $0.overlap && $0.speaker == nil })
        let last = try XCTUnwrap(finals.last)
        XCTAssertEqual(last.speaker, 1)
        XCTAssertFalse(last.overlap)
        XCTAssertEqual(MeetingTopic.normalized(last.text), MeetingTopic.normalized(question))
    }

    func testOpeningSyllableBeforeAHesitationBelongsToTheNewVoice() async throws {
        try await checkHesitation(gap: 3_840)
    }

    func testHesitationWithinOneSpeakerFrameOfTheQuestionDoesNotMoveTheFirstSyllable() async throws {
        try await checkHesitation(gap: 960)
    }

    func testExactlyOneHundredMillisecondsOfSpeakerEvidenceCountsAtATouchingBoundary() async throws {
        try await checkHesitation(gap: 0)
    }

    func testAnInterviewersLastSyllableAfterABriefPauseStaysWithTheQuestion() async throws {
        try await checkHesitation(gap: 1_920, pauseBeforeEnding: true)
    }

    private func checkHesitation(gap: Int, pauseBeforeEnding: Bool = false) async throws {
        let engine = try await sharedEngine()
        let lines = ["Hi Robin. Good morning, and thanks for making the time today.", "Of course. Thanks for inviting me.",
                     "It's opening night. After a release, checkout failures spike. How would you protect sales and keep the business informed?",
                     "I would stop the rollout, revert to the last good release, and confirm purchases are succeeding again. That's everything I'd do."]
        var replySample: Int?
        let audio = try await sharedAudio(lines, handoff: gap, hesitate: !pauseBeforeEnding, pauseBeforeEnding: pauseBeforeEnding) { replySample = $0 }
        let origin = MeetingMetrics.now
        let finals = try await transcribe(engine, audio, origin: origin, jitter: 5).filter(\.final)
        XCTAssertEqual(finals.map(\.speaker), [1, 2, 1, 2])
        let question = try finals.element(at: 2)
        let firstSample = Double(try XCTUnwrap(replySample))
        let audioEnd = try XCTUnwrap(question.endOffset)
        XCTAssertEqual(try XCTUnwrap(question.speechEnd) - origin, audioEnd * 1_000 + 5, accuracy: 0.001)
        XCTAssertEqual(audioEnd, (firstSample - Double(gap)) / 16_000, accuracy: 0.020)
        XCTAssertLessThanOrEqual(audioEnd, firstSample / 16_000)
        XCTAssertLessThanOrEqual(try XCTUnwrap(finals.last).offset, firstSample / 16_000)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(finals.last).offset, audioEnd)
        XCTAssertTrue(MeetingTopic.normalized(try finals.element(at: 2).text).hasSuffix("business informed"))
        XCTAssertTrue(MeetingTopic.normalized(try XCTUnwrap(finals.last).text).hasPrefix("i would stop"))
    }

    private func transcribe(_ engine: MeetingNVIDIA, _ audio: [Float], origin: Double = MeetingMetrics.now, jitter: Double = 0) async throws -> [MeetingUtterance] {
        var turns = [MeetingUtterance]()
        for index in stride(from: 0, through: audio.count - 320, by: 320) {
            let frame = MeetingAudioFrame(source: .microphone, samples: Array(audio[index..<(index + 320)]),
                                          end: origin + Double(index / 16 + 20) + (index == 0 ? 0 : jitter), number: index / 320 + 1)
            if case .text(let turn) = try await engine.consume(frame, started: origin) { turns.append(turn) }
        }
        turns.append(contentsOf: try await engine.drain())
        return turns
    }

    private func spokenLine(_ line: String, voice: String, rate: Int = 166) async throws -> ArraySlice<Float> {
        let scratch = try meetingFiles().root
        let ffmpeg = try XCTUnwrap(MediaTools.ffmpeg())
        let speech = scratch.appendingPathComponent("voice.aiff")
        let raw = scratch.appendingPathComponent("voice.f32")
        let synth = try await Shell.run("/usr/bin/say", ["-v", voice, "-r", String(rate), "-o", speech.path, line], timeout: .quick)
        guard synth.succeeded else { throw MeetingFailure("Could not synthesize the two local English test voices.") }
        let convert = try await Shell.run(ffmpeg.path, ["-nostdin", "-v", "error", "-i", speech.path, "-ac", "1", "-ar", "16000", "-f", "f32le", raw.path], timeout: .quick)
        XCTAssertTrue(convert.succeeded)
        var clip = try Data(contentsOf: raw).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        clip.append(contentsOf: repeatElement(0, count: 320 - clip.count % 320))
        let speechFrames = stride(from: 0, to: clip.count, by: 320).filter { offset in
            clip[offset..<(offset + 320)].reduce(Float.zero) { $0 + $1 * $1 } > 0.001
        }
        let first = try XCTUnwrap(speechFrames.first)
        let last = try XCTUnwrap(speechFrames.last)
        return clip[first..<(last + 320)]
    }

    private func sharedAudio(_ lines: [String], handoff: Int = 4_480, tail: Int = 16_000, lastRate: Int = 166,
                             nextGap: Int = 16_000, hesitate: Bool = false, pauseBeforeEnding: Bool = false, onReply: ((Int) -> Void)? = nil) async throws -> [Float] {
        var audio = [Float](repeating: 0, count: 38_400)
        for (i, line) in lines.enumerated() {
            let voice = i.isMultiple(of: 2) ? "Daniel" : "Samantha"
            let rate = i == lines.count - 1 ? lastRate : 166
            var spoken = try await spokenLine(line, voice: voice, rate: rate)
            if i == 3, handoff < 0 {
                let overlap = min(audio.count, spoken.count, -handoff)
                for (index, value) in spoken.prefix(overlap).enumerated() { audio[audio.count - overlap + index] += value }
                spoken = spoken.dropFirst(overlap)
            }
            if i == 2, pauseBeforeEnding {
                audio.append(contentsOf: spoken.dropLast(1_280))
                audio.append(contentsOf: repeatElement(0, count: 320))
                spoken = spoken.suffix(1_280)
            }
            if i == 3 { onReply?(audio.count) }
            if i == 3, hesitate {
                audio.append(contentsOf: spoken.prefix(1_280))
                audio.append(contentsOf: repeatElement(0, count: 3_520))
                spoken = spoken.dropFirst(1_280)
            }
            audio.append(contentsOf: spoken)
            let gap = i == 2 ? handoff : (i == lines.count - 1 ? tail : (i == 3 ? nextGap : 16_000))
            audio.append(contentsOf: repeatElement(0, count: max(0, gap)))
        }
        return audio
    }

    private func fixtureAudio() async throws -> [Float] {
        let scratch = try meetingFiles().root
        let ffmpeg = try XCTUnwrap(MediaTools.ffmpeg())
        var samples = [Float](repeating: 0, count: 32_000)
        for (index, phrase) in [MeetingFixture.technicalQuestion, "Yeah."].enumerated() {
            let speech = scratch.appendingPathComponent("\(index).aiff")
            let raw = scratch.appendingPathComponent("\(index).f32")
            let synth = try await Shell.run("/usr/bin/say", ["-v", "Samantha", "-r", "165", "-o", speech.path, phrase], timeout: .quick)
            guard synth.succeeded else { throw MeetingFailure("Could not synthesize the fixture with the local English Samantha voice.") }
            let convert = try await Shell.run(ffmpeg.path, ["-nostdin", "-v", "error", "-i", speech.path, "-ac", "1", "-ar", "16000", "-f", "f32le", raw.path], timeout: .quick)
            XCTAssertTrue(convert.succeeded)
            let data = try Data(contentsOf: raw)
            samples.append(contentsOf: data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) })
            samples.append(contentsOf: repeatElement(0, count: 16_000))
        }
        return samples
    }

    func testQuestionQuietTimeDoesNotIncludeNextSpeaker() async throws {
        let engine = try await sharedEngine()
        var replySample: Int?
        let audio = try await sharedAudio(exchange, handoff: 0) { replySample = $0 }
        let origin = MeetingMetrics.now
        let finals = try await transcribe(engine, audio, origin: origin).filter(\.final)
        XCTAssertEqual(finals.map(\.speaker), [1, 2, 1, 2])
        let question = try finals.element(at: 2)
        let end = try XCTUnwrap(question.endOffset) * 1_000
        let reply = Double(try XCTUnwrap(replySample)) / 16
        let gap = reply - end
        let quiet = try XCTUnwrap(question.quietMS)
        XCTAssertEqual(try XCTUnwrap(question.speechEnd) - origin, end, accuracy: 1)
        XCTAssertEqual(end, reply, accuracy: 20)
        XCTAssertLessThanOrEqual(Double(quiet), max(0, gap) + 20)
    }
}
