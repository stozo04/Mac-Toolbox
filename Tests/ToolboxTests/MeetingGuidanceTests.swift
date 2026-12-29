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
            if input.utterance == latest { return "IDEA|" + answer }
            try await waitUntil("superseded request") { !block.value }
            return "SKIP|"
        }
        speak("The disk was full.", at: 2, mic: true)
        try await waitUntil("first request") { self.requests.active == 1 }
        speak(question, at: 6)
        try await waitUntil("priority request") { self.requests.active == 2 }
        speak(latest, at: 9, speaker: 2)
        try await waitUntil(timeout: .seconds(1), "newest answer while old requests are stalled") { model.coach.pin?.offset == 9 && model.coach.online?.pending == false }
        XCTAssertEqual(requests.peak, 2)
        XCTAssertEqual(requests.sent.last?.utterance, latest)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        XCTAssertEqual(model.coach.online?.text, answer)
    }

    func testCompletedHandoffWhileAwaitingAnAnswerDoesNotResurrectIt() async throws {
        let model = try await meeting()
        let reply = Locked(false)
        requests.respond = { [answer, question] input in
            if input.utterance != question { return "SKIP|" }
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
        try await waitUntil("later question") { self.requests.sent.last?.utterance == "How does that affect testing?" }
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
        try await waitUntil("question after echoes") { self.requests.sent.last?.utterance == request }
        let input = try XCTUnwrap(requests.sent.last)
        XCTAssertEqual(input.recent.filter { $0["speaker"] == "You" }.compactMap { $0["text"] }, [actual])
        XCTAssertEqual(input.recent.filter { $0["speaker"] == "Speaker 1" }.compactMap { $0["text"] }, [other, later])
        XCTAssertFalse(requests.sent.contains { $0.speaker == "You" && $0.utterance == other })
        XCTAssertEqual(model.library.record?.segments.count, 6)
    }

    func testEchoComparesSpeechBeforeDroppingTheGreeting() async throws {
        let model = try await meeting()
        let spoken = "Hello! How would you evaluate retrieval?"
        speak(spoken, at: 1)
        speak(spoken, at: 1.1, mic: true)
        speak("What about latency?", at: 9)
        try await waitUntil("follow-up") { self.requests.sent.last?.utterance == "What about latency?" }
        let recent = try XCTUnwrap(requests.sent.last).recent
        XCTAssertEqual(recent.compactMap { $0["speaker"] }, ["Speaker 1"])
        XCTAssertFalse(requests.sent.contains { $0.speaker == "You" })
        XCTAssertEqual(model.library.record?.segments.map(\.text), [spoken, spoken, "What about latency?"])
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
        XCTAssertEqual(requests.sent.map(\.utterance), [question])
    }

    func testLegacyAppleCutKeepsItsContinuationAcrossOutOfOrderCallbacks() async throws {
        let model = try await meeting()
        let first = UUID(), second = UUID()
        var segments = MeetingAppleSegments()
        segments.start(first, offset: 0)
        segments.cut(first, frame: 2_250, quiet: 0)
        XCTAssertNil(segments.activity(quiet: 0))
        segments.start(second, offset: 45)
        let suffix = MeetingUtterance(track: .system, text: "without using the generated answer?", final: true, offset: 45, endOffset: 48)
        XCTAssertTrue(segments.finish(second, track: .system, result: suffix).isEmpty)
        let start = MeetingUtterance(track: .system, text: "How would you evaluate retrieval", final: true, offset: 0, endOffset: 44)
        let signals = segments.finish(first, track: .system, result: start)
        XCTAssertEqual(signals.count, 3)
        requests.respond = { [answer] _ in "IDEA|" + answer }
        for signal in signals { feed.continuation.yield(signal) }
        try await waitUntil("only the complete Apple question") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [start.text + " " + suffix.text])
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertEqual(model.library.record?.segments.map(\.offset), [0, 45])
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testLegacyAppleQuietAfterTheFinalDoesNotRequireAnotherFinal() async throws {
        let model = try await meeting()
        requests.respond = { [answer] _ in "IDEA|" + answer }
        var segments = MeetingAppleSegments()
        let id = UUID()
        segments.start(id, offset: 0)
        segments.cut(id, frame: 2_250, quiet: 10)
        let value = MeetingUtterance(track: .system, text: question, final: true, offset: 0)
        for signal in segments.finish(id, track: .system, result: value) { feed.continuation.yield(signal) }
        XCTAssertNil(segments.activity(quiet: 11))
        let activity = try XCTUnwrap(segments.activity(quiet: MeetingAppleSegments.quietFrames))
        XCTAssertEqual(activity, .quiet)
        feed.continuation.yield(.speech(.system, activity))
        try await waitUntil("explicit quiet settled Apple speech") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [question])
    }

    func testFinalQuestionPromotesQueuedStatementAheadOfStalledBackgroundWork() async throws {
        let model = try await meeting()
        let stalled = Locked(true)
        defer { stalled.set(false) }
        requests.respond = { [answer] input in
            if input.utterance == "I reviewed the latest update." {
                try await waitUntil("release background work") { !stalled.value }
                return "SKIP|"
            }
            return input.utterance.hasSuffix("?") ? "IDEA|" + answer : "SKIP|"
        }
        // Stall the same track so the speculative statement must queue.
        speak("I reviewed the latest update.", at: 1)
        try await waitUntil("background job active") { self.requests.active == 1 }
        speak("The rollout", at: 4, draft: true)
        preview("The rollout date.", at: 4)
        speak("The rollout date?", at: 4)
        try await waitUntil(timeout: .seconds(1), "question promoted while background work is running") { model.coach.online?.text == self.answer }
        XCTAssertEqual(requests.sent.last?.utterance, "The rollout date?")
        XCTAssertEqual(requests.sent.count, 2)
    }

    func testNewQuestionMarkCannotPromoteAnEarlierDecisionToStaySilent() async throws {
        let model = try await meeting()
        requests.respond = { [answer] input in input.utterance.hasSuffix("?") ? "IDEA|" + answer : "SKIP|" }
        speak("The rollout", at: 1, draft: true)
        preview("The rollout date.", at: 1)
        try await waitUntil("statement evaluated") { model.performance.stats[.completion]?.count == 1 }
        speak("The rollout date?", at: 1)
        try await waitUntil(timeout: .seconds(1), "final question evaluated") { model.coach.online?.text == self.answer }
        XCTAssertEqual(requests.sent.map(\.utterance), ["The rollout date.", "The rollout date?"])
    }

    func testSplitWordDoesNotResurrectDismissedAnswer() async throws {
        let model = try await meeting()
        let dismissed = Locked(false)
        defer { dismissed.set(true) }
        requests.stream = { _, update in
            await update("IDEA|Use a hash map for")
            try await waitUntil("dismiss the opening") { dismissed.value }
            await update("IDEA|Use a hash map for me")
            await update("IDEA|Use a hash map for metadata.")
            return 3
        }
        speak(question, at: 1)
        try await waitUntil("opening") { model.coach.pin?.visible == true }
        let pin = try XCTUnwrap(model.coach.pin)
        model.coach.dismissPin(pin.id)
        dismissed.set(true)
        try await waitUntil("word completed") { model.coach.online?.pending == false }
        XCTAssertEqual(model.coach.online?.text, "Use a hash map for metadata.")
        XCTAssertFalse(try XCTUnwrap(model.coach.pin).visible)
    }

    func testEmptyLegacyAppleContinuationSettlesTheEarlierQuestion() async throws {
        let model = try await meeting()
        let first = UUID(), second = UUID()
        var segments = MeetingAppleSegments()
        segments.start(first, offset: 0)
        segments.cut(first, frame: 2_250, quiet: 0)
        XCTAssertNil(segments.activity(quiet: 0))
        segments.start(second, offset: 45)
        requests.respond = { [answer] _ in "IDEA|" + answer }
        let value = MeetingUtterance(track: .system, text: question, final: true, offset: 0)
        let empty = MeetingUtterance(track: .system, text: "", final: true, offset: 45)
        for signal in segments.finish(first, track: .system, result: value) { feed.continuation.yield(signal) }
        for signal in segments.finish(second, track: .system, result: empty) { feed.continuation.yield(signal) }
        try await waitUntil(timeout: .seconds(1), "empty continuation settled original Apple speech") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [question])
        XCTAssertEqual(model.library.record?.segments.count, 1)
    }

    func testAbsentLegacyAppleFinalRetractsTheMicrophoneDraftAndItsCue() async throws {
        let model = try await meeting()
        let id = UUID()
        var segments = MeetingAppleSegments()
        segments.start(id, offset: 0)
        requests.respond = { _ in "CORRECT:IDEA|Precision is the share of all relevant documents returned|Check the denominator again." }
        let initial = "Precision is the share of all relevant documents returned"
        speak(initial, at: 0, mic: true, draft: true)
        speak(initial + " so", at: 0, mic: true, draft: true)
        try await waitUntil("draft cue") { model.coach.cue != nil }
        for signal in segments.finish(id, track: .microphone, result: nil) { feed.continuation.yield(signal) }
        try await waitUntil(timeout: .seconds(1), "draft retracted") { model.coach.cue == nil }
        XCTAssertEqual(model.library.record?.segments.count, 0)
    }

    func testDelayedEchoInvalidatesFrozenMicrophoneEvidenceBeforeTheCueArrives() async throws {
        let model = try await meeting()
        let release = Locked(false)
        defer { release.set(true) }
        let echoed = "I led the migration."
        requests.respond = { input in
            guard input.utterance != echoed else { return "SKIP|" }
            try await waitUntil("resolve echo") { release.value }
            return "CORRECT:D1|I helped with the review|" + echoed
        }
        speak(echoed, at: 3.1, end: 4.6, mic: true)
        try await waitUntil("early microphone echo") { model.performance.stats[.completion]?.count == 1 }
        speak("I helped with the review.", at: 6, mic: true)
        try await waitUntil("microphone evidence in flight") { self.requests.active == 1 }
        XCTAssertEqual(requests.sent.last?.recent.first?["speaker"], "You")
        speak(echoed, at: 3, end: 4.5)
        try await waitUntil("earlier caller arrived") { model.library.record?.segments.count == 3 }
        release.set(true)
        try await waitUntil("last response received") { self.requests.active == 0 }
        XCTAssertNil(model.coach.cue)
    }

    func testDelayedEchoWithdrawsAVisibleAnswerCitingThatMistakenAttribution() async throws {
        let model = try await meeting()
        let echoed = "I led the migration."
        requests.respond = { [question] input in input.utterance == question ? "QUOTE:D1|I led the" : "SKIP|" }
        speak(echoed, at: 3.1, end: 4.6, mic: true)
        try await waitUntil("microphone attribution") { model.performance.stats[.completion]?.count == 1 }
        speak(question, at: 6)
        try await waitUntil("quote attributed to user") { model.coach.online?.text == echoed }
        speak(echoed, at: 3, end: 4.5)
        try await waitUntil("earlier speaker reclassified") { model.library.record?.segments.count == 3 }
        XCTAssertNil(model.coach.online)
        XCTAssertNil(model.coach.pin)
    }

    func testConfirmationQuestionAfterAGapIsNotAMicrophoneEcho() async throws {
        let model = try await meeting()
        requests.respond = { [answer] input in input.speaker == "You" ? "SKIP|" : "IDEA|" + answer }
        speak("Server-side caching.", at: 4, end: 4.5, mic: true)
        try await waitUntil("statement considered") { model.performance.stats[.completion]?.count == 1 }
        speak("Server-side caching?", at: 6.5, end: 7)
        try await waitUntil(timeout: .seconds(1), "confirmation question") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.last?.recent.first?["text"], "Server-side caching.")
        XCTAssertEqual(requests.sent.last?.utterance, "Server-side caching?")
    }

    func testContinuingMicrophoneTurnCanUseAnInterveningQuestionWithoutLosingItsPin() async throws {
        let model = try await meeting()
        let correction = "Check recall separately from precision."
        requests.respond = { [question, answer] input in
            if input.utterance == question { return "IDEA|" + answer }
            if input.recent.last?["text"] == question { return "CORRECT:IDEA|Precision and recall always give exactly the same result|" + correction }
            return "SKIP|"
        }
        let first = "One more thing."
        let later = "Precision and recall always give exactly the same result"
        speak(first, at: 5, end: 10, mic: true, draft: true)
        speak(question, at: 12, end: 14)
        try await waitUntil("answer pinned") { model.coach.pin?.visible == true }
        speak(first + " " + later, at: 5, end: 18, mic: true, draft: true)
        speak(first + " " + later + " so", at: 5, end: 19, mic: true, draft: true)
        try await waitUntil(timeout: .seconds(1), "interrupted microphone cue") { model.coach.cue?.text == correction }
        XCTAssertEqual(requests.sent.last?.recent.last?["text"], question)
        XCTAssertEqual(model.coach.pin?.offset, 12)
        XCTAssertEqual(model.coach.online?.text, answer)
        speak(first + " " + later + " so far.", at: 5, end: 20, mic: true)
        try await waitUntil("final evaluated") { self.requests.sent.last?.draft == false }
        XCTAssertEqual(requests.sent.last?.recent.last?["text"], question)
        XCTAssertEqual(model.library.record?.segments.first?.offset, 5)
    }

    func testNVIDIAChangingOnlySentenceBreaksAtTheCutReusesTheCompletedPreview() async throws {
        let model = try await meeting()
        let previewText = "We have labeled queries. Time is limited. How would you evaluate retrieval?"
        let finalText = "We have labeled queries, time is limited, how would you evaluate retrieval?"
        requests.respond = { [answer] _ in "IDEA|" + answer }
        speak("We have labeled queries", at: 1, draft: true)
        preview(previewText, at: 1)
        try await waitUntil("preview processed") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertNil(model.coach.pin)
        speak(finalText, at: 1, end: 25, cut: true)
        feed.continuation.yield(.speech(.system, .quiet))
        speak("Yeah.", at: 26)
        try await waitUntil("confirmed answer and acknowledgment") {
            model.coach.online?.pending == false && model.library.record?.segments.count == 2
        }
        XCTAssertEqual(model.library.record?.segments.map(\.text), [finalText, "Yeah."])
        XCTAssertEqual(model.coach.pin?.question, finalText)
        XCTAssertEqual(requests.sent.map(\.utterance), [previewText])
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testIncomingStatementDoesNotWaitForSlowMicrophoneCoaching() async throws {
        let model = try await meeting()
        let block = Locked(true)
        defer { block.set(false) }
        let statement = "We can ship Friday."
        requests.respond = { input in
            if input.speaker == "You" {
                try await waitUntil("release microphone request") { !block.value }
                return "REFOCUS:IDEA|Wrap up now."
            }
            return "ASK|Who owns rollback?"
        }
        speak("The reports need reliable joins.", at: 1, mic: true)
        try await waitUntil("microphone busy") { self.requests.active == 1 }
        speak("We can", at: 5, draft: true)
        preview(statement, at: 5)
        try await waitUntil(timeout: .seconds(1), "unpunctuated opportunity bypasses slow microphone") { self.requests.sent.last?.utterance == statement }
        XCTAssertNil(model.coach.cue, "A provisional caller cannot display a cue")
        speak(statement, at: 5)
        try await waitUntil("confirmed statement") { model.coach.cue?.text == "Who owns rollback?" }
        block.set(false)
        try await waitUntil("microphone drained") { self.requests.active == 0 }
        XCTAssertEqual(requests.sent.count, 2)
        XCTAssertEqual(requests.peak, 2)
        XCTAssertEqual(model.coach.cue?.text, "Who owns rollback?")
    }

    func testConfirmedQuestionWithLeadingGreetingReusesThePreviewAtACut() async throws {
        let model = try await meeting()
        let raw = "Hello! " + question
        requests.respond = { [answer] _ in "IDEA|" + answer }
        speak("Hello! How would", at: 1, draft: true)
        preview(raw, at: 1)
        try await waitUntil("preview finished") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertNil(model.coach.pin)
        speak(raw, at: 1, end: 25, cut: true)
        feed.continuation.yield(.speech(.system, .quiet))
        try await waitUntil("confirmed wording") { model.coach.online?.pending == false }
        XCTAssertEqual(model.library.record?.segments.map(\.text), [raw])
        XCTAssertEqual(requests.sent.map(\.utterance), [question])
        XCTAssertEqual(model.coach.pin?.question, question)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testAdjacentQuestionsCannotRestoreTheOlderAnswerIfItArrivesLast() async throws {
        let model = try await meeting()
        let stalled = Locked(true)
        defer { stalled.set(false) }
        let followUp = "How would you measure latency?"
        let response = "Track the time to first useful text."
        requests.respond = { [question, answer] input in
            if input.utterance == question {
                try await waitUntil("finish the older response") { !stalled.value }
                return "IDEA|" + answer
            }
            return "IDEA|" + response
        }
        speak(question, at: 1, end: 3)
        try await waitUntil("first request active") { self.requests.active == 1 }
        speak(followUp, at: 3, end: 5, speaker: 2)
        try await waitUntil("next answer") { model.coach.online?.text == response && model.coach.online?.pending == false }
        stalled.set(false)
        try await waitUntil("older answer arrived") { self.requests.active == 0 }
        XCTAssertEqual(model.coach.pin?.question, followUp)
        XCTAssertEqual(model.coach.online?.text, response)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testOutOfOrderMicrophoneFinalCannotEvictAQueuedCallerOpportunity() async throws {
        let model = try await meeting()
        let blocked = Locked(true)
        defer { blocked.set(false) }
        let statement = "We can ship Friday."
        let note = "I reviewed the draft."
        requests.respond = { input in
            try await waitUntil("release both streams") { !blocked.value }
            return input.utterance == statement ? "ASK|Who owns rollback?" : "SKIP|"
        }
        speak("The team is preparing a draft.", at: 1)
        try await waitUntil("caller stream") { self.requests.active == 1 }
        speak("I am here.", at: 2, mic: true)
        try await waitUntil("both streams occupied") { self.requests.active == 2 }
        speak(statement, at: 8, end: 9)
        speak(note, at: 4, end: 6, mic: true)
        try await waitUntil("both pending turns recorded") { model.library.record?.segments.count == 4 }
        blocked.set(false)
        try await waitUntil(timeout: .seconds(1), "caller opportunity was considered") { model.coach.cue?.text == "Who owns rollback?" }
        try await waitUntil("streams drained") { self.requests.active == 0 }
        let report = requests.sent.filter { $0.utterance == statement }
        XCTAssertEqual(report.count, 1)
        XCTAssertEqual(report.first?.recent.last?["text"], note)
        XCTAssertEqual(requests.sent.filter { $0.utterance == note }.count, 1)
        XCTAssertEqual(requests.peak, 2)
    }

    func testReclassifiedEchoRetiresAnOlderRequestAfterAnotherStatementArrives() async throws {
        let model = try await meeting()
        let stalled = Locked(true)
        defer { stalled.set(false) }
        requests.respond = { [question, answer] input in
            guard input.speaker != "You", input.utterance == question else { return "SKIP|" }
            try await waitUntil("remove mistaken attribution") { !stalled.value }
            return "IDEA|" + answer
        }
        speak(question, at: 1.1, end: 3.1)
        try await waitUntil("question left") { self.requests.active == 1 }
        speak("The report is available.", at: 4, end: 5)
        speak(question, at: 1, end: 3, mic: true)
        try await waitUntil("earlier microphone confirmed") { model.library.record?.segments.count == 3 }
        stalled.set(false)
        try await waitUntil("latest statement processed") { self.requests.active == 0 && self.requests.sent.count > 1 }
        XCTAssertNil(model.coach.pin)
        XCTAssertNil(model.coach.online)
        XCTAssertNil(model.performance.stats[.opening])
    }

    func testCorrectionDuringCallerSpeechRefreshesTheRequestBeforeItsFirstDelta() async throws {
        let model = try await meeting()
        let correction = "Actually the team chose local storage."
        let updated = "Consider encryption for local storage."
        let blocked = Locked(true)
        defer { blocked.set(false) }
        requests.respond = { input in
            if input.speaker == "You" { return "SKIP|" }
            if input.recent.contains(where: { $0["text"] == correction }) { return "IDEA|" + updated }
            try await waitUntil("initial answer") { !blocked.value }
            return "IDEA|Choose a hosting region."
        }
        speak("What matters for the storage decision?", at: 1, end: 15)
        try await waitUntil("caller in flight") { self.requests.active == 1 }
        speak(correction, at: 8, end: 12, mic: true)
        try await waitUntil("microphone finalized") { model.library.record?.segments.count == 2 }
        blocked.set(false)
        try await waitUntil("question answered") { model.coach.online?.pending == false }
        XCTAssertEqual(model.coach.online?.text, updated)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testRoughCallerDraftCannotReplaceTheFullerPreviewWithItsShorterPrefix() async throws {
        let model = try await meeting()
        let opening = "How should we evaluate whether the retriever returns the right"
        let complete = opening + " documents?"
        requests.respond = { [answer] _ in "IDEA|" + answer }
        speak("How should we", at: 1, draft: true)
        preview(complete, at: 1)
        try await waitUntil("fuller preview prepared") { model.performance.stats[.completion]?.count == 1 }
        speak(opening + " document?", at: 1, draft: true)
        try await waitUntil("rough draft") { model.library.record?.segments.last?.text == opening + " document?" }
        XCTAssertNil(model.coach.pin)
        speak(complete, at: 1)
        try await waitUntil("confirmed answer") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [complete])
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testPanelSignalsTheListenerWithoutAttachingGuestOrProfileNames() async throws {
        let model = try await meeting()
        model.library.settings.name = "Robin Example"
        model.invite = .init(id: "panel", title: "Private presentation", start: .now, end: .now.addingTimeInterval(600),
                             guests: ["Kai Park", "Ana Fox"])
        let directed = "Robin, walk us through how to check a release and how to handle failures."
        speak("Kai, could you explain the rollout plan?", at: 1)
        speak("How do the checks work?", at: 6)
        try await waitUntil("unnamed question") { self.requests.sent.last?.utterance == "How do the checks work?" }
        speak(directed, at: 10)
        try await waitUntil("addressed question") { self.requests.sent.last?.utterance == directed }
        speak("That depends on the deployment.", at: 15, mic: true)
        try await waitUntil("microphone reply") { self.requests.sent.last?.speaker == "You" }
        XCTAssertEqual(requests.sent.map(\.recipient), ["unconfirmed", "listener", nil])
        let shared = requests.prefixes + requests.sent.flatMap { [$0.utterance] + $0.recent.flatMap(\.values) }
        for name in ["Example", "Kai", "Ana", "Private presentation"] {
            XCTAssertFalse(shared.contains { $0.contains(name) })
        }
        XCTAssertEqual(model.library.record?.segments.count, 4)
    }

    func testOverlappingDraftsNeverScheduleGuidanceOrBecomeFollowUpEvidence() async throws {
        let model = try await meeting()
        let mixed = "What is the current timeline for delivering the project"
        speak(mixed, at: 1, speaker: nil, overlap: true, draft: true)
        speak(mixed + " to customers", at: 1, speaker: nil, overlap: true, draft: true)
        speak("What is the project?", at: 1, speaker: nil, overlap: true)
        speak("Never mind, that is already settled.", at: 6)
        speak(question, at: 10, speaker: 2)
        try await waitUntil("question after overlap") { self.requests.sent.last?.utterance == self.question }
        XCTAssertEqual(requests.sent.map(\.utterance), [question])
        XCTAssertEqual(requests.sent.first?.recent.count, 0)
        XCTAssertEqual(requests.sent.first?.speaker, "Speaker 2")
        XCTAssertEqual(model.library.record?.segments.first?.overlap, true)
        XCTAssertEqual(model.library.record?.segments.count, 3)
    }

    func testLateGuestAddressProtectsTheEntireDraftBeforeItsPrefixIsSubmitted() async throws {
        let model = try await meeting()
        model.invite = .init(id: "panel", title: "Review", start: .now, end: .now.addingTimeInterval(600), guests: ["Kai Park"])
        let phrase = "Could you please describe the full deployment and rollback plan"
        speak(phrase, at: 1, draft: true)
        speak(phrase + " Kai?", at: 1, draft: true)
        speak(phrase + " Kai?", at: 1)
        try await waitUntil("guest question settled") { model.library.record?.segments.last?.final == true }
        speak(question, at: 8)
        try await waitUntil("next question") { self.requests.sent.last?.utterance == self.question }
        XCTAssertEqual(requests.sent.map(\.utterance), [question])
        XCTAssertEqual(requests.sent.last?.recent.count, 0)
    }

    func testAppleRevisedRangeCanMoveEarlierTwiceWithoutDuplicatingTheProvisionalRow() async throws {
        let model = try await meeting()
        speak("Try the", at: 4, end: 8, draft: true, revised: true)
        speak("Try the next version", at: 1, end: 6, draft: true, revised: true)
        speak("Try the next version.", at: 1, end: 3, revised: true)
        try await waitUntil("Apple confirmation") { model.library.record?.segments.last?.final == true }
        XCTAssertEqual(model.library.record?.segments.count, 1)
        XCTAssertEqual(model.library.record?.segments.first?.offset, 1)
        XCTAssertEqual(model.library.record?.segments.first?.final, true)
        XCTAssertEqual(model.library.record?.segments.first?.text, "Try the next version.")
    }

    func testEmptyRetractionUsesTheLatestAppleStartEvenWhenItsRangeIsEmpty() async throws {
        let model = try await meeting()
        speak("Possible draft", at: 4, end: 7, draft: true, revised: true)
        speak("Updated draft", at: 1, end: 6, draft: true, revised: true)
        speak("", at: 1, end: 1, draft: true, revised: true)
        speak(question, at: 8, end: 11, revised: true)
        try await waitUntil("next confirmed speech") { self.requests.sent.last?.utterance == self.question }
        XCTAssertEqual(model.library.record?.segments.map(\.text), [question])
        XCTAssertEqual(requests.sent.last?.recent.count, 0)
    }

    func testDiscardingAQueuedPreviewDoesNotRestartAtAPreviouslySharedPrefix() async throws {
        let model = try await meeting()
        let first = "The new deployment has a detailed release plan for each system"
        let prefix = "and we test each"
        let longer = prefix + " system before making it available to all users"
        let release = Locked(false)
        defer { release.set(true) }
        requests.respond = { [answer] input in
            if input.utterance == first + " " + longer {
                try await waitUntil("release the previous checkpoint") { release.value }
            }
            return input.draft ? "SKIP|" : "IDEA|" + answer
        }
        speak(first, at: 1, end: 25, cut: true)
        feed.continuation.yield(.speech(.system, .continuing))
        speak(prefix, at: 25, draft: true)
        speak(longer, at: 25, draft: true)
        try await waitUntil("first checkpoint") { model.performance.stats[.completion]?.count == 1 }
        speak(longer + " as", at: 25, draft: true)
        try await waitUntil("second checkpoint active") { self.requests.active == 1 }
        preview(prefix + " deployment before launch.", at: 25)
        speak(longer + " as part", at: 25, draft: true)
        try await waitUntil("different suffix invalidates the queued preview") { model.library.record?.segments.last?.text == longer + " as part" }
        release.set(true)
        try await waitUntil("old check drained") { self.requests.active == 0 }
        let final = longer + " as part of the release. How should we evaluate it?"
        speak(final, at: 25, end: 36)
        try await waitUntil("final answered") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [prefix, longer, final].map { first + " " + $0 })
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }
}
