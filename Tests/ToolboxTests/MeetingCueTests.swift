import XCTest
@testable import Toolbox

@MainActor
final class MeetingCueTests: MeetingCoachingTestCase {
    func testSameKindOfCorrectionCanChangeWhenTheUserAddsAQualifier() async throws {
        let model = try await meeting()
        let first = "Precision describes the share of returned documents that are relevant."
        let next = "Recall describes the share of relevant documents that were returned."
        let initial = "Precision is the fraction of all relevant documents returned"
        requests.respond = { input in
            input.draft ? "CORRECT:IDEA|" + initial + "|" + first : "CORRECT:IDEA|recall uses the returned count as denominator|" + next
        }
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
            if input.utterance == evidence { return "CORRECT:IDEA|" + evidence + "|" + cue }
            if input.utterance.hasSuffix("my mistake.") { return "RESOLVED|" }
            return "SKIP|"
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
        requests.respond = { _ in "CORRECT:IDEA|" + evidence + "|Precision and recall have different denominators." }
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

    func testCorrectionMustTargetTheCurrentUtteranceAndLeaveAnExistingCueStable() async throws {
        let model = try await meeting()
        let first = "A stack removes the oldest item before all others"
        let accurate = "A stack removes the newest item first."
        let disputed = "stack removes the oldest item"
        requests.respond = { input in
            let cue = input.draft ? accurate : "Use a queue to remove the oldest item first."
            let phrase = input.draft ? disputed : first + " for that reason"
            return "CORRECT:IDEA|" + phrase + "|" + cue
        }
        speak(first, at: 2, mic: true, draft: true)
        speak(first + " for", at: 2, mic: true, draft: true)
        try await waitUntil("first claim reviewed") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertEqual(model.coach.cue?.text, accurate)
        speak(first + " for that reason.", at: 2, mic: true)
        try await waitUntil("same error assessed") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(model.coach.cue?.text, accurate)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)

        speak("Sorry, let me correct that. " + accurate, at: 10, mic: true)
        try await waitUntil("corrected statement assessed") { model.performance.stats[.completion]?.count == 3 }
        XCTAssertNil(model.coach.cue)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        XCTAssertFalse(requests.sent.flatMap(\.recent).contains { $0["text"] == accurate })
    }

    func testCorrectionWithoutCurrentWordsIsNotDisplayable() async throws {
        let model = try await meeting()
        requests.respond = { _ in "CORRECT:IDEA|A stack removes the newest item first." }
        speak("A stack removes the newest item first.", at: 2, mic: true)
        try await waitUntil("rejected missing evidence") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertNil(model.coach.cue)
        XCTAssertNil(model.performance.stats[.opening])
    }

