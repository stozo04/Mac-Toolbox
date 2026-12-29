import XCTest
@testable import Toolbox

@MainActor
final class MeetingTalkingPointTests: MeetingCoachingTestCase {
    func testPointsAppearAsWordsArriveAndPreserveTechnicalNamesAndQualifications() {
        let points = MeetingTalkingPoints.display
        XCTAssertEqual(points(""), "")
        XCTAssertEqual(points("Check whether"), "• Check whether")
        XCTAssertEqual(points(".NET 8.0 and C#. Check p95. Verify U.S. latency."),
                       "• .NET 8.0 and C#.\n• Check p95.\n• Verify U.S. latency.")
        XCTAssertEqual(points("Verify .NET compatibility. Run the SQL query"),
                       "• Verify .NET compatibility.\n• Run the SQL query")
        XCTAssertEqual(points("• Confirm scope. • Include edge cases."), "• Confirm scope.\n• Include edge cases.")
        XCTAssertEqual(points("I built checkout. Another team owned payments. We tracked errors. Revenue was never measured."),
                       "• I built checkout.\n• Another team owned payments.\n• We tracked errors. Revenue was never measured.")
    }

    func testWhenTheListenerGetsStuckTheModelCanAddOneHintToTheOriginalAnswer() async throws {
        let prompt = "What would you do if a ticket purchase timed out?"
        let answer = "Check the existing payment. Retry with the original key."
        let hint = "Look up the transaction with the payment provider."
        let reply = "I am not sure how to tell if it went through."
        let model = try await meeting()
        requests.respond = { turn in
            if turn.utterance == prompt { return "IDEA|" + answer }
            return turn.utterance == reply ? "HINT:IDEA|" + hint : "SKIP|"
        }
        speak(prompt, at: 2, end: 5)
        try await waitUntil("first answer") { model.coach.online?.pending == false }
        let original = try XCTUnwrap(model.coach.pin)
        speak(reply, at: 6, end: 9, mic: true)
        try await waitUntil("reply evaluated") { model.performance.stats[.completion]?.count == 2 }
        let message = try XCTUnwrap(requests.sent.last)
        XCTAssertEqual(try XCTUnwrap(message.activeQuestion), message.recent.first?["id"])
        XCTAssertEqual(message.recent.first?["text"], prompt)
        XCTAssertEqual(model.coach.pin?.id, original.id)
        XCTAssertTrue(model.coach.pin?.visible == true)
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertEqual(model.coach.cue?.label, "Next point")
        XCTAssertEqual(model.coach.cue?.text, hint)
        let recovery = "I would query the processor before retrying."
        speak(recovery, at: 11, end: 14, mic: true)
        try await waitUntil("recovered") { model.performance.stats[.completion]?.count == 3 }
        XCTAssertNil(model.coach.cue)
        let speech = try XCTUnwrap(requests.sent.last).recent.compactMap { $0["text"] }
        XCTAssertEqual(speech, [prompt, reply])
        XCTAssertEqual(model.library.record?.segments.map(\.text), [prompt, reply, recovery])
        let snapshot = try XCTUnwrap(MeetingNoteReview(record: XCTUnwrap(model.library.record), destination: nil))
        XCTAssertFalse(snapshot.transcript.contains(hint))
        XCTAssertFalse(snapshot.transcript.contains(answer))
    }

    func testDismissalWhileAReplyIsBeingCheckedDoesNotReopenTheTalkingPoints() async throws {
        let model = try await meeting()
        let stalled = Locked(true)
        defer { stalled.set(false) }
        let question = "How would you troubleshoot a slow query?"
        requests.respond = { input in
            if input.utterance == question { return "IDEA|Compare execution plans. Check the indexes." }
            try await waitUntil("pin dismissed") { !stalled.value }
            return "HINT:IDEA|Check for missing statistics."
        }
        speak(question, at: 1, end: 3)
        try await waitUntil("query pinned") { model.coach.online?.pending == false }
        let pin = try XCTUnwrap(model.coach.pin)
        speak("I'm stuck on what else to check.", at: 4, end: 7, mic: true)
        try await waitUntil("reply under review") { self.requests.sent.count == 2 }
        XCTAssertNotNil(requests.sent.last?.activeQuestion)
        model.coach.dismissPin(pin.id)
        stalled.set(false)
        try await waitUntil("late hint finished") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertNil(model.coach.cue)
        XCTAssertEqual(model.coach.pin?.visible, false)
    }

    func testTheActiveRequestCanOutliveTheRecentWindowButNeverItsDismissal() async throws {
        let model = try await meeting()
        let prompt = "Which failure modes concern the business?"
        requests.respond = { $0.utterance == prompt ? "IDEA|Address customer impact and missed sales." : "SKIP|" }
        speak(prompt, at: 1, end: 3)
        try await waitUntil("pinned answer") { model.coach.online?.pending == false }
        for i in 1...10 {
            speak("Details about replication and partition number \(i).", at: 4 + Double(i) * 3, mic: true)
            try await waitUntil("conversation advances") { model.performance.stats[.completion]?.count == i + 1 }
        }
        let turn = try XCTUnwrap(requests.sent.last)
        let id = try XCTUnwrap(turn.activeQuestion)
        XCTAssertEqual(turn.recent.first { $0["id"] == id }?["text"], prompt)
        XCTAssertEqual(turn.recent.filter { $0["text"] == prompt }.count, 1)
        model.coach.dismissPin(try XCTUnwrap(model.coach.pin?.id))
        speak("Next, consider replication across regions.", at: 38, mic: true)
        try await waitUntil("dismissal checked") { self.requests.sent.count == 12 }
        XCTAssertNil(requests.sent.last?.activeQuestion)
        XCTAssertFalse(try XCTUnwrap(requests.sent.last).recent.contains { $0["text"] == prompt })
    }

    func testHintsRequireACompleteDecisionAndCannotAssertHistoryOrLeakToTheAnswer() {
        let hint = "HINT:IDEA|Describe the communication plan."
        XCTAssertNil(MeetingResponses.live(hint, sources: [], complete: false))
        XCTAssertEqual(MeetingResponses.live(hint, sources: [], complete: true)?.kind.rawValue, "Next point")
        for bad in ["HINT:IDEA|I earned an award.", "HINT:D1|Claim the award.", "HINT:IDEA|State the result.|SKIP",
                    "IDEA|First response. HINT:IDEA", "HINT:IDEA|We saved 40%."] {
            XCTAssertNil(MeetingResponses.live(bad, sources: [], complete: true), bad)
        }
        XCTAssertNil(MeetingResponses.live("IDEA|First response. HIN", sources: [], complete: false))
    }
}
