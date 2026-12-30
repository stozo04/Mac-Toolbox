import XCTest
@testable import Toolbox

@MainActor
final class MeetingGuidancePrivacyTests: MeetingCoachingTestCase {
    func testRecognizedPrefaceWithdrawsTheUnsentOpeningDuringPreparation() async throws {
        let held = Locked(true)
        defer { held.set(false) }
        requests.beforeReady = { try await waitUntil("release preparation") { !held.value } }
        let model = try await meeting()
        let privateLead = "Confidential internal budget plan remains secret. "
        let prompt = "Walk me through the launch."
        speak(privateLead + "Walk me", at: 2, draft: true)
        speak(privateLead + "Walk me through", at: 2, draft: true)
        speak(privateLead + prompt, at: 2, draft: true)
        try await waitUntil("protected question recognized") { model.library.record?.segments.last?.text == privateLead + prompt }
        held.set(false)
        try await waitUntil("preparation complete") { model.coach.live?.status == .ready }
        speak("Let me think about that.", at: 9, mic: true)
        try await waitUntil("microphone turn sent") { self.requests.sent.last?.speaker == "You" }
        speak(privateLead + prompt, at: 2, end: 8)
        try await waitUntil("final checked") { self.requests.sent.last?.utterance == prompt }
        XCTAssertEqual(requests.sent.filter { $0.speaker != "You" }.map(\.utterance), [prompt])
        XCTAssertFalse(requests.sent.flatMap(\.recent).contains { $0["text"]?.contains("Confidential") == true })
    }

    func testRecognizedGuestAtEndOfRoughDraftBlocksSocketRetry() async throws {
        let ready = #"{"type":"response.completed","response":{"id":"base","status":"completed"}}"#
        let expired = #"{"type":"error","error":{"code":"previous_response_not_found"}}"#
        let held = Locked(true)
        defer { held.set(false) }
        let channel = MeetingSocketFixture([ready, expired]) { message in
            if message == expired { try await waitUntil("let the socket expire") { !held.value } }
        }
        requests.channel = channel
        let model = try await meeting()
        model.invite = .init(id: "team", title: "Review", start: .now, end: .now.addingTimeInterval(90), guests: ["Alex"])
        let prompt = "How would you handle the rollback?"
        let full = "How would you handle the rollback, Alex?"
        speak("How would you", at: 2, draft: true)
        preview(prompt, at: 2)
        try await waitUntil("preview sent on socket") { channel.outgoing.value.count == 2 }
        speak(full, at: 2, draft: true)
        try await waitUntil("addressee known") { model.library.record?.segments.last?.text == full }
        held.set(false)
        try await waitUntil("socket expired") { channel.closed.value > 0 }
        speak("I can check the release.", at: 10, mic: true)
        try await waitUntil("next turn uses HTTP") { self.requests.sent.last?.speaker == "You" }
        XCTAssertEqual(requests.sent.map(\.speaker), ["You"])
        XCTAssertNil(model.coach.online)
        XCTAssertTrue(model.assistantOn)
    }

