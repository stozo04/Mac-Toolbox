import XCTest
@testable import Toolbox

/// Drive real review, transcript, decision, parsing, pin and cue paths on a synthetic clock.
@MainActor
final class MeetingContinuousTests: XCTestCase {
    private final class Requests {
        struct Input: Decodable {
            let question: String
            let speaker: String
            let draft: Bool
            let recent: [[String: String]]
        }
        var sent = [Input]()
        var prefixes = [String]()
        var respond: (Input) async throws -> String = { _ in "SKIP|" }

        func send(_ request: URLRequest, update: @Sendable (String) async -> Void) async throws -> Int {
            let body = try XCTUnwrap(request.httpBody)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let input = try XCTUnwrap(json["input"] as? [[String: String]])
            prefixes.append(try XCTUnwrap(input.first?["content"]))
            let message = try XCTUnwrap(input.last?["content"])
            if message.contains(#""task":"prepare""#) { await update("READY"); return 1 }
            let turn = try JSONDecoder().decode(Input.self, from: Data(message.utf8))
            sent.append(turn)
            await update(try await respond(turn))
            return 1
        }
    }

    private let feed = MeetingFixture.Feed.makeStream()
    private let requests = Requests()
    private let answer = "Use labeled queries and check ranking separately."
    private let question = "How would you evaluate retrieval?"
    private let start = MeetingMetrics.now - 60_000

    private func meeting(both: Bool = true, approve: Bool = true) async throws -> MeetingModel {
        let files = try meetingFiles()
        let plan = MeetingPlanFixture()
        try plan.save(plan.first)
        try files.store([plan.first], in: "accounts.json")
        var services = plan.services
        services.stream = { [requests] request, _, update in try await requests.send(request, update: update) }
        let model = MeetingModel(files: files, planServices: services) { [feed] _, _, _, _, _, output in MeetingFixture(feed, output: output) }
        await model.open(registerQuit: false)
        try await waitUntil("online fixture") { model.login == nil }
        model.library.settings.system = true
        model.library.settings.microphone = both
        model.beginSetup()
        model.chooseAssistant(approve)
        if approve {
            model.shareSources = false
            model.confirmAssistant()
        } else { model.startTranscript() }
        feed.continuation.yield(.ready(start))
        try await waitUntil("audio and review") { model.phase == .live && (!approve || model.coach.live?.status == .ready) }
        addTeardownBlock { @MainActor in
            model.stop()
            try await waitUntil("closed fixture") { !model.running }
        }
        return model
    }

    private func speak(_ text: String, at offset: Double, end: Double? = nil, cut: Bool = false, mic: Bool = false,
                       speaker: Int? = 1, overlap: Bool = false, draft: Bool = false, revised: Bool = false) {
        feed.continuation.yield(.text(.init(track: mic ? .microphone : .system, text: text, final: !draft, offset: offset,
            speaker: mic ? nil : speaker, overlap: overlap, forced: cut, quietMS: cut ? 0 : nil, endOffset: end, revisesStart: revised)))
    }

    func testOrdinaryAppleRevisedTimeNVIDIABeforeCutAndNoLaterFinal() async throws {
        let model = try await meeting()
        requests.respond = { [answer] _ in "IDEA|" + answer }
        speak("How would you", at: 1.2, speaker: nil, draft: true, revised: true)
        speak(question, at: 1, end: 3, speaker: nil, revised: true)
        try await waitUntil("Apple answer") { model.coach.online?.pending == false }
        speak(question, at: 5, end: 28.35)
        try await waitUntil("normal NVIDIA answer") { model.coach.pin?.offset == 5 }
        speak(question, at: 30, end: 54, cut: true)
        try await waitUntil("cut without a later final") { model.coach.pin?.offset == 30 }
        XCTAssertEqual(requests.sent.map(\.question), Array(repeating: question, count: 3))
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 3)
        XCTAssertEqual(model.library.record?.segments.map(\.offset), [1.2, 5, 30])
        XCTAssertEqual(model.library.record?.segments.map(\.speaker), [nil, 1, 1])
    }

