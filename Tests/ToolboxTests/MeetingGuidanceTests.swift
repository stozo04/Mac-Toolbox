import XCTest
@testable import Toolbox

@MainActor
final class MeetingGuidanceTests: MeetingCoachingTestCase {
    func testNewestDirectedQuestionCanReclaimAnObsoleteHTTPStream() async throws {
        let model = try await meeting()
        let block = Locked(true)
        defer { block.set(false) }
        let latest = "What would you do next?"
        requests.respond = { [answer] input in
            if input.question == latest { return "IDEA|" + answer }
            try await waitUntil("superseded request") { !block.value }
            return "SKIP|"
        }
        speak("The disk was full.", at: 2, mic: true)
        try await waitUntil("first request") { self.requests.active == 1 }
        speak(question, at: 6)
        try await waitUntil("priority request") { self.requests.active == 2 }
        speak(latest, at: 9, speaker: 2)
        try await waitUntil(timeout: .seconds(1), "newest answer while old requests are stalled") { model.coach.pin?.offset == 9 }
        XCTAssertEqual(requests.peak, 2)
        XCTAssertEqual(requests.sent.last?.question, latest)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        XCTAssertEqual(model.coach.online?.text, answer)
    }

    func testCompletedHandoffWhileAwaitingAnAnswerDoesNotResurrectIt() async throws {
        let model = try await meeting()
        let reply = Locked(false)
        requests.respond = { [answer, question] input in
            if input.question != question { return "SKIP|" }
            try await waitUntil("answer to closed exchange") { reply.value }
            return "IDEA|" + answer
        }
        speak(question, at: 1, end: 2)
        try await waitUntil("question left") { self.requests.active == 1 }
        speak("I would check a set of labeled results.", at: 3, end: 5, mic: true)
        speak("Thanks for sharing.", at: 6, end: 7)
        try await waitUntil("handoff recorded") { model.library.record?.segments.count == 3 }
        reply.set(true)
        try await waitUntil("response drained") { self.requests.active == 0 }
        XCTAssertNotEqual(model.coach.pin?.visible, true)
        XCTAssertNil(model.performance.stats[.opening])
    }

    func testReportedSpeechInAQuestionAndLaterCorrectionCanBothReachTheModel() async throws {
        let model = try await meeting()
        let quoted = "They said the rollout moved to Friday. What does that change for us?"
        let corrected = "She said the new date is Monday."
        speak(quoted, at: 2)
        speak(corrected, at: 9, speaker: 2)
        try await waitUntil("two attributed reports") { model.library.record?.segments.count == 2 }
        speak("How does that affect testing?", at: 15)
        try await waitUntil("later question") { self.requests.sent.last?.question == "How does that affect testing?" }
        XCTAssertEqual(requests.sent.last?.recent.compactMap { $0["text"] }, [quoted, corrected])
    }

    func testRawEchoesAreNotAttributedToTheListenerAfterFilteringOrDelayedSpeech() async throws {
        let model = try await meeting()
        model.library.settings.requireName = true
        model.library.settings.name = "Robin"
        let other = "I led the database migration."
        let later = "I handled the service transition."
        let actual = "I tested the rollback."
        let request = "Robin, what happened next?"
        speak(other, at: 3)
        speak(other, at: 3.1, mic: true)
        speak(later, at: 6.1, mic: true)
        speak(actual, at: 9, mic: true)
        speak(later, at: 6)
        speak(request, at: 14, speaker: 2)
        try await waitUntil("question after echoes") { self.requests.sent.last?.question == request }
        let input = try XCTUnwrap(requests.sent.last)
        XCTAssertEqual(input.recent.filter { $0["speaker"] == "You" }.compactMap { $0["text"] }, [actual])
        XCTAssertEqual(input.recent.filter { $0["speaker"] == "Speaker 1" }.compactMap { $0["text"] }, [other, later])
        XCTAssertFalse(requests.sent.contains { $0.speaker == "You" && $0.question == other })
        XCTAssertEqual(model.library.record?.segments.count, 6)
    }