    func testChangingTheLeadingConstraintRetiresTheEarlierAnswer() async throws {
        let model = try await meeting()
        let draft = "For cloud deployments only, walk me through a deployment."
        let final = "For offline deployments only, walk me through a deployment."
        let offline = "Bundle the model locally and test without a network."
        requests.respond = { turn in
            turn.utterance == final ? "IDEA|" + offline : "IDEA|Use a hosted endpoint."
        }
        speak("For cloud deployments", at: 2, draft: true)
        preview(draft, at: 2)
        try await waitUntil("provisional answer complete") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertNil(model.coach.online)
        speak(final, at: 2, end: 6)
        try await waitUntil("confirmed answer visible") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [draft, final])
        XCTAssertEqual(model.coach.online?.text, offline)
        let followUp = "What about updates?"
        speak(followUp, at: 10)
        try await waitUntil("follow-up request") { self.requests.sent.last?.utterance == followUp }
        let recent = try XCTUnwrap(requests.sent.last).recent.compactMap { $0["text"] }
        XCTAssertEqual(recent, [final])
    }

    func testRevisedPrivateIntroductionCannotPublishAnAnswerOrEnterHistory() async throws {
        let model = try await meeting()
        let ask = "Walk me through a deployment."
        let draft = "Cloud deployments only. " + ask
        let final = "Offline deployments only. " + ask
        requests.respond = { _ in "IDEA|Use a hosted endpoint." }
        speak("Cloud deployments", at: 2, draft: true)
        preview(draft, at: 2)
        try await waitUntil("provisional answer complete") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertNil(model.coach.online)
        speak(final, at: 2, end: 6)
        try await waitUntil("revised evidence checked") { model.performance.stats[.completion]?.count == 2 || model.coach.online != nil }
        XCTAssertNil(model.coach.online)
        XCTAssertNil(model.coach.pin)
        XCTAssertEqual(requests.sent.map(\.utterance), [ask, ask])
        XCTAssertEqual(requests.sent.map(\.draft), [true, false])
        XCTAssertFalse(try XCTUnwrap(requests.instructions.first).contains("clarification"))
        XCTAssertTrue(try XCTUnwrap(requests.instructions.last).contains("clarification"))
        XCTAssertFalse(requests.instructions.contains { $0.contains("Offline") || $0.contains("Cloud") })
        let followUp = "What about updates?"
        speak(followUp, at: 10)
        try await waitUntil("follow-up request") { self.requests.sent.last?.utterance == followUp }
        let recent = try XCTUnwrap(requests.sent.last).recent.compactMap { $0["text"] }
        XCTAssertEqual(recent, [ask])
        XCTAssertFalse(try XCTUnwrap(requests.instructions.last).contains("clarification"))
        XCTAssertEqual(model.library.record?.segments.first?.text, final)
    }

    func testRevisedPrivateIntroductionCanStillPromptAClarification() async throws {
        let model = try await meeting()
        let ask = "Walk me through a deployment."
        let clarification = "Which constraints apply to the rollout?"
        requests.respond = { $0.draft ? "IDEA|Use a hosted endpoint." : "ASK|" + clarification }
        speak("Cloud deployments", at: 2, draft: true)
        preview("Cloud deployments only. " + ask, at: 2)
        try await waitUntil("provisional answer complete") { model.performance.stats[.completion]?.count == 1 }
        speak("Offline deployments only. " + ask, at: 2, end: 6)
        try await waitUntil("correction checked") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertNil(model.coach.online)
        XCTAssertEqual(model.coach.cue?.text, clarification)
        XCTAssertEqual(requests.sent.map(\.utterance), [ask, ask])
    }

    func testShorteningAStableDraftCannotUndoTheIntroductionFilter() async throws {
        let model = try await meeting()
        let local = "Confidential internal budget plan remains secret. "
        let request = "Walk me through the launch."
        speak(local + "Walk me through a rollout.", at: 2, draft: true)
        speak(local + request, at: 2, draft: true)
        try await waitUntil("second reading") { model.library.record?.segments.last?.text == local + request }
        speak(local + request, at: 2, end: 6)
        try await waitUntil("confirmed request") { self.requests.sent.last?.draft == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [request])
        XCTAssertEqual(model.library.record?.segments.first?.text, local + request)
    }

    func testShorterReadingsCannotRestoreEarlierFilteredWords() async throws {
        let model = try await meeting()
        let privateLead = "Confidential internal budget plan remains secret. "
        let ask = "Walk me through the launch."
        speak(privateLead + ask, at: 2, draft: true)
        let partial = privateLead + "Walk me through"
        speak(partial, at: 2, draft: true)
        try await waitUntil("shortened reading") { model.library.record?.segments.last?.text == partial }
        preview(privateLead + "Walk me", at: 2)
        try await waitUntil("shortened quiet preview") { model.library.record?.segments.last?.text == privateLead + "Walk me" }
        speak(privateLead + ask, at: 2, end: 7)
        try await waitUntil("confirmed question") { self.requests.sent.last?.draft == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [ask])
    }

    func testNewConditionAfterACourtesyCannotReuseTheUnqualifiedAnswer() async throws {
        let model = try await meeting()
        let ask = "Walk me through a deployment."
        requests.respond = { _ in "IDEA|Use a hosted endpoint." }
        speak("Okay. Walk", at: 2, draft: true)
        preview("Okay. " + ask, at: 2)
        try await waitUntil("unqualified preview ready") { model.performance.stats[.completion]?.count == 1 }
        speak("Offline deployments only. " + ask, at: 2, end: 6)
        try await waitUntil("qualified final considered") { model.coach.online != nil || model.performance.stats[.completion]?.count == 2 }
        XCTAssertNil(model.coach.online)
        XCTAssertTrue(try XCTUnwrap(requests.instructions.last).contains("clarification"))
        XCTAssertEqual(requests.sent.map(\.utterance), [ask, ask])
    }

    func testFilteringAnIntroductionUsesWordBoundariesAcrossTabsAndSpaces() async throws {
        let model = try await meeting()
        let full = "Confidential budget.\t Tell me  about a delivery plan.  "
        let question = "Tell me about a delivery plan."
        speak(full, at: 2, end: 6)
        try await waitUntil("only the request can be shared") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertEqual(requests.sent.map(\.utterance), [question])
        speak("How do updates work?", at: 10)
        try await waitUntil("updated context") { self.requests.sent.count == 2 }
        let prior = try XCTUnwrap(requests.sent.last).recent.compactMap { $0["text"] }
        XCTAssertEqual(prior, [question])
    }

    func testPunctuationRevisionKeepsTheQuestionAndWithholdsTheSameIntroduction() async throws {
        let model = try await meeting()
        let request = "Tell me about a delivery plan."
        let final = "Confidential budget, tell me about a delivery plan."
        let followUp = "What about updates?"
        requests.respond = { [answer] turn in turn.utterance == request ? "IDEA|" + answer : "SKIP|" }
        speak("Confidential budget", at: 2, draft: true)
        preview("Confidential budget. " + request, at: 2)
        try await waitUntil("preview ready") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertNil(model.coach.online)
        speak(final, at: 2, end: 6)
        try await waitUntil("revised punctuation") { model.library.record?.segments.first?.final == true }
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertEqual(model.library.record?.segments.first?.text, final)
        speak(followUp, at: 10)
        try await waitUntil("follow-up checked") { self.requests.sent.last?.utterance == followUp }
        XCTAssertEqual(requests.sent.map(\.utterance), [request, followUp])
        let recent = try XCTUnwrap(requests.sent.last).recent.compactMap { $0["text"] }
        XCTAssertEqual(recent, ["tell me about a delivery plan."])
    }

    func testRevisedPrivateConditionWithNewPunctuationStillRequiresClarification() async throws {
        let model = try await meeting()
        let ask = "Walk me through a deployment."
        let clarification = "Which deployment environment?"
        requests.respond = { $0.draft ? "IDEA|Use a hosted endpoint." : "ASK|" + clarification }
        speak("Confidential cloud", at: 2, draft: true)
        preview("Confidential cloud deployment. " + ask, at: 2)
        try await waitUntil("preview ready") { model.performance.stats[.completion]?.count == 1 }
        speak("Confidential offline deployment, " + ask, at: 2, end: 6)
        try await waitUntil("revised request checked") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertNil(model.coach.online)
        XCTAssertEqual(model.coach.cue?.text, clarification)
        XCTAssertEqual(requests.sent.map(\.utterance), [ask, ask])
        XCTAssertTrue(try XCTUnwrap(requests.instructions.last).contains("clarification"))
    }

    func testAdditionalOpeningWordsCannotMoveProtectedSpeechIntoTheRequestOrContext() async throws {
        let model = try await meeting()
        let ask = "Walk me through the launch."
        let followUp = "How would updates work?"
        let lead = "Confidential internal budget plan remains secret"
        requests.respond = { [answer] input in input.utterance == ask ? "IDEA|" + answer : "SKIP|" }
        speak(lead, at: 2, draft: true)
        preview(lead + ". " + ask, at: 2)
        try await waitUntil("preview ready") { model.performance.stats[.completion]?.count == 1 }
        speak("Okay, " + lead + ", " + ask, at: 2, end: 6)
        try await waitUntil("updated final") { model.library.record?.segments.first?.final == true }
        XCTAssertEqual(model.coach.online?.text, answer)
        speak(followUp, at: 10)
        try await waitUntil("next request") { self.requests.sent.last?.utterance == followUp }
        XCTAssertFalse(requests.sent.contains { $0.utterance.contains(lead) })
        XCTAssertEqual(requests.sent.map(\.utterance), [ask, followUp])
        XCTAssertFalse(requests.instructions.contains { $0.contains("clarification") })
        let recent = try XCTUnwrap(requests.sent.last).recent.compactMap { $0["text"] }
        XCTAssertEqual(recent, [ask])
    }

    func testAnInsertedWordCannotMoveTheRequestPastThePrivateBoundary() async throws {
        let model = try await meeting()
        let ask = "Walk me through the launch."
        let followUp = "How would updates work?"
        let clarification = "Which constraints apply to the launch?"
        let final = "Our internal product launch date remains confidential, walk me through the launch."
        requests.respond = { $0.draft ? "IDEA|Start with the timeline." : "ASK|" + clarification }
        speak("Our internal launch date", at: 2, draft: true)
        preview("Our internal launch date remains confidential. " + ask, at: 2)
        try await waitUntil("preview ready") { model.performance.stats[.completion]?.count == 1 }
        speak(final, at: 2, end: 6)
        try await waitUntil("revised lead considered") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(model.coach.cue?.text, clarification)
        XCTAssertTrue(try XCTUnwrap(requests.instructions.last).contains("clarification"))
        XCTAssertEqual(model.library.record?.segments.first?.text, final)
        speak(followUp, at: 10)
        try await waitUntil("next request") { self.requests.sent.last?.utterance == followUp }
        XCTAssertEqual(requests.sent.map(\.utterance), [ask, ask.lowercased(), followUp])
        XCTAssertEqual(try XCTUnwrap(requests.sent.last).recent.compactMap { $0["text"] }, [ask.lowercased()])
    }

    func testAmbiguousRevisionCannotShareAnEarlierFilteredOpening() async throws {
        // This revision adds both a date and a withdrawal.
        try await checkWithdrawal("Our internal date in 2027 remains confidential, do not walk me through the launch.")
    }

    func testWordsInsertedAfterAProtectedBoundaryCannotTurnAWithdrawalIntoARequest() async throws {
        try await checkWithdrawal("Our internal date remains confidential, you shouldn’t walk me through the launch.")
    }

    func testColonBeforeAWithdrawalStillProtectsTheOriginalBoundary() async throws {
        try await checkWithdrawal("Our internal date remains confidential: you shouldn’t walk me through the launch.")
    }

    func testDashBeforeAWithdrawalStillProtectsTheOriginalBoundary() async throws {
        try await checkWithdrawal("Our internal date remains confidential—you shouldn’t walk me through the launch.")
    }

    private func checkWithdrawal(_ final: String) async throws {
        let model = try await meeting()
        let request = "Walk me through the launch."
        speak("Our internal date", at: 2, draft: true)
        preview("Our internal date remains confidential. " + request, at: 2)
        try await waitUntil("preview ready") { model.performance.stats[.completion]?.count == 1 }
        speak(final, at: 2, end: 6)
        try await waitUntil("final preserved locally") { model.library.record?.segments.first?.final == true }
        let followUp = "How would updates work?"
        speak(followUp, at: 10)
        try await waitUntil("follow-up sent") { self.requests.sent.last?.utterance == followUp }
        XCTAssertEqual(model.library.record?.segments.first?.text, final)
        XCTAssertEqual(requests.sent.map(\.utterance), [request, followUp])
        XCTAssertTrue(try XCTUnwrap(requests.sent.last).recent.isEmpty)
        XCTAssertNil(model.coach.cue)
        XCTAssertNil(model.coach.online)
    }

    func testAConfirmedQuestionOnItsOwnCanReuseAPreviouslyFilteredRequest() async throws {
        let model = try await meeting()
        let ask = "Walk me through the launch."
        requests.respond = { [answer] _ in "IDEA|" + answer }
        speak("Our internal date", at: 2, draft: true)
        preview("Our internal date remains confidential. " + ask, at: 2)
        try await waitUntil("preview ready") { model.performance.stats[.completion]?.count == 1 }
        speak(ask, at: 2, end: 6)
        try await waitUntil("confirmed request") { model.library.record?.segments.first?.final == true }
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertEqual(requests.sent.map(\.utterance), [ask])
        XCTAssertEqual(model.library.record?.segments.first?.text, ask)
    }

    func testChangingOnlyACourtesyKeepsAPreviouslyCheckedRequest() async throws {
        let model = try await meeting()
        let ask = "Walk me through a deployment."
        requests.respond = { [answer] _ in "IDEA|" + answer }
        speak("Okay. Walk", at: 2, draft: true)
        preview("Okay. " + ask, at: 2)
        try await waitUntil("preview ready") { model.performance.stats[.completion]?.count == 1 }
        speak("Great. " + ask, at: 2, end: 6)
        try await waitUntil("confirmed") { model.coach.online != nil || self.requests.sent.count > 1 }
        XCTAssertEqual(requests.sent.map(\.utterance), [ask])
        XCTAssertEqual(model.coach.online?.text, answer)
    }

    func testRevisedOmittedConditionOnAnExtendedRequestAlsoRequiresClarification() async throws {
        let model = try await meeting()
        let brief = "Walk me through a deployment."
        let complete = "Walk me through a deployment plan."
        requests.respond = { _ in "IDEA|Use a hosted endpoint." }
        speak("Cloud deployments", at: 2, draft: true)
        preview("Cloud deployments only. " + brief, at: 2)
        try await waitUntil("preview complete") { model.performance.stats[.completion]?.count == 1 }
        preview("Offline deployments only. " + complete, at: 2)
        try await waitUntil("updated preview complete") { model.performance.stats[.completion]?.count == 2 }
        speak("Offline deployments only. " + complete, at: 2, end: 6)
        try await waitUntil("revised request considered") { model.coach.online != nil || model.performance.stats[.completion]?.count == 3 }
        XCTAssertNil(model.coach.online)
        XCTAssertEqual(requests.sent.map(\.utterance), [brief, complete, complete])
    }

    func testInterleavedDraftsCannotRestoreAnEarlierPrivateIntroduction() async throws {
        let model = try await meeting()
        let ask = "Tell me about a delivery plan."
        speak("Confidential budget. " + ask, at: 2, draft: true)
        speak("Internal teams. Walk me through deployment.", at: 9, draft: true)
        try await waitUntil("two overlapping recognizer rows") { model.library.record?.segments.count == 2 }
        speak("Confidential budget, " + ask, at: 2, end: 6)
        try await waitUntil("first row checked") { !self.requests.sent.isEmpty }
        XCTAssertEqual(requests.sent.first?.utterance, ask)
        speak("Internal teams, Walk me through deployment.", at: 9, end: 12)
        try await waitUntil("second row checked") { self.requests.sent.count == 2 }
        XCTAssertEqual(requests.sent.last?.utterance, "Walk me through deployment.")
        XCTAssertEqual(requests.sent.last?.recent.compactMap { $0["text"] }, [ask])
    }
}
