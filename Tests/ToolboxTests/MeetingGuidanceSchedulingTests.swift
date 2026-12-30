import XCTest
@testable import Toolbox

@MainActor
final class MeetingGuidanceSchedulingTests: MeetingCoachingTestCase {
    func testAWordSplitAcrossDeltasDoesNotStartTheClockEarly() {
        var opening = MeetingAnswerOpening()
        let lead = "Compare results against a fixed"
        opening.observe(lead, at: 680, complete: false)
        XCTAssertNil(opening.delay(since: 0))
        opening.observe(lead + " ref", at: 790, complete: false)
        opening.observe(lead + " reference", at: 800, complete: false)
        opening.observe(lead + " reference set", at: 950, complete: false)
        opening.observe(lead + " reference set of documents.", at: 1_200, complete: true)
        XCTAssertEqual(opening.delay(since: 0), 800)
        var short = MeetingAnswerOpening()
        short.observe("Verify ownership.", at: 40, complete: false)
        short.observe("Verify ownership.", at: 140, complete: true)
        XCTAssertEqual(short.delay(since: 0), 140)
    }

    func testWaitFromSpeechIsRoundedOnlyOnceAtTheTarget() {
        var opening = MeetingAnswerOpening()
        opening.observe("Check authorization.", at: 1_799.02, complete: true)
        XCTAssertEqual(opening.delay(since: 1_100.51), 699)
        XCTAssertEqual(opening.delay(since: 1_000), 799)
    }

    func testLiveRunMeasuresTimedAnswersOverTheWholeRunAndClearsOnRestart() {
        let report = MeetingPerformance()
        report.recordLiveAnswer(799)
        report.recordLiveAnswer(800)
        report.recordLiveAnswer(-1)
        for _ in 0..<256 { report.recordLiveAnswer(850) }
        XCTAssertEqual(report.liveAnswers.timed, 258)
        XCTAssertEqual(report.liveAnswers.under800, 1)
        report.begin()
        XCTAssertEqual(report.liveAnswers.timed, 0)
        XCTAssertEqual(report.liveAnswers.under800, 0)
    }

    func testVisibleStreamingAnswerIsHandledOnlyWhilePresentAndNeverBecomesEvidence() async throws {
        let model = try await meeting()
        let streaming = Locked(true)
        defer { streaming.set(false) }
        requests.stream = { [question, answer] input, update in
            guard input.utterance == question else { await update("SKIP|"); return 1 }
            await update("IDEA|" + answer)
            try await waitUntil("withdraw the preview") { !streaming.value }
            await update("IDEA|" + answer + "|invalid")
            return 2
        }
        speak(question, at: 1, end: 4)
        try await waitUntil("first point is visible") { model.coach.online?.pending == true }
        speak("I would start with the current search results.", at: 5, end: 7, mic: true)
        try await waitUntil("listener checked during streaming") { model.performance.stats[.completion]?.count == 1 }
        let during = try XCTUnwrap(requests.sent.last)
        let citation = try XCTUnwrap(during.activeQuestion)
        XCTAssertEqual(during.handled, [citation: "Answer"])
        XCTAssertEqual(during.recent.compactMap { $0["text"] }, [question])
        XCTAssertEqual(model.performance.liveAnswers.timed, 0)
        streaming.set(false)
        try await waitUntil("failed validation removed the draft") { model.coach.online == nil }
        speak("How should I compare the two systems?", at: 8, end: 10)
        try await waitUntil("follow-up checked") { model.performance.stats[.completion]?.count == 3 }
        let after = try XCTUnwrap(requests.sent.last)
        XCTAssertTrue(after.recent.contains { $0["text"] == question })
        XCTAssertNil(after.activeQuestion)
        XCTAssertNil(after.handled)
        XCTAssertEqual(model.performance.liveAnswers.timed, 0)
    }

    func testWithdrawnAnswerWithSixVisibleWordsDoesNotCountAsAnOpening() async throws {
        let model = try await meeting()
        let submitted = Locked(false)
        let reading = Locked(true)
        defer { reading.set(false) }
        requests.stream = { _, update in
            let text = "IDEA|Compare results against a fixed reference"
            await update(text)
            submitted.set(true)
            try await waitUntil("read the partial answer") { !reading.value }
            await update(text + "|invalid")
            return 2
        }
        speak(question, at: 5, end: 8)
        try await waitUntil("visible six-word draft") { submitted.value && model.coach.online?.pending == true }
        XCTAssertNil(model.performance.stats[.opening])
        reading.set(false)
        try await waitUntil("invalid answer withdrawn") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertNil(model.coach.online)
        XCTAssertNil(model.performance.stats[.opening])
        XCTAssertNil(model.performance.stats[.cloudEndToEnd])
        XCTAssertNil(model.performance.stats[.liveAfterDelta])
        XCTAssertEqual(model.performance.liveAnswers.timed, 0)
    }

