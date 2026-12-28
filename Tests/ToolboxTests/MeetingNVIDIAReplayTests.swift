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
}