    func testEchoComparesSpeechBeforeDroppingTheGreeting() async throws {
        let model = try await meeting()
        let spoken = "Hello! How would you evaluate retrieval?"
        speak(spoken, at: 1)
        speak(spoken, at: 1.1, mic: true)
        speak("What about latency?", at: 9)
        try await waitUntil("follow-up") { self.requests.sent.last?.question == "What about latency?" }
        let recent = try XCTUnwrap(requests.sent.last).recent
        XCTAssertEqual(recent.compactMap { $0["speaker"] }, ["Speaker 1"])
        XCTAssertFalse(requests.sent.contains { $0.speaker == "You" })
    }

    func testSameKindOfCorrectionCanChangeWhenTheUserAddsAQualifier() async throws {
        let model = try await meeting()
        let first = "Precision describes the share of returned documents that are relevant."
        let next = "Recall describes the share of relevant documents that were returned."
        let initial = "Precision is the fraction of all relevant documents returned"
        requests.respond = { input in "CORRECT:IDEA|" + (input.draft ? first : next) }
        speak(initial, at: 1, mic: true, draft: true)
        speak(initial + " so", at: 1, mic: true, draft: true)
        try await waitUntil("initial correction") { model.coach.cue?.text == first }
        let id = try XCTUnwrap(model.coach.cue?.id)
        speak(initial + " so recall uses the returned count as denominator.", at: 1, mic: true)
        try await waitUntil("final wording assessed") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(model.coach.cue?.text, next)
        XCTAssertEqual(model.coach.cue?.id, id, "Replace an evolving cue in place")
        model.coach.live?.guidance.dismissCue(id)
        XCTAssertNil(model.coach.cue)
    }

    func testExplicitHandoffWithdrawsOnlyTheOutstandingQuestion() async throws {
        let model = try await meeting()
        let release = Locked(false)
        defer { release.set(true) }
        requests.stream = { [answer] _, update in
            await update("IDEA|" + answer)
            try await waitUntil("let the partial end") { release.value }
            await update("IDEA|" + answer + " Check the labels.")
            return 2
        }
        speak(question, at: 1)
        try await waitUntil("partial answer is readable") { model.coach.online?.pending == true }
        speak("Never mind. Let someone else answer.", at: 7)
        try await waitUntil("redirect visible in the transcript") { model.library.record?.segments.count == 2 }
        release.set(true)
        try await waitUntil("obsolete stream finished") { self.requests.active == 0 }
        XCTAssertNil(model.coach.pin)
        XCTAssertNil(model.coach.online)
        XCTAssertEqual(requests.sent.map(\.question), [question])
    }

    func testLegacyAppleCutKeepsItsContinuationAcrossOutOfOrderCallbacks() async throws {
        let model = try await meeting()
        let first = UUID(), second = UUID()
        var segments = MeetingAppleSegments()
        segments.start(first)
        segments.cut(first, frame: 2_250, quiet: 0)
        XCTAssertNil(segments.activity(quiet: 0))
        segments.start(second)
        let suffix = MeetingUtterance(track: .system, text: "without using the generated answer?", final: true, offset: 45, endOffset: 48)
        XCTAssertTrue(segments.finish(second, track: .system, result: suffix).isEmpty)
        let start = MeetingUtterance(track: .system, text: "How would you evaluate retrieval", final: true, offset: 0, endOffset: 44)
        let signals = segments.finish(first, track: .system, result: start)
        XCTAssertEqual(signals.count, 3)
        requests.respond = { [answer] _ in "IDEA|" + answer }
        for signal in signals { feed.continuation.yield(signal) }
        try await waitUntil("only the complete Apple question") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.question), [start.text + " " + suffix.text])
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertEqual(model.library.record?.segments.map(\.offset), [0, 45])
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testLegacyAppleQuietAfterTheFinalDoesNotRequireAnotherFinal() async throws {
        let model = try await meeting()
        requests.respond = { [answer] _ in "IDEA|" + answer }
        var segments = MeetingAppleSegments()
        let id = UUID()
        segments.start(id)
        segments.cut(id, frame: 2_250, quiet: 10)
        let value = MeetingUtterance(track: .system, text: question, final: true, offset: 0)
        for signal in segments.finish(id, track: .system, result: value) { feed.continuation.yield(signal) }
        XCTAssertNil(segments.activity(quiet: 11))
        let activity = try XCTUnwrap(segments.activity(quiet: MeetingAppleSegments.quietFrames))
        XCTAssertEqual(activity, .quiet)
        feed.continuation.yield(.speech(.system, activity))
        try await waitUntil("explicit quiet settled Apple speech") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.question), [question])
    }
}