    func testASecondDecisionTagDoesNotLeakIntoTheVisibleAnswer() async throws {
        let model = try await meeting()
        let line = "Check the result on a separate set."
        let submitted = Locked(false)
        let reading = Locked(true)
        defer { reading.set(false) }
        requests.stream = { _, update in
            let prefix = "IDEA|" + line
            await update(prefix)
            await update(prefix + "IDE")
            await update(prefix + "IDEA")
            submitted.set(true)
            try await waitUntil("inspect the first decision") { !reading.value }
            await update(prefix + "IDEA|Another decision.")
            return 4
        }
        speak(question, at: 5, end: 8)
        try await waitUntil("the next decision label arrived") { submitted.value }
        XCTAssertEqual(model.coach.online?.text, line)
        reading.set(false)
        try await waitUntil("the invalid response is withdrawn") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertNil(model.coach.online)
        XCTAssertEqual(model.performance.liveAnswers.timed, 0)
        requests.stream = nil
        speak("Can you explain the comparison?", at: 11)
        try await waitUntil("follow-up checked") { model.performance.stats[.completion]?.count == 2 }
        let next = try XCTUnwrap(requests.sent.last)
        XCTAssertTrue(next.recent.contains { $0["text"] == question })
        XCTAssertNil(next.handled, "A rejected draft must not mark the earlier question answered")
    }

    func testLatencyBreakdownCountsOneOpeningAndExcludesSilenceAndWithdrawnPreviews() async throws {
        let model = try await meeting()
        let first = "Can you explain this?"
        requests.stream = { [answer] input, update in
            if input.speaker == "You" { await update("SKIP|"); return 1 }
            await update("IDEA|")
            await update("IDEA|Use labeled")
            await update("IDEA|" + answer)
            return 3
        }
        speak("The team has proposed an idea.", at: 1, mic: true)
        try await waitUntil("silent decision") { model.performance.stats[.completion]?.count == 1 }
        speak("Can you", at: 5, draft: true)
        preview(first, at: 5)
        try await waitUntil("draft ready") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertNil(model.performance.stats[.liveFirstDelta])
        XCTAssertNil(model.performance.stats[.liveAfterDelta])
        speak(question, at: 5, end: 8)
        try await waitUntil("the replacement answer was published") { model.coach.online?.pending == false }
        let stats = model.performance.stats
        XCTAssertEqual(stats[.liveFirstDelta]?.count, 1)
        XCTAssertEqual(stats[.liveAfterDelta]?.count, 1)
        XCTAssertEqual(model.performance.liveAnswers.timed, 1)
        XCTAssertEqual(model.performance.liveAnswers.under800, 0)
        let waiting = try XCTUnwrap(stats[.liveFirstDelta]?.worst)
        let remaining = try XCTUnwrap(stats[.liveAfterDelta]?.worst)
        XCTAssertLessThanOrEqual(waiting + remaining, try XCTUnwrap(stats[.opening]?.worst))
        model.performance.begin()
        XCTAssertNil(model.performance.stats[.liveFirstDelta])
        XCTAssertNil(model.performance.stats[.liveAfterDelta])
    }

    func testRevisedMicrophoneDraftDoesNotResendAnAlreadyCheckedOpening() async throws {
        let model = try await meeting()
        let opening = "I would keep a table with its headers and split"
        let longer = opening + " prose at section or paragraph boundaries."
        let revised = opening + " pros at section or paragraph boundaries"
        let complete = longer + " Then compare the retrieval results."
        speak("I would", at: 2, mic: true, draft: true)
        preview(opening, at: 2, mic: true)
        try await waitUntil("opening checked") { model.performance.stats[.completion]?.count == 1 }
        preview(longer, at: 2, mic: true)
        try await waitUntil("full phrase checked") { model.performance.stats[.completion]?.count == 2 }
        speak(revised, at: 2, mic: true, draft: true)
        try await waitUntil("revised draft reached the conversation") { model.library.record?.segments.last?.text == revised }
        speak(complete, at: 2, mic: true)
        try await waitUntil("final words considered") { self.requests.sent.last?.utterance == complete }
        XCTAssertEqual(requests.sent.map(\.utterance), [opening, longer, complete])
    }

