import XCTest
@testable import Toolbox

@MainActor
final class MeetingAudienceUpdateTests: MeetingCoachingTestCase {
    private let redirected = "Alex, how would you roll back the service?"
    private let reply = "I can check the new deployment."

    private func speaker(in model: MeetingModel) throws -> MeetingTurn {
        try XCTUnwrap(model.library.receive(.init(track: .system, text: "Good morning.", final: true, offset: 1, speaker: 2)))
    }

    private func verifyNextReply(_ model: MeetingModel, at offset: Double) async throws {
        speak(reply, at: offset, end: offset + 2, mic: true)
        try await waitUntil("next reply reviewed") { self.requests.sent.last?.utterance == self.reply && self.requests.active == 0 }
        let last = try XCTUnwrap(requests.sent.last)
        XCTAssertFalse(last.recent.contains { $0["text"]?.contains("Alex") == true })
        XCTAssertTrue(model.library.record?.segments.contains { $0.text.contains("Alex") } == true)
        XCTAssertNil(model.coach.pin)
    }

    func testNamingGuestWhilePreparingDropsTheirPendingQuestionAndContext() async throws {
        let held = Locked(true)
        defer { held.set(false) }
        requests.beforeReady = { try await waitUntil("preparation released") { !held.value } }
        let model = try await meeting()
        let earlier = try speaker(in: model)
        speak(redirected, at: 3, end: 7)
        try await waitUntil("question waiting on preparation") { model.library.record?.segments.last?.text == self.redirected }
        model.library.name(earlier, as: "Alex")
        held.set(false)
        try await waitUntil("ready after the correction") { model.coach.live?.status == .ready }
        try await verifyNextReply(model, at: 9)
        XCTAssertEqual(requests.sent.map(\.utterance), [reply])
    }

    func testGuestNamedBetweenCutAndContinuationIsCheckedOnTheCombinedWords() async throws {
        let model = try await meeting()
        let earlier = try speaker(in: model)
        speak("How would you roll back the service", at: 3, end: 27, cut: true)
        feed.continuation.yield(.speech(.system, .continuing))
        try await waitUntil("only the first piece") { model.library.record?.segments.count == 2 }
        model.library.name(earlier, as: "Alex")
        speak("for the west region, Alex?", at: 27, end: 29)
        try await waitUntil("complete addressed question") { model.library.record?.segments.count == 3 }
        try await verifyNextReply(model, at: 31)
        XCTAssertEqual(requests.sent.map(\.utterance), [reply])
    }

    func testGuestNamedAfterDispatchDoesNotShowAnAnswerOrResendTheQuestion() async throws {
        let model = try await meeting()
        let earlier = try speaker(in: model)
        let held = Locked(true)
        defer { held.set(false) }
        requests.respond = { [redirected] input in
            guard input.utterance == redirected else { return "SKIP|" }
            try await waitUntil("reply may finish") { !held.value }
            return "IDEA|Restore the last good deployment."
        }
        speak(redirected, at: 3, end: 7)
        try await waitUntil("question sent") { self.requests.active == 1 }
        model.library.name(earlier, as: "Alex")
        held.set(false)
        try await waitUntil("old response drained") { self.requests.active == 0 }
        try await verifyNextReply(model, at: 9)
        XCTAssertEqual(requests.sent.map(\.utterance), [redirected, reply])
    }

    func testRequiringANameDuringPreparationKeepsTheFactButNotTheUnaddressedQuestion() async throws {
        let held = Locked(true)
        defer { held.set(false) }
        requests.beforeReady = { try await waitUntil("preparation released") { !held.value } }
        let model = try await meeting()
        let fact = "The earlier release remains available for the west region."
        speak(question, at: 1, end: 4)
        speak(fact, at: 6, end: 9)
        try await waitUntil("fact waiting") { model.library.record?.segments.last?.text == fact }
        model.library.settings.requireName = true
        held.set(false)
        try await waitUntil("ready with stricter routing") { model.coach.live?.status == .ready }
        speak(reply, at: 11, end: 13, mic: true)
        try await waitUntil("context after update") { self.requests.sent.last?.utterance == self.reply }
        XCTAssertEqual(requests.sent.map(\.utterance), [reply])
        XCTAssertEqual(try XCTUnwrap(requests.sent.last).recent.compactMap { $0["text"] }, [fact])
    }

    func testGuestIdentifiedWhileAShorterPrefixIsWaitingForPreparation() async throws {
        try await verifyLateGuest(namedFirst: false)
    }

    func testNewGuestAddressRetiresTheUnsentPrefixWhenTheNextDraftArrives() async throws {
        try await verifyLateGuest(namedFirst: true)
    }