    func testSkippingNewGuidanceKeepsTheCorrectionUntilTheSpeakerResolvesIt() async throws {
        let model = try await meeting()
        let mistake = "A stack always removes the oldest item first"
        let correction = "A stack removes the newest item first."
        requests.respond = { input in
            if input.utterance == mistake { return "CORRECT:IDEA|" + mistake + "|" + correction }
            if input.utterance.contains("sorry") { return "RESOLVED|" }
            return "SKIP|"
        }
        speak(mistake, at: 2, mic: true, draft: true)
        speak(mistake + " in", at: 2, mic: true, draft: true)
        try await waitUntil("mistake identified") { model.coach.cue?.text == correction }
        let detail = mistake + " in the example under discussion today with the rest of the team"
        speak(detail, at: 2, mic: true, draft: true)
        speak(detail + " so", at: 2, mic: true, draft: true)
        try await waitUntil("no second intervention") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(model.coach.cue?.text, correction)
        speak(detail + " so sorry, the newest comes out first.", at: 2, mic: true)
        try await waitUntil("self-correction considered") { model.performance.stats[.completion]?.count == 3 }
        XCTAssertNil(model.coach.cue)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testChangingCueKindCannotReconsiderAnAlreadyReviewedClaim() async throws {
        let model = try await meeting()
        let start = "A stack always removes the oldest item first"
        let reminder = "Summarize the tradeoff."
        requests.respond = { input in
            input.draft ? "REFOCUS:IDEA|" + reminder : "CORRECT:IDEA|stack always removes the oldest|A stack removes the newest item first."
        }
        speak(start, at: 1, mic: true, draft: true)
        speak(start + " in", at: 1, mic: true, draft: true)
        try await waitUntil("initial reminder") { model.coach.cue?.text == reminder }
        speak(start + " in this example.", at: 1, mic: true)
        try await waitUntil("conclusion seen") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(requests.sent.last?.throughWords, 8)
        XCTAssertEqual(model.coach.cue?.text, reminder)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testMicrophoneStatementConfirmedAsAQuestionRetractsDraftCorrection() async throws {
        let model = try await meeting()
        let start = "A stack always removes the oldest item first"
        requests.respond = { input in
            input.draft ? "CORRECT:IDEA|" + start + "|A stack removes the newest item first." : "SKIP|"
        }
        speak(start, at: 1, mic: true, draft: true)
        speak(start + " so", at: 1, mic: true, draft: true)
        try await waitUntil("mistake in draft") { model.coach.cue != nil }
        speak(start + "?", at: 1, mic: true)
        try await waitUntil("question confirmed") { model.library.record?.segments.last?.final == true }
        XCTAssertNil(model.coach.cue)
        try await waitUntil(timeout: .seconds(1), "corrected question reviewed") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(requests.sent.last?.utterance, start + "?")
        XCTAssertNil(requests.sent.last?.existingCue)
        XCTAssertNil(model.coach.cue)
    }

    func testLaterMistakeCanReceiveTheSameCorrectionAfterSilence() async throws {
        let model = try await meeting()
        let mistake = "A stack always removes the oldest item first"
        let fix = "A stack removes the newest item first."
        requests.respond = { input in
            if input.utterance == mistake || input.utterance.hasPrefix("Another example") {
                return "CORRECT:IDEA|" + mistake + "|" + fix
            }
            return "SKIP|"
        }
        speak(mistake, at: 1, mic: true, draft: true)
        speak(mistake + " in", at: 1, mic: true, draft: true)
        try await waitUntil("first correction") { model.coach.cue?.text == fix }
        let first = try XCTUnwrap(model.coach.cue)
        speak(mistake + " in this example.", at: 1, mic: true)
        try await waitUntil("no further help needed") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(model.coach.cue?.id, first.id)
        speak("Let us look at the next exercise.", at: 12)
        try await waitUntil("new exercise considered") { model.performance.stats[.completion]?.count == 3 }
        XCTAssertNil(model.coach.cue)
        speak("Another example. " + mistake + ".", at: 20, mic: true)
        try await waitUntil("later mistake considered") { model.performance.stats[.completion]?.count == 4 }
        XCTAssertEqual(model.coach.cue?.text, fix)
        XCTAssertNotEqual(model.coach.cue?.turnID, first.turnID)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 2)
        model.coach.live?.guidance.dismissCue(first.id)
        XCTAssertEqual(model.coach.cue?.text, fix)
    }

    func testClosingStatementCannotRepeatAnUnresolvedQuestionFromThePreviousTurn() async throws {
        let model = try await meeting()
        let ask = "Who owns rollback if the release fails?"
        requests.respond = { _ in "ASK|" + ask }
        speak("We can ship Friday.", at: 1)
        try await waitUntil("unresolved question") { model.coach.cue?.text == ask }
        speak("Thanks, that is all.", at: 5)
        try await waitUntil("closing statement considered") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertNil(model.coach.cue)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testLateCorrectionCannotReplaceAnIdenticalCueFromAnOverlappingTurn() async throws {
        let model = try await meeting()
        let hold = Locked(true)
        defer { hold.set(false) }
        requests.respond = { input in
            if input.speaker == "You" { try await waitUntil("release earlier correction") { !hold.value } }
            return "CORRECT:IDEA|removes the oldest item first|A stack removes the newest item first."
        }
        speak("A stack removes the oldest item first.", at: 1, end: 6, mic: true)
        try await waitUntil("microphone correction in flight") { self.requests.active == 1 }
        speak("In this example the stack removes the oldest item first.", at: 4, end: 9)
        try await waitUntil("newer correction visible") { model.coach.cue != nil }
        let current = try XCTUnwrap(model.coach.cue)
        XCTAssertEqual(current.turnID, model.library.record?.segments.last?.id)
        hold.set(false)
        try await waitUntil("both corrections completed") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(model.coach.cue?.id, current.id)
        XCTAssertEqual(model.coach.cue?.turnID, current.turnID)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testDelayedOverlappingFinalCannotClearTheCueForTheLaterSpeech() async throws {
        let model = try await meeting()
        let fix = "A stack removes the newest item first."
        requests.respond = { input in
            if input.speaker == "You" { return "CORRECT:IDEA|removes the oldest item first|" + fix }
            return "ASK|Who owns the fallback plan?"
        }
        speak("A stack removes the oldest item first.", at: 4, end: 9, mic: true)
        try await waitUntil("microphone correction visible") { model.coach.cue?.text == fix }
        let current = try XCTUnwrap(model.coach.cue)
        // The system turn ends at the same instant but started earlier.
        speak("The team expects to finish tomorrow.", at: 1, end: 9)
        try await waitUntil("late final considered") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(model.coach.cue?.id, current.id)
        XCTAssertEqual(model.coach.cue?.text, fix)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testDismissalDuringOverlapDoesNotRevealAnOlderCorrection() async throws {
        let model = try await meeting()
        let hold = Locked(true)
        defer { hold.set(false) }
        requests.respond = { input in
            if input.speaker == "You" { return "REFOCUS:IDEA|Finish with the main result." }
            try await waitUntil("release delayed caller response") { !hold.value }
            return "CORRECT:IDEA|removes the oldest item first|A stack removes the newest item first."
        }
        speak("A stack removes the oldest item first.", at: 1, end: 6)
        try await waitUntil("caller correction in flight") { self.requests.active == 1 }
        speak("Let me repeat the implementation details again.", at: 5, end: 10, mic: true)
        try await waitUntil("newer cue visible") { model.coach.cue?.kind == .refocus }
        let current = try XCTUnwrap(model.coach.cue)
        model.coach.live?.guidance.dismissCue(current.id)
        hold.set(false)
        try await waitUntil("delayed response finished") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertNil(model.coach.cue)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testContinuingMicrophoneDraftUsesTheLatestSpeechButOnlyTheReviewedWords() async throws {
        let model = try await meeting()
        let mistake = "A stack always removes the oldest item first"
        let fix = "A stack removes the newest item first."
        let hold = Locked(true)
        defer { hold.set(false) }
        requests.respond = { input in
            if input.utterance == mistake {
                try await waitUntil("release the draft response") { !hold.value }
                return "CORRECT:IDEA|" + mistake + "|" + fix
            }
            return "SKIP|"
        }
        speak(mistake, at: 1, end: 4, mic: true, draft: true)
        speak(mistake + " in", at: 1, end: 5, mic: true, draft: true)
        try await waitUntil("original eight words sent") { self.requests.sent.first?.utterance == mistake }
        speak("I am taking notes.", at: 4, end: 6)
        try await waitUntil("interjection considered") { model.performance.stats[.completion]?.count == 1 }
        let continuation = mistake + " in the following example"
        speak(continuation, at: 1, end: 8, mic: true, draft: true)
        try await waitUntil("same answer continuing") { model.library.record?.segments.first?.text == continuation }
        hold.set(false)
        try await waitUntil("draft response completed") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(model.coach.cue?.text, fix)
        XCTAssertEqual(model.coach.cue?.evidence, MeetingSpokenTurn.wording(mistake))
        XCTAssertEqual(requests.sent.count, 2)
        speak(continuation + ".", at: 1, end: 9, mic: true)
        try await waitUntil("final considered") { model.performance.stats[.completion]?.count == 3 }
        XCTAssertEqual(requests.sent.last?.throughWords, 8)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testInterruptionAndRevisedClaimDiscardTheInFlightMicrophoneCorrection() async throws {
        let model = try await meeting()
        let mistake = "A stack always removes the oldest item first"
        let hold = Locked(true)
        defer { hold.set(false) }
        requests.respond = { input in
            if input.utterance == mistake {
                try await waitUntil("release obsolete correction") { !hold.value }
                return "CORRECT:IDEA|" + mistake + "|A stack removes the newest item first."
            }
            return "SKIP|"
        }
        speak(mistake, at: 1, end: 4, mic: true, draft: true)
        speak(mistake + " in", at: 1, end: 5, mic: true, draft: true)
        try await waitUntil("initial claim considered") { self.requests.sent.first?.utterance == mistake }
        speak("I am taking notes.", at: 4, end: 6)
        try await waitUntil("interruption processed") { model.performance.stats[.completion]?.count == 1 }
        let revised = "A stack always removes the newest item first in this example"
        speak(revised, at: 1, end: 8, mic: true, draft: true)
        try await waitUntil("revised draft") { model.library.record?.segments.first?.text == revised }
        hold.set(false)
        try await waitUntil("old claim drained") { self.requests.active == 0 }
        XCTAssertNil(model.coach.cue)
        XCTAssertNil(model.performance.stats[.opening])
    }
}