    func testDroppingAQualifierRechecksTheShorterClaimOnItsOwn() async throws {
        let model = try await meeting()
        let changed = "A stack always removes the oldest item first"
        let original = changed + " is a misconception."
        requests.respond = { input in
            input.utterance == changed ? "CORRECT:IDEA|" + changed + "|A stack removes the newest item first." : "SKIP|"
        }
        speak("A stack", at: 2, mic: true, draft: true)
        preview(original, at: 2, mic: true)
        try await waitUntil("original qualification checked") { model.performance.stats[.completion]?.count == 1 }
        speak(changed, at: 2, mic: true, draft: true)
        speak(changed + " in", at: 2, mic: true, draft: true)
        try await waitUntil(timeout: .seconds(1), "new assertion checked without the qualifier") { model.coach.cue?.kind == .correction }
        XCTAssertEqual(requests.sent.map(\.utterance), [original, changed])
    }

    func testShorterMicrophoneRevisionWithNewEvidenceCanStillTriggerACorrection() async throws {
        let model = try await meeting()
        let original = "I would start with a stable reference set and compare the results across all the languages we support."
        let change = "Precision and recall always mean exactly the same thing"
        let cue = "Precision measures relevance among results. Recall measures coverage."
        requests.respond = { input in input.utterance == change ? "CORRECT:IDEA|" + change + "|" + cue : "SKIP|" }
        speak("I would", at: 2, mic: true, draft: true)
        preview(original, at: 2, mic: true)
        try await waitUntil("original claim considered") { model.performance.stats[.completion]?.count == 1 }
        speak(change, at: 2, mic: true, draft: true)
        speak(change + " here", at: 2, mic: true, draft: true)
        try await waitUntil("new evidence reaches the coach before the final") { model.coach.cue?.text == cue }
        XCTAssertEqual(requests.sent.map(\.utterance), [original, change])
    }

    func testImpliedRequestCanPassItsStalledPrefixWithoutPublishingBeforeConfirmation() async throws {
        let model = try await meeting()
        let block = Locked(true)
        defer { block.set(false) }
        let opening = "The team wants to put a new model in front of everyone tomorrow."
        let complete = opening + " I need a safer way to roll it out."
        let followUp = "I also need a way to choose a rollback threshold."
        let next = "Use a threshold based on the current error rate."
        requests.respond = { [answer] input in
            if input.utterance == complete { return "IDEA|" + answer }
            if input.utterance == followUp { return "IDEA|" + next }
            try await waitUntil("earlier incomplete statement") { !block.value }
            return "IDEA|Roll out the new model to everyone."
        }
        speak("The team", at: 2, draft: true)
        preview(opening, at: 2)
        try await waitUntil("partial statement is running") { self.requests.active == 1 }
        preview(complete, at: 2)
        try await waitUntil(timeout: .seconds(1), "implied request bypasses its obsolete prefix") {
            model.performance.stats[.completion]?.count == 1
        }
        XCTAssertNil(model.coach.online)
        speak(complete, at: 2)
        try await waitUntil("the confirmed wording promotes its own result") { model.coach.online?.text == self.answer }
        XCTAssertEqual(model.performance.stats[.liveFirstDelta]?.count, 1)
        XCTAssertEqual(model.performance.stats[.liveAfterDelta]?.count, 1)
        speak(followUp, at: 11)
        try await waitUntil(timeout: .seconds(1), "next turn can use the free slot") { model.coach.online?.text == next }
        block.set(false)
        try await waitUntil("stalled prefix drained") { self.requests.active == 0 }
        XCTAssertEqual(requests.sent.map(\.utterance), [opening, complete, followUp])
        XCTAssertEqual(model.coach.online?.text, next)
        XCTAssertEqual(requests.peak, 2)
    }