    func testMultipleCutsPreserveEveryQualifierAndOriginalSegments() async throws {
        let model = try await meeting()
        let parts = ["How would you evaluate retrieval", "for multilingual documents", "without using the generated answer?"]
        requests.respond = { [answer] _ in "IDEA|" + answer }
        speak(try XCTUnwrap(parts.first), at: 1, end: 25, cut: true)
        feed.continuation.yield(.speech(.system, .continuing))
        try await waitUntil("first cut") { model.library.record?.segments.count == 1 }
        try await pause(for: .milliseconds(680), because: "Decoder activity must hold the turn past the quiet backstop.")
        XCTAssertTrue(requests.sent.isEmpty)
        speak(try parts.element(at: 1), at: 25, end: 49, cut: true)
        speak("without using", at: 49, draft: true)
        speak(try XCTUnwrap(parts.last), at: 49, end: 53)
        try await waitUntil("one complete answer") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.question), [parts.joined(separator: " ")])
        XCTAssertEqual(model.coach.pin?.id, model.library.record?.segments.first?.id)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        XCTAssertEqual(model.library.record?.segments.map(\.text), parts)
        XCTAssertEqual(model.library.record?.segments.map(\.offset), [1, 25, 49])
    }

    func testStatementStaysSilentAndSpeakerSwitchDoesNotStitch() async throws {
        let model = try await meeting()
        speak("The document index", at: 1, end: 25, cut: true)
        speak("was refreshed yesterday.", at: 25)
        try await waitUntil("statement considered") { self.requests.sent.count == 1 }
        XCTAssertEqual(requests.sent.first?.question, "The document index was refreshed yesterday.")
        XCTAssertNil(model.coach.pin)
        XCTAssertNil(model.coach.cue)
        speak("The next topic is search.", at: 36, end: 60, cut: true)
        speak(question, at: 60, speaker: 2)
        try await waitUntil("second speaker considered") { self.requests.sent.last?.question == self.question }
        let input = try XCTUnwrap(requests.sent.last)
        XCTAssertEqual(input.speaker, "Speaker 2")
        XCTAssertTrue(input.recent.contains { $0["speaker"] == "Speaker 1" && $0["text"]?.contains("topic is search") == true })
        XCTAssertEqual(model.library.record?.segments.map(\.speaker), [1, 1, 1, 2])
    }

    func testStableMicrophoneCorrectionKeepsPinAndNeverBecomesEvidence() async throws {
        let model = try await meeting()
        let cue = "Precision measures relevance among returned items. Recall measures coverage."
        requests.respond = { [answer] turn in turn.speaker == "You" ? "CORRECT:IDEA|" + cue : "IDEA|" + answer }
        speak(question, at: 1)
        try await waitUntil("pinned answer") { model.coach.online?.pending == false }
        let pin = try XCTUnwrap(model.coach.pin)
        let phrase = "Precision and recall always mean exactly the same thing"
        speak(phrase, at: 5, mic: true, draft: true)
        speak(phrase + " for ranked results", at: 5, mic: true, draft: true)
        try await waitUntil("coaching while speaking") { model.coach.cue?.text == cue }
        XCTAssertEqual(model.coach.pin?.id, pin.id)
        XCTAssertEqual(model.coach.pin?.visible, true)
        XCTAssertEqual(model.library.record?.segments.last?.final, false)
        XCTAssertEqual(requests.sent.last?.draft, true)
        let cueID = try XCTUnwrap(model.coach.cue?.id)
        model.coach.live?.guidance.dismissCue(cueID)
        speak(phrase + " for ranked results", at: 5, end: 29, cut: true, mic: true)
        speak("but I would check labeled data.", at: 29, mic: true)
        try await waitUntil("microphone final considered") { self.requests.sent.last?.question.contains("labeled data") == true }
        XCTAssertNil(model.coach.cue)
        XCTAssertEqual(model.coach.online?.text, answer)
        speak("Why that metric?", at: 36, speaker: 2)
        try await waitUntil("follow-up") { self.requests.sent.last?.question == "Why that metric?" }
        let recent = try XCTUnwrap(requests.sent.last).recent.compactMap { $0["text"] }.joined()
        XCTAssertTrue(recent.contains(phrase))
        XCTAssertFalse(recent.contains(answer))
        XCTAssertFalse(recent.contains(cue))
        XCTAssertFalse(model.library.record?.segments.contains { $0.text.contains(cue) } == true)
    }
}
