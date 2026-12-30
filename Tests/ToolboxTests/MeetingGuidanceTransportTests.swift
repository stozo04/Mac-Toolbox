import XCTest
@testable import Toolbox

@MainActor
final class MeetingGuidanceTransportTests: MeetingCoachingTestCase {
    func testHTTPProgressFollowedByDisconnectMustNotReplayIdenticalSpeech() async throws {
        let channel = MeetingSocketFixture([
            #"{"type":"response.completed","response":{"id":"base","status":"completed"}}"#,
            #"{"type":"response.output_text.delta","delta":"SKIP|"}"#,
            #"{"type":"response.completed","response":{"id":"answer","status":"completed"}}"#
        ])
        requests.channel = channel
        requests.stream = { _, update in
            var parser = MeetingStream()
            for event in [
                #"data: {"type":"response.output_item.added","output_index":0,"item":{"type":"message","id":"p","phase":"commentary"}}"#,
                #"data: {"type":"response.output_text.delta","output_index":0,"item_id":"p","delta":"Checking details."}"#
            ] {
                for byte in (event + "\n\n").utf8 where try parser.accept(byte: byte) {
                    await update(parser.text)
                }
            }
            XCTAssertEqual(parser.deltas, 1)
            throw URLError(.networkConnectionLost)
        }
        let model = try await meeting()
        let prefix = "How would you explain the trial to a new teammate"
        speak(prefix, at: 2, draft: true)
        speak(prefix + " in", at: 2, draft: true)
        try await waitUntil("HTTP progress then disconnect") { model.performance.lostPreviews == 1 || model.coach.live == nil }
        XCTAssertEqual(requests.sent.first?.utterance, prefix)
        speak(prefix, at: 2, end: 5)
        try await waitUntil("final delivered") { channel.outgoing.value.count == 2 || model.coach.live == nil }
        // Only the warm-up should have reached the socket.
        XCTAssertEqual(channel.outgoing.value.count, 1)
        XCTAssertNil(model.coach.live)
    }

    func testFallbackUsesTheCorrectedListener() async throws {
        let ready = #"{"type":"response.completed","response":{"id":"base","status":"completed"}}"#
        let expired = #"{"type":"error","error":{"code":"previous_response_not_found"}}"#
        let held = Locked(true)
        defer { held.set(false) }
        let channel = MeetingSocketFixture([ready, expired]) { message in
            if message == expired { try await waitUntil("release previous id") { !held.value } }
        }
        requests.channel = channel
        let model = try await meeting()
        model.invite = .init(id: "panel", title: "Interview", start: .now, end: .now.addingTimeInterval(90), guests: ["Robin", "Jordan"])
        model.library.settings.name = "Alex"
        let prompt = "Alex, how would you deploy?"
        speak(prompt, at: 3, end: 6)
        try await waitUntil("submitted on socket") { channel.outgoing.value.count == 2 }
        model.library.settings.name = "Taylor"
        XCTAssertEqual(model.audience.signal(for: MeetingQuestion.recipient(prompt, name: model.audience.name, others: model.audience.guests)), .unconfirmed)
        held.set(false)
        try await waitUntil("fallback finished") { model.performance.stats[.completion]?.count == 1 || model.coach.live == nil }
        let retry = try XCTUnwrap(requests.sent.last)
        XCTAssertEqual(retry.utterance, prompt)
        XCTAssertEqual(retry.recipient, "unconfirmed")
        XCTAssertEqual(requests.sent.count, 1)
    }

    func testLateContextCannotReplayARequestAfterHiddenSocketProgress() async throws {
        let added = #"{"type":"response.output_item.added","output_index":0,"item":{"type":"message","phase":"commentary"}}"#
        let progress = #"{"type":"response.output_text.delta","output_index":0,"delta":"Checking."}"#
        let final = #"{"type":"response.output_text.delta","output_index":1,"delta":"SKIP|"}"#
        let held = Locked(true)
        defer { held.set(false) }
        let channel = MeetingSocketFixture([
            #"{"type":"response.completed","response":{"id":"base","status":"completed"}}"#, added, progress, final,
            #"{"type":"response.completed","response":{"id":"answer","status":"completed"}}"#
        ]) { message in
            if message == final { try await waitUntil("release the final decision") { !held.value } }
        }
        requests.channel = channel
        let model = try await meeting()
        speak(question, at: 8, end: 10)
        try await waitUntil("hidden progress consumed") { channel.remaining == 1 }
        XCTAssertNil(model.coach.online)
        speak("We are limited to one region.", at: 1, end: 6)
        try await waitUntil("earlier context") { model.library.record?.segments.count == 2 }
        held.set(false)
        try await waitUntil("decision settled") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertTrue(requests.sent.isEmpty)
        XCTAssertEqual(channel.outgoing.value.count, 2)
        XCTAssertNil(model.coach.online)
    }

    func testChangingListenerAfterOutputWithdrawsWithoutResending() async throws {
        let held = Locked(true)
        defer { held.set(false) }
        let model = try await meeting()
        model.invite = .init(id: "panel", title: "Interview", start: .now, end: .now.addingTimeInterval(90), guests: ["Robin", "Jordan"])
        model.library.settings.name = "Alex"
        requests.stream = { [answer] _, update in
            await update("IDEA|" + answer)
            try await waitUntil("listener updated") { !held.value }
            return 1
        }
        speak("Alex, how would you deploy?", at: 3, end: 6)
        try await waitUntil("preview in view") { model.coach.online?.pending == true }
        model.library.settings.name = "Taylor"
        XCTAssertNil(model.coach.pin)
        held.set(false)
        try await waitUntil("stream drained") { self.requests.active == 0 }
        XCTAssertEqual(requests.sent.count, 1)
        XCTAssertNil(model.coach.online)
    }
}