    func testASecondDraftCannotHideTheGuestInAnEarlierPendingQuestion() async throws {
        try await verifyLateGuest(namedFirst: false, interleaved: true)
    }

    private func verifyLateGuest(namedFirst: Bool, interleaved: Bool = false) async throws {
        let held = Locked(true)
        defer { held.set(false) }
        requests.beforeReady = { try await waitUntil("preparation released") { !held.value } }
        let model = try await meeting()
        let earlier = try speaker(in: model)
        let prefix = "Could you please describe the full deployment and rollback plan"
        let full = prefix + " Alex?"
        if namedFirst { model.library.name(earlier, as: "Alex") }
        speak(prefix, at: 3, draft: true)
        if namedFirst { speak(prefix + " for that region", at: 3, draft: true) }
        speak(full, at: 3, draft: true)
        try await waitUntil("address at end of the draft") { model.library.record?.segments.last?.text == full }
        if interleaved {
            speak("A different draft begins.", at: 12, draft: true)
            try await waitUntil("second draft") { model.library.record?.segments.last?.offset == 12 }
        }
        if !namedFirst { model.library.name(earlier, as: "Alex") }
        held.set(false)
        try await waitUntil("ready with latest draft") { model.coach.live?.status == .ready }
        // A separate microphone utterance exercises the transport before finalizing the draft.
        try await verifyNextReply(model, at: 9)
        speak(full, at: 3, end: 8)
        if interleaved { speak("Yeah.", at: 12, end: 13) }
        try await waitUntil("original question confirmed") { model.library.record?.segments.allSatisfy(\.final) == true }
        XCTAssertEqual(requests.sent.map(\.utterance), [reply])
    }

    func testRemovingGuestContextKeepsTheSeparatePendingQuestionForTheListener() async throws {
        let model = try await meeting()
        model.library.settings.name = "Taylor"
        let earlier = try speaker(in: model)
        let mine = "Taylor, how would you evaluate retrieval?"
        let held = Locked(true)
        defer { held.set(false) }
        requests.respond = { [answer] input in
            guard input.utterance == mine else { return "SKIP|" }
            if input.recent.contains(where: { $0["text"]?.contains("Alex") == true }) {
                try await waitUntil("old context released") { !held.value }
                return "IDEA|Restore the last good deployment."
            }
            return "IDEA|" + answer
        }
        speak(redirected, at: 3, end: 7)
        try await waitUntil("first question sent") { self.requests.sent.count == 1 }
        speak(mine, at: 9, end: 12)
        try await waitUntil("new question in flight") { self.requests.sent.last?.utterance == mine && self.requests.active == 1 }
        XCTAssertEqual(requests.sent.last?.recent.first?["text"], redirected)
        model.library.name(earlier, as: "Alex")
        held.set(false)
        try await waitUntil("new answer without guest context") { model.coach.online?.text == self.answer && self.requests.active == 0 }
        XCTAssertEqual(requests.sent.map(\.utterance), [redirected, mine, mine])
        XCTAssertEqual(requests.sent.last?.recipient, "listener")
        XCTAssertTrue(try XCTUnwrap(requests.sent.last).recent.isEmpty)
    }