    func testCallerCanReplaceAnObsoletePrefixWhileTheMicrophoneIsBusy() async throws {
        let model = try await meeting()
        let block = Locked(true)
        defer { block.set(false) }
        let opening = "The table is a little unusual."
        let revised = opening + " The headings keep getting separated from the rows."
        let mic = "The team has been reviewing a few documents."
        requests.respond = { [answer] input in
            if input.utterance == revised { return "IDEA|" + answer }
            try await waitUntil("release older observations") { !block.value }
            return "SKIP|"
        }
        speak(mic, at: 1, mic: true)
        try await waitUntil("microphone is active") { self.requests.active == 1 }
        speak("The table", at: 7, draft: true)
        preview(opening, at: 7)
        try await waitUntil("both streams occupied") { self.requests.active == 2 }
        preview(revised, at: 7)
        try await waitUntil(timeout: .seconds(1), "updated caller preview prepared") {
            model.performance.stats[.completion]?.count == 1
        }
        XCTAssertNil(model.coach.online)
        XCTAssertEqual(requests.active, 1)
        speak(revised, at: 7)
        try await waitUntil("only the revised result appears") { model.coach.online?.text == self.answer }
        block.set(false)
        try await waitUntil("both streams drained") { self.requests.active == 0 }
        XCTAssertEqual(requests.sent.map(\.utterance), [mic, opening, revised])
        XCTAssertEqual(requests.peak, 2)
    }

    func testFinalCorrectionCanPassAStalledContradictoryPreview() async throws {
        try await confirmQueuedRevision(busyMicrophone: false)
    }

    func testFinalCorrectionCanReclaimTheObsoleteStreamWhenBothAreBusy() async throws {
        try await confirmQueuedRevision(busyMicrophone: true)
    }

    private func confirmQueuedRevision(busyMicrophone: Bool) async throws {
        let model = try await meeting()
        let block = Locked(true)
        defer { block.set(false) }
        let early = "The release date is changing and the plan is ready."
        let corrected = "The release date is changing and I need a safer rollout."
        let mic = "The steering group reviewed the latest plan."
        requests.respond = { [answer] input in
            if input.utterance == corrected { return "IDEA|" + answer }
            try await waitUntil("release older work") { !block.value }
            return "SKIP|"
        }
        if busyMicrophone {
            speak(mic, at: 1, mic: true)
            try await waitUntil("microphone stream occupied") { self.requests.active == 1 }
        }
        speak("The release", at: 7, draft: true)
        preview(early, at: 7)
        try await waitUntil("stalled preview") { self.requests.sent.last?.utterance == early }
        preview(corrected, at: 7)
        try await waitUntil("correction is still provisional") { model.library.record?.segments.last?.text == corrected }
        XCTAssertEqual(requests.sent.last?.utterance, early)
        speak(corrected, at: 7)
        try await waitUntil(timeout: .seconds(1), "confirmed revision bypassed its own stale preview") { model.coach.online?.text == self.answer }
        block.set(false)
        try await waitUntil("older work drained") { self.requests.active == 0 }
        XCTAssertEqual(requests.sent.map(\.utterance), (busyMicrophone ? [mic] : []) + [early, corrected])
        XCTAssertEqual(requests.peak, 2)
        XCTAssertEqual(model.coach.online?.text, answer)
    }

    func testRevisedClaimReturningAfterWithdrawalCanGetACorrection() async throws {
        let model = try await meeting()
        let wrong = "Precision and recall always mean exactly the same thing"
        let correction = "Precision concerns returned results. Recall concerns all relevant results."
        requests.respond = { _ in "CORRECT:IDEA|" + wrong + "|" + correction }
        speak("Precision and", at: 2, mic: true, draft: true)
        preview(wrong, at: 2, mic: true)
        try await waitUntil("first correction") { model.coach.cue?.text == correction }
        speak("The measurements differ.", at: 2, mic: true, draft: true)
        try await waitUntil("obsolete correction withdrawn") { model.coach.cue == nil }
        speak(wrong, at: 2, mic: true, draft: true)
        speak(wrong + " in", at: 2, mic: true, draft: true)
        try await waitUntil(timeout: .seconds(1), "returning assertion checked on its own evidence") { model.coach.cue?.text == correction }
        XCTAssertEqual(requests.sent.map(\.utterance), [wrong, wrong])
    }

    func testAConfirmedMicrophoneMistakeDoesNotWaitForAnObsoleteHypothesis() async throws {
        let model = try await meeting()
        let earlier = "Precision and recall are related."
        let mistaken = "Precision and recall are identical."
        let blocked = Locked(true)
        defer { blocked.set(false) }
        requests.respond = { input in
            if input.utterance == mistaken {
                return "CORRECT:IDEA|" + mistaken + "|Precision uses returned results. Recall uses all relevant results."
            }
            try await waitUntil("release the superseded hypothesis") { !blocked.value }
            return "SKIP|"
        }
        speak("Precision", at: 2, mic: true, draft: true)
        preview(earlier, at: 2, mic: true)
        try await waitUntil("first interpretation in flight") { self.requests.active == 1 }
        speak(mistaken, at: 2, mic: true)
        try await waitUntil(timeout: .seconds(1), "current mistake corrected") { model.coach.cue?.kind == .correction }
        blocked.set(false)
        try await waitUntil("first interpretation drained") { self.requests.active == 0 }
        XCTAssertEqual(requests.sent.map(\.utterance), [earlier, mistaken])
        XCTAssertEqual(model.coach.cue?.kind, .correction)
        XCTAssertEqual(requests.peak, 2)
    }

