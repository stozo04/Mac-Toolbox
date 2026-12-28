import XCTest
@testable import Toolbox

@MainActor
final class MeetingCueTests: MeetingCoachingTestCase {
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

    func testRevisingLaterDraftWordsKeepsTheOriginalCorrectionUntilItIsResolved() async throws {
        let model = try await meeting()
        let evidence = "I think precision is the same as recall"
        let cue = "Precision and recall have different denominators."
        requests.respond = { input in
            if input.utterance == evidence { return "CORRECT:IDEA|" + cue }
            if input.utterance.hasSuffix("my mistake.") { return "SKIP|" }
            return "HOLD|"
        }
        speak(evidence, at: 5, mic: true, draft: true)
        speak(evidence + " and", at: 5, mic: true, draft: true)
        try await waitUntil("first correction") { model.coach.cue?.text == cue }
        let id = try XCTUnwrap(model.coach.cue?.id)
        let expanded = evidence + " and both can be used interchangeably for every search"
        speak(expanded, at: 5, mic: true, draft: true)
        speak(expanded + " evaluation", at: 5, mic: true, draft: true)
        try await waitUntil("ongoing speech considered") { model.performance.stats[.completion]?.count == 2 }
        let request = try XCTUnwrap(requests.sent.last)
        XCTAssertEqual(request.existingCue, "Correction")
        XCTAssertEqual(request.throughWords, 8)
        XCTAssertFalse(request.recent.contains { $0["text"] == cue })
        let revised = evidence + " and both can be reported"
        speak(revised, at: 5, mic: true, draft: true)
        try await waitUntil("suffix revised") { model.library.record?.segments.last?.text == revised }
        XCTAssertEqual(model.coach.cue?.id, id)
        speak(revised + " for the same project.", at: 5, mic: true)
        try await waitUntil("final confirms the cue") { model.performance.stats[.completion]?.count == 3 }
        XCTAssertEqual(model.coach.cue?.id, id)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        speak("Sorry, those are different, my mistake.", at: 17, mic: true)
        try await waitUntil("correction expired") { model.coach.cue == nil }
    }

    func testRevisionOfTheOriginalMistakeRetractsItsCueWithoutWaitingForAnAnswer() async throws {
        let model = try await meeting()
        let evidence = "I think precision is the same as recall"
        requests.respond = { _ in "CORRECT:IDEA|Precision and recall have different denominators." }
        speak(evidence, at: 5, mic: true, draft: true)
        speak(evidence + " and", at: 5, mic: true, draft: true)
        try await waitUntil("first correction") { model.coach.cue != nil }
        let fixed = "I think precision is not the same as recall"
        speak(fixed, at: 5, mic: true, draft: true)
        try await waitUntil("original mistake revised") { model.library.record?.segments.last?.text == fixed }
        XCTAssertNil(model.coach.cue)
        XCTAssertEqual(requests.sent.count, 1)
    }

    func testAcknowledgmentCarriesOnlyPriorActionMetadataAndCannotRepeatADismissedCue() async throws {
        let model = try await meeting()
        let statement = "We can ship Friday."
        let ask = "Who owns rollback if the release fails?"
        requests.respond = { _ in "ASK|" + ask }
        speak(statement, at: 1)
        try await waitUntil("unresolved release risk") { model.coach.cue?.text == ask }
        model.coach.live?.guidance.dismissCue(try XCTUnwrap(model.coach.cue?.id))
        speak("Thanks, that is all.", at: 5)
        try await waitUntil("model considered closing statement") { model.performance.stats[.completion]?.count == 2 }
        let closing = try XCTUnwrap(requests.sent.last)
        XCTAssertEqual(closing.handled, ["D1": "Ask"])
        XCTAssertEqual(closing.recent.compactMap { $0["text"] }, [statement])
        XCTAssertNil(model.coach.cue)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        XCTAssertEqual(model.library.record?.segments.map(\.text), [statement, "Thanks, that is all."])
    }

    func testOngoingTurnDoesNotRewriteAnExistingWrapUpCue() async throws {
        let model = try await meeting()
        let initial = "Cover the rollback plan and finish."
        let revision = "Finish with how to roll back a failed deployment."
        let start = "Monitor error rates and then watch the error rate again"
        requests.respond = { input in "REFOCUS:IDEA|" + (input.draft ? initial : revision) }
        speak(start, at: 4, mic: true, draft: true)
        speak(start + " and", at: 4, mic: true, draft: true)
        try await waitUntil("first wrap up") { model.coach.cue?.text == initial }
        speak(start + " and keep watching that same rate.", at: 4, mic: true)
        try await waitUntil("final considered") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(requests.sent.last?.existingCue, "Wrap up")
        XCTAssertEqual(model.coach.cue?.text, initial)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testNewlyMissedPointCanSupersedeAResolvedWrapUpInTheSameAnswer() async throws {
        let model = try await meeting()
        let initial = "Explain what would trigger a rollback."
        let other = "Name the owner of monitoring."
        let start = "Check each dashboard and keep looking at the error dashboard"
        requests.respond = { input in input.draft ? "REFOCUS:IDEA|" + initial : "REPLACE:IDEA|" + other }
        speak(start, at: 2, mic: true, draft: true)
        speak(start + " while", at: 2, mic: true, draft: true)
        try await waitUntil("first wrap up") { model.coach.cue?.text == initial }
        let id = try XCTUnwrap(model.coach.cue?.id)
        speak(start + " while testing. Roll back if errors spike. That finishes the plan.", at: 2, mic: true)
        try await waitUntil("resolution evaluated") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(model.coach.cue?.id, id)
        XCTAssertEqual(model.coach.cue?.text, other)
    }

    func testWrapUpReplacementRequiresAPreviousVisibleWrapUp() async throws {
        let model = try await meeting()
        requests.respond = { _ in "REPLACE:IDEA|Name the monitoring owner." }
        speak("Check the error rate on the dashboard.", at: 3, mic: true)
        try await waitUntil("unmatched replacement evaluated") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertNil(model.coach.cue)
        XCTAssertNil(model.performance.stats[.opening])
    }
}