    func testGuestAddressInLocalPrefaceCanWithdrawTheAlreadyDisplayedAnswer() async throws {
        let model = try await meeting()
        let earlier = try speaker(in: model)
        let prompt = "Walk me through the rollback."
        requests.respond = { $0.utterance == prompt ? "IDEA|Restore the last good deployment." : "SKIP|" }
        speak("Alex, offline only. " + prompt, at: 3, end: 7)
        try await waitUntil("displayed response") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [prompt])
        model.library.name(earlier, as: "Alex")
        XCTAssertNil(model.coach.online)
        model.library.name(earlier, as: "")
        try await verifyNextReply(model, at: 9)
        XCTAssertTrue(try XCTUnwrap(requests.sent.last).recent.isEmpty)
    }

    func testGuestInTheMiddleOfALongEarlierTurnIsCheckedBeforeExcerpting() async throws {
        let model = try await meeting()
        let earlier = try speaker(in: model)
        let detail = String(repeating: "There are separate regions for the rollout. ", count: 25)
        let full = detail + "Alex, how would you stage each deployment? " + detail
        speak(full, at: 2, end: 11)
        try await waitUntil("long turn settled") { self.requests.sent.last?.utterance == full }
        let fact = "The west region launches on Tuesday."
        speak(fact, at: 13, end: 16)
        try await waitUntil("separate fact available") { self.requests.sent.last?.utterance == fact }
        let excerpt = try XCTUnwrap(requests.sent.last?.recent.first?["text"])
        XCTAssertTrue(excerpt.contains("…"))
        XCTAssertFalse(excerpt.contains("Alex"))
        model.library.name(earlier, as: "Alex")
        try await verifyNextReply(model, at: 18)
        let recent = try XCTUnwrap(requests.sent.last).recent.compactMap { $0["text"] }
        XCTAssertEqual(recent.count, 1)
        XCTAssertEqual(recent.first, fact)
    }

    func testNewlyIdentifiedGuestWithdrawsPreviewAndRestoresAnEligibleAnswer() async throws {
        let model = try await meeting { $0.library.settings.system = false }
        let held = Locked(true)
        defer { held.set(false) }
        requests.stream = { [answer, question] input, update in
            if input.utterance == question { await update("IDEA|" + answer) }
            else {
                await update("IDEA|Restore the previous build.")
                try await waitUntil("guest identified") { !held.value }
            }
            return 1
        }
        speak(question, at: 1, end: 4, mic: true)
        try await waitUntil("earlier answer") { model.coach.online?.pending == false }
        speak(redirected, at: 5, end: 8, mic: true)
        try await waitUntil("newer preview") { model.coach.online?.pending == true }
        model.library.name(try XCTUnwrap(model.library.record?.segments.first), as: "Alex")
        held.set(false)
        try await waitUntil("stream drained") { self.requests.active == 0 }
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertEqual(model.coach.pin?.question, question)
        XCTAssertEqual(requests.sent.count, 2)
    }

    func testQueuedDraftAddressedToGuestIsDroppedEvenAfterAnotherRowStarts() async throws {
        let model = try await meeting { $0.library.settings.system = false }
        model.invite = .init(id: "panel", title: "Interview", start: .now, end: .now.addingTimeInterval(90), guests: ["Alex"])
        let held = Locked(true)
        defer { held.set(false) }
        requests.respond = { _ in
            try await waitUntil("release prior checks") { !held.value }
            return "SKIP|"
        }
        speak("We use a search index.", at: 1, end: 3, mic: true)
        try await waitUntil("first active") { self.requests.active == 1 }
        speak("The pilot uses a small corpus.", at: 4, end: 6, mic: true)
        try await waitUntil("both active") { self.requests.active == 2 }
        let privateDraft = "How would you deploy?"
        speak("How would you", at: 7, mic: true, draft: true)
        preview(privateDraft, at: 7, mic: true)
        speak("How would you", at: 10, mic: true, draft: true)
        preview(question, at: 10, mic: true)
        speak("How would you deploy, Alex?", at: 7, end: 9, mic: true)
        speak(question, at: 10, end: 13, mic: true)
        try await waitUntil("both drafts settled") {
            model.library.record?.segments.count == 4 && model.library.record?.segments.allSatisfy(\.final) == true
        }
        held.set(false)
        try await waitUntil("new question sent") { self.requests.sent.last?.utterance == self.question && self.requests.active == 0 }
        XCTAssertFalse(requests.sent.contains { $0.utterance == privateDraft })
        XCTAssertEqual(requests.sent.count, 3)
    }

    func testGuestCorrectionRefreshesAnEarlierSharedQuestionAfterASilentReply() async throws {
        let model = try await meeting { $0.library.settings.system = false }
        let held = Locked(true)
        defer { held.set(false) }
        requests.respond = { [answer, question] input in
            guard input.utterance == question else { return "SKIP|" }
            if input.recent.contains(where: { $0["text"]?.contains("Alex") == true }) {
                try await waitUntil("guest confirmed") { !held.value }
                return "SKIP|"
            }
            return "IDEA|" + answer
        }
        speak(redirected, at: 1, end: 3, mic: true)
        try await waitUntil("address initially unrecognized") { model.performance.stats[.completion]?.count == 1 }
        speak(question, at: 4, end: 6, mic: true)
        try await waitUntil("question in flight") { self.requests.active == 1 }
        speak("Let me think.", at: 7, end: 9, mic: true)
        try await waitUntil("silent reply") { model.performance.stats[.completion]?.count == 2 }
        model.library.name(try XCTUnwrap(model.library.record?.segments.first), as: "Alex")
        held.set(false)
        try await waitUntil("replacement decision complete") { model.performance.stats[.completion]?.count == 3 && self.requests.active == 0 }
        let checks = requests.sent.filter { $0.utterance == question }
        XCTAssertEqual(checks.count, 2)
        XCTAssertEqual(checks.first?.recent.first?["text"], redirected)
        XCTAssertEqual(checks.last?.recent.count, 0)
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertLessThanOrEqual(requests.peak, 2)
    }
}