    func testMicCorrectionCanPassTwoCallerChecksWhileKeepingTheCurrentOne() async throws {
        let model = try await meeting()
        let early = "The pilot is ready."
        let full = early + " We need a plan to evaluate the results."
        let wrong = "Precision and recall are identical."
        let block = Locked(true)
        defer { block.set(false) }
        requests.respond = { [answer] input in
            if input.utterance == wrong { return "CORRECT:IDEA|" + wrong + "|Precision and recall use different denominators." }
            try await waitUntil("caller work released") { !block.value }
            return "IDEA|" + answer
        }
        speak("The pilot", at: 1, draft: true)
        preview(early, at: 1)
        try await waitUntil("first caller check") { self.requests.active == 1 }
        preview(full, at: 1)
        try await waitUntil("both caller checks") { self.requests.active == 2 }
        speak(full, at: 1, end: 5)
        speak(wrong, at: 7, end: 10, mic: true)
        try await waitUntil(timeout: .seconds(1), "correction bypasses the retired request") { model.coach.cue != nil }
        XCTAssertNil(model.coach.online)
        block.set(false)
        try await waitUntil("confirmed answer still available") { model.coach.online?.text == self.answer }
        XCTAssertEqual(requests.sent.map(\.utterance), [early, full, wrong])
        XCTAssertEqual(requests.peak, 2)
    }

    func testPromotedRoughPrefixCanPassAnOlderStalledCheck() async throws {
        let model = try await meeting()
        let early = "We have a long list of candidates."
        let middle = early + " We need an objective score."
        let complete = middle + " A decision rule for a fair comparison would help."
        let block = Locked(true)
        defer { block.set(false) }
        requests.respond = { [answer] input in
            if input.utterance == early { try await waitUntil("first checkpoint") { !block.value } }
            return input.utterance == complete ? "IDEA|" + answer : "SKIP|"
        }
        speak("We have", at: 1, draft: true)
        preview(early, at: 1)
        try await waitUntil("stalled caller") { self.requests.active == 1 }
        preview(middle, at: 1)
        try await waitUntil("longer preview processed") { model.performance.stats[.completion]?.count == 1 }
        speak(complete, at: 1, draft: true)
        speak(complete + " Well", at: 1, draft: true)
        try await waitUntil("new rough checkpoint queued") { model.library.record?.segments.last?.text == complete + " Well" }
        XCTAssertEqual(requests.sent.count, 2)
        speak(complete, at: 1)
        try await waitUntil(timeout: .seconds(1), "final no longer treated as a rough prefix") { model.coach.online?.text == self.answer }
        XCTAssertEqual(requests.sent.map(\.utterance), [early, middle, complete])
    }

    func testUsageErrorDuringCancellationStillStopsTheCurrentApproval() async throws {
        let model = try await meeting()
        let early = "We have a first version."
        let revision = early + " We need to make it safer."
        let block = Locked(true)
        defer { block.set(false) }
        requests.respond = { input in
            do { try await waitUntil("cancel the obsolete streaming request") { !block.value } }
            catch is CancellationError where input.utterance == early {
                var stream = MeetingStream()
                _ = try stream.accept(#"data: {"type":"error","status":400,"code":"rate_limit_exceeded"}"#)
                _ = try stream.accept("")
            }
            return "SKIP|"
        }
        speak("We reviewed the plans before the meeting.", at: 1, mic: true)
        try await waitUntil("mic work active") { self.requests.active == 1 }
        speak("We have", at: 5, draft: true)
        preview(early, at: 5)
        try await waitUntil("early caller work active") { self.requests.active == 2 }
        preview(revision, at: 5)
        try await waitUntil(timeout: .seconds(1), "usage failure stops sharing") { !model.assistantOn && model.assistantIssue != nil }
        XCTAssertFalse(requests.sent.contains { $0.utterance == revision })
        XCTAssertEqual(model.phase, .live)
    }
}
