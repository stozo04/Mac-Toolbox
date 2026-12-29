import XCTest
@testable import Toolbox

@MainActor
final class MeetingContinuousTests: MeetingCoachingTestCase {
    func testOrdinaryAppleRevisedTimeNVIDIABeforeCutAndNoLaterFinal() async throws {
        let model = try await meeting()
        requests.respond = { [answer] _ in "IDEA|" + answer }
        speak("How would you", at: 1.2, speaker: nil, draft: true, revised: true)
        speak(question, at: 1, end: 3, speaker: nil, revised: true)
        try await waitUntil("Apple answer") { model.coach.online?.pending == false }
        speak(question, at: 5, end: 28.35)
        try await waitUntil("normal NVIDIA answer") { model.coach.pin?.offset == 5 && model.coach.online?.pending == false }
        speak(question, at: 30, end: 54, cut: true)
        try await waitUntil("cut without a later final") { model.coach.pin?.offset == 30 && model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.utterance), Array(repeating: question, count: 3))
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
        XCTAssertEqual(requests.sent.map(\.utterance), [parts.joined(separator: " ")])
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
        XCTAssertEqual(requests.sent.first?.utterance, "The document index was refreshed yesterday.")
        XCTAssertNil(model.coach.pin)
        XCTAssertNil(model.coach.cue)
        speak("The next topic is search.", at: 36, end: 60, cut: true)
        speak(question, at: 60, speaker: 2)
        try await waitUntil("second speaker considered") { self.requests.sent.last?.utterance == self.question }
        let input = try XCTUnwrap(requests.sent.last)
        XCTAssertEqual(input.speaker, "Speaker 2")
        XCTAssertTrue(input.recent.contains { $0["speaker"] == "Speaker 1" && $0["text"]?.contains("topic is search") == true })
        XCTAssertEqual(model.library.record?.segments.map(\.speaker), [1, 1, 1, 2])
    }

    func testStableMicrophoneCorrectionKeepsPinAndNeverBecomesEvidence() async throws {
        let model = try await meeting()
        let cue = "Precision measures relevance among returned items. Recall measures coverage."
        requests.respond = { [answer] turn in turn.speaker == "You" ? "CORRECT:IDEA|Precision and recall always mean exactly the same thing|" + cue : "IDEA|" + answer }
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
        try await waitUntil("microphone final considered") { self.requests.sent.last?.utterance.contains("labeled data") == true }
        XCTAssertNil(model.coach.cue)
        XCTAssertEqual(model.coach.online?.text, answer)
        speak("Why that metric?", at: 36, speaker: 2)
        try await waitUntil("follow-up") { self.requests.sent.last?.utterance == "Why that metric?" }
        let recent = try XCTUnwrap(requests.sent.last).recent.compactMap { $0["text"] }.joined()
        XCTAssertTrue(recent.contains(phrase))
        XCTAssertFalse(recent.contains(answer))
        XCTAssertFalse(recent.contains(cue))
        XCTAssertFalse(model.library.record?.segments.contains { $0.text.contains(cue) } == true)
    }

    func testInterruptionWhileCallerContinuesNeverSettlesTheFirstHalf() async throws {
        let model = try await meeting()
        requests.respond = { [answer] input in input.speaker == "You" ? "SKIP|" : "IDEA|" + answer }
        let opening = "What should we measure"
        speak(opening, at: 1, end: 25, cut: true)
        feed.continuation.yield(.speech(.system, .continuing))
        speak("Yeah.", at: 25.1, mic: true)
        speak("I just switched screens.", at: 25.3, end: 26, mic: true)
        try await waitUntil("interruption considered") { self.requests.sent.contains { $0.speaker == "You" } }
        XCTAssertTrue(requests.sent.allSatisfy { $0.speaker == "You" })
        XCTAssertNil(model.coach.pin)
        speak("for the retrieval step before generation?", at: 25, end: 28)
        try await waitUntil("complete question answered") { model.coach.online?.pending == false }
        let expected = "What should we measure for the retrieval step before generation?"
        XCTAssertEqual(requests.sent.filter { $0.speaker != "You" }.map(\.utterance), [expected])
        XCTAssertEqual(model.coach.pin?.question, expected)
        XCTAssertEqual(model.library.record?.segments.map(\.offset), [1, 25.1, 25.3, 25])
        XCTAssertEqual(model.library.displayedTurns.map(\.offset), [1, 25, 25.3])
    }

    func testDelayedQuestionAfterAcknowledgmentAndEmptyContinuation() async throws {
        let model = try await meeting()
        requests.respond = { [answer] _ in "IDEA|" + answer }
        speak("Yeah.", at: 26, speaker: 2)
        speak(question, at: 1, end: 25, cut: true)
        try await waitUntil("earlier question survives late final") { model.coach.pin?.offset == 1 && model.coach.online?.pending == false }
        speak("What is the new budget?", at: 29, end: 53, cut: true)
        feed.continuation.yield(.speech(.system, .continuing))
        speak("unconfirmed noise", at: 53, cut: true, speaker: nil, draft: true)
        try await waitUntil("the empty decoder result still ends speech") { model.coach.pin?.offset == 29 && model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [question, "What is the new budget?"])
        XCTAssertEqual(model.performance.stats[.opening]?.count, 2)
    }

    func testCorrectedDraftAndUnaddressedStatementsRespectNamePreference() async throws {
        let model = try await meeting()
        model.library.settings.requireName = true
        model.library.settings.name = "Robin"
        let cue = "Precision measures relevance among returned results."
        requests.respond = { input in input.speaker == "You" ? "CORRECT:IDEA|Precision and recall are the same thing|" + cue : "SKIP|" }
        speak("Actually the cutoff moved to Wednesday.", at: 1)
        speak("When is the cutoff?", at: 3)
        speak("Robin, when is the cutoff?", at: 5)
        try await waitUntil("named question") { self.requests.sent.last?.utterance.hasPrefix("Robin") == true }
        let recent = try XCTUnwrap(requests.sent.last).recent
        XCTAssertTrue(recent.contains { $0["text"]?.contains("Wednesday") == true })
        XCTAssertFalse(recent.contains { $0["text"] == "When is the cutoff?" })
        speak("Precision and recall", at: 10.4, mic: true, draft: true, revised: true)
        speak("Precision and recall are the same thing.", at: 10, mic: true, revised: true)
        try await waitUntil("revised row received a correction") { model.coach.cue?.text == cue }
        XCTAssertEqual(model.library.record?.segments.last?.offset, 10.4)
    }

    func testConfirmedPreviewIsReusedButNewQualifierRequiresAnUpdatedDecision() async throws {
        let model = try await meeting()
        requests.respond = { [answer] input in
            "IDEA|" + (input.utterance.contains("multilingual") ? "Break down every measure by language." : answer)
        }
        speak("How would", at: 3, draft: true)
        preview(question, at: 3)
        try await waitUntil("early decision finished") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertNil(model.coach.pin)
        XCTAssertNil(model.performance.stats[.cloudFinished])
        speak(question, at: 3, end: 5)
        try await waitUntil("one promoted preview") { model.coach.online?.text == self.answer }
        XCTAssertEqual(requests.sent.count, 1)
        XCTAssertEqual(model.performance.stats[.cloudFinished]?.count, 1)
        speak("How would", at: 20, draft: true)
        preview(question, at: 20)
        try await waitUntil("second tentative decision") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(model.coach.pin?.offset, 3)
        speak(question, at: 20, end: 44, cut: true)
        feed.continuation.yield(.speech(.system, .continuing))
        speak("Specifically for multilingual results?", at: 44)
        try await waitUntil("answer accounts for qualifier") {
            model.coach.online?.text == "Break down every measure by language." && model.coach.online?.pending == false
        }
        XCTAssertEqual(requests.sent.map(\.draft), [true, true, false])
        XCTAssertEqual(requests.sent.last?.utterance, question + " Specifically for multilingual results?")
        XCTAssertEqual(model.performance.stats[.opening]?.count, 2)
        XCTAssertEqual(model.coach.pin?.offset, 20)
    }

    func testLateMicrophoneFinalRefreshesAPreparedFollowUp() async throws {
        let model = try await meeting()
        let followUp = "How would that reduce support costs?"
        let reply = "I suggested a cache instead."
        requests.respond = { input in
            if input.speaker == "You" { return "SKIP|" }
            return input.recent.contains { $0["text"] == reply } ? "IDEA|Explain the cache hit rate." : "IDEA|Discuss hosting costs."
        }
        speak("How would that", at: 12, draft: true)
        preview(followUp, at: 12)
        try await waitUntil("prepared without the delayed microphone") { model.performance.stats[.completion]?.count == 1 }
        speak(reply, at: 5, end: 10, mic: true)
        try await waitUntil("actual reply available") { model.performance.stats[.completion]?.count == 2 }
        speak(followUp, at: 12)
        try await waitUntil("new context used") { model.coach.online?.text == "Explain the cache hit rate." && model.coach.online?.pending == false }
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        XCTAssertFalse(try XCTUnwrap(requests.sent.last).recent.contains { $0["text"] == "Discuss hosting costs." })
    }

    func testLaterDirectionPreemptsAStalledDecisionWithoutLosingTheNewPin() async throws {
        let model = try await meeting()
        let gate = Locked(false)
        requests.respond = { [answer] input in
            if input.speaker == "You" {
                try await waitUntil("let stale attempt fail") { gate.value }
                throw MeetingFailure("Obsolete partial stream disconnected")
            }
            return "IDEA|" + answer
        }
        speak("The dashboard was green.", at: 1, mic: true)
        try await waitUntil("background work started") { self.requests.active == 1 }
        speak(question, at: 4)
        try await waitUntil("directed answer bypassed coaching") { model.coach.online?.text == self.answer }
        gate.set(true)
        try await waitUntil("old request drained") { self.requests.active == 0 }
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertEqual(requests.peak, 2)
        XCTAssertTrue(model.assistantOn)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testTranscriptOnlyAndRevisedStartsCannotMovePrivateSpeechIntoAnApproval() async throws {
        let model = try await meeting(approve: false)
        let secret = "What about the private budget?"
        speak(secret, at: 1, end: 25, cut: true)
        speak("We went over it earlier.", at: 26, mic: true)
        try await waitUntil("unshared audio recorded") { model.library.record?.segments.count == 2 }
        XCTAssertTrue(requests.prefixes.isEmpty)
        model.setAssistant(true)
        model.shareSources = false
        model.confirmAssistant()
        try await waitUntil("new approval") { model.coach.live?.status == .ready }
        let time = (model.coach.enabledAt - start) / 1_000
        speak("What about", at: time + 0.2, speaker: nil, draft: true, revised: true)
        speak(secret, at: time - 0.2, speaker: nil, draft: true, revised: true)
        // This blank belongs to neither the original display range nor the final.
        speak("", at: time - 0.41, speaker: nil, draft: true, revised: true)
        speak(secret, at: time + 0.3, speaker: nil, revised: true)
        speak(question, at: time + 2, end: time + 4)
        try await waitUntil("only the newly approved turn") { self.requests.sent.last?.utterance == self.question }
        XCTAssertEqual(requests.sent.map(\.utterance), [question])
        XCTAssertTrue(try XCTUnwrap(requests.sent.last).recent.isEmpty)
        XCTAssertEqual(model.coach.withheld, 1)
        XCTAssertTrue(requests.prefixes.allSatisfy { $0.contains(#""sources":[]"#) })
        XCTAssertEqual(model.library.record?.segments.map(\.text), [secret, "We went over it earlier.", secret, question])
    }

    func testDisablingInvalidatesPendingCutBeforeReapproval() async throws {
        let model = try await meeting()
        let previous = try XCTUnwrap(model.coach.live)
        speak(question, at: 1, end: 25, cut: true)
        try await waitUntil("pending segment") { model.library.record?.segments.count == 1 }
        model.setAssistant(false)
        previous.guidance.activity(.quiet, on: .system)
        XCTAssertEqual(previous.status, .closed)
        model.setAssistant(true)
        model.shareSources = false
        model.confirmAssistant()
        try await waitUntil("another prepared session") { model.coach.live?.status == .ready }
        let later = (model.coach.enabledAt - start) / 1_000 + 1
        speak("New session only.", at: later)
        try await waitUntil("new statement") { self.requests.sent.last?.utterance == "New session only." }
        try await pause(for: .milliseconds(650), because: "The old cut's fallback must not fire after reapproval.")
        XCTAssertEqual(requests.sent.count, 1)
        XCTAssertTrue(try XCTUnwrap(requests.sent.first).recent.isEmpty)
        XCTAssertNil(model.coach.pin)
    }

    func testPauseAndStopEachDiscardPendingTurns() async throws {
        let model = try await meeting()
        speak(question, at: 1, end: 25, cut: true)
        try await waitUntil("pending cut") { model.library.record?.segments.count == 1 }
        let session = try XCTUnwrap(model.coach.live)
        model.pause()
        try await waitUntil("paused") { model.phase == .paused && model.library.saved }
        session.guidance.activity(.quiet, on: .system)
        XCTAssertEqual(session.status, .paused)
        XCTAssertTrue(requests.sent.isEmpty)
        model.stop()
        try await waitUntil("closed") { !model.running }
        session.guidance.activity(.quiet, on: .system)
        XCTAssertTrue(requests.sent.isEmpty)
        XCTAssertNil(model.coach.cue)
    }

    func testAccountDisconnectCancelsPendingCutAndDelayedGuidance() async throws {
        let model = try await meeting()
        let original = try XCTUnwrap(model.plan.account)
        let session = try XCTUnwrap(model.coach.live)
        let release = Locked(false)
        requests.respond = { [answer] _ in
            try await waitUntil("release interrupted response") { release.value || Task.isCancelled }
            return "IDEA|" + answer
        }
        speak(question, at: 1)
        try await waitUntil("response started") { self.requests.active == 1 }
        speak("Would you explain the alternative?", at: 4, end: 28, cut: true)
        try await waitUntil("pending turn") { model.library.record?.segments.count == 2 }
        model.connect(original, disconnect: true)
        release.set(true)
        try await waitUntil("disconnected") { model.plan.account == nil && self.requests.active == 0 && model.login == nil }
        session.guidance.activity(.quiet, on: .system)
        XCTAssertEqual(requests.sent.map(\.utterance), [question])
        XCTAssertEqual(session.status, .closed)
        XCTAssertNil(model.coach.pin)
        XCTAssertNil(model.coach.live)
        XCTAssertFalse(model.assistantOn)
        XCTAssertEqual(model.phase, .live)
    }

    func testSourceEditsInvalidatePendingTurnsWithoutSendingTheEdit() async throws {
        let model = try await meeting()
        let session = try XCTUnwrap(model.coach.live)
        speak(question, at: 1, end: 25, cut: true)
        try await waitUntil("pending cut") { model.library.record?.segments.count == 1 }
        model.sources.save(.init(topic: "Private", fact: "Unapproved draft.", origin: "Notes"))
        session.guidance.activity(.quiet, on: .system)
        XCTAssertFalse(model.assistantOn)
        XCTAssertEqual(session.status, .closed)
        XCTAssertNil(model.coach.live)
        XCTAssertTrue(requests.sent.isEmpty)
        XCTAssertEqual(requests.prefixes.count, 1)
        XCTAssertFalse(try XCTUnwrap(requests.prefixes.first).contains("Unapproved draft."))
    }

    func testOverlappingAppleRangeCannotReintroducePreApprovalSpeechAsANewRow() async throws {
        let model = try await meeting(approve: false)
        let before = "I was discussing a private budget."
        model.setAssistant(true)
        model.shareSources = false
        model.confirmAssistant()
        try await waitUntil("approved after speech began") { model.coach.live?.status == .ready }
        let time = (model.coach.enabledAt - start) / 1_000
        speak(before, at: time - 2, end: time + 0.5, mic: true, draft: true, revised: true)
        try await waitUntil("unapproved Apple range") { model.library.record?.segments.count == 1 }
        // SpeechAnalyzer can revise farther than the transcript's row-matching tolerance.
        speak(before, at: time + 0.1, end: time + 2, mic: true, revised: true)
        try await waitUntil("overlapping final recorded") { model.library.record?.segments.last?.final == true }
        speak(question, at: time + 3, end: time + 5, speaker: nil, revised: true)
        try await waitUntil("new approved turn") { self.requests.sent.last?.utterance == self.question }
        XCTAssertEqual(requests.sent.map(\.utterance), [question])
        XCTAssertTrue(try XCTUnwrap(requests.sent.last).recent.isEmpty)
        XCTAssertEqual(model.coach.withheld, 1)
    }

    func testEchoArrivingBeforeEarlierCallAudioCannotReleasePinOrPolluteHistory() async throws {
        let model = try await meeting()
        requests.respond = { [answer, question] input in input.utterance == question ? "IDEA|" + answer : "SKIP|" }
        speak(question, at: 1)
        try await waitUntil("visible answer") { model.coach.pin?.visible == true }
        let remote = "A brief overview of the report follows."
        speak(remote, at: 5.1, end: 7.1, mic: true)
        try await waitUntil("microphone received before the system track") { self.requests.sent.count == 2 }
        speak(remote, at: 5, end: 7)
        try await waitUntil("corrected speaker") { self.requests.sent.last?.speaker == "Speaker 1" }
        speak("Thanks for sharing.", at: 10, end: 11, speaker: 2)
        speak("No.", at: 13, end: 14, speaker: 2)
        speak("What is the next step?", at: 15, speaker: 2)
        try await waitUntil("next question") { self.requests.sent.last?.utterance == "What is the next step?" }
        let recent = try XCTUnwrap(requests.sent.last).recent
        XCTAssertEqual(recent.filter { $0["text"] == remote }.compactMap { $0["speaker"] }, ["Speaker 1"])
        XCTAssertTrue(recent.contains { $0["text"] == "No." })
        XCTAssertEqual(model.coach.pin?.replyWords, 0)
        XCTAssertEqual(model.coach.pin?.visible, true)
        XCTAssertEqual(model.library.record?.segments.filter { $0.text == remote }.count, 2)
    }

    func testBothTracksCoalesceDuringBurstAndNoLateOrDismissedAnswerReturns() async throws {
        let model = try await meeting()
        let release = Locked(false)
        let finish = Locked(false)
        let last = "Which result will matter most?"
        let tail = "Mention the operating cost."
        requests.stream = { [answer] input, update in
            if input.utterance == last {
                await update("IDEA|" + answer)
                try await waitUntil("answer dismissed before the last words") { finish.value }
                await update("IDEA|" + answer + " " + tail)
            } else {
                // Simulate a transport that cannot stop until its current read returns.
                let read = Task { @MainActor in try await waitUntil("release both older questions") { release.value } }
                try await read.value
                await update("IDEA|This old response must stay hidden.")
            }
            return 2
        }
        speak("I checked the report this morning.", at: 1, mic: true)
        try await waitUntil("first background request") { self.requests.active == 1 }
        speak(question, at: 5)
        try await waitUntil("priority request") { self.requests.active == 2 }
        speak("How much would it cost?", at: 9, speaker: 2)
        speak(last, at: 12)
        try await waitUntil("whole burst captured") { model.library.record?.segments.count == 4 }
        XCTAssertEqual(requests.sent.count, 2)
        release.set(true)
        try await waitUntil("one current opening") { model.coach.online?.text == self.answer && model.coach.online?.pending == true }
        let pin = try XCTUnwrap(model.coach.pin)
        model.coach.dismissPin(pin.id)
        finish.set(true)
        try await waitUntil("closed stream") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.count, 3)
        XCTAssertEqual(requests.peak, 2)
        XCTAssertEqual(requests.sent.last?.utterance, last)
        XCTAssertEqual(model.coach.pin?.id, pin.id)
        XCTAssertFalse(try XCTUnwrap(model.coach.pin).visible)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        XCTAssertFalse(model.library.record?.segments.contains { $0.text.contains(tail) } == true)
    }

    func testApprovedWorkRecallUsesOnlyReviewedNotesSpeechAndDocumentsThenFollowsTheCorrection() async throws {
        let group = MeetingContext(.work, "Atlas")
        let model = try await meeting { model in
            let store = model.library
            let archive = MeetingArchive(store.files, settings: .init())
            let records = [group, MeetingContext(.interview, "Atlas"), MeetingContext(.work, "Birch"), MeetingContext.general].enumerated().map { index, context in
                MeetingRecord(title: "Private title \(index)", notes: index == 0 ? "Keep relational joins." : "Excluded plan \(index)",
                              startedAt: "2026-03-0\(index + 1)T12:00:00Z", status: "complete",
                              segments: [.init(text: "Unconfirmed idea", final: false, offset: 0, sequence: 0, track: .microphone),
                                         .init(text: "Roadmap \(context.kind.rawValue) \(context.name)", final: true, offset: 1, sequence: 1, track: .system)],
                              input: "Private device", model: "Local")
            }
            try await archive.importRecords(records)
            await store.reload()
            for (item, context) in zip(records, [group, MeetingContext(.interview, "Atlas"), MeetingContext(.work, "Birch")]) {
                store.assign(context, to: try XCTUnwrap(store.snapshot(for: item)))
            }
            await store.flush()
            let directory = store.files.root.appendingPathComponent("papers", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            try "Migration requires review.".write(to: directory.appendingPathComponent("plan.md"), atomically: true, encoding: .utf8)
            XCTAssertTrue(model.review.projects.set(directory, for: group))
            model.selectContext(group)
        }
        let newer = "Correction, the review approved a document store yesterday."
        requests.respond = { input in
            if input.speaker == "You" { return "KEEP|" }
            if let update = input.recent.last(where: { $0["text"] == newer }), let id = update["id"] {
                return id + "|The latest approval was for a document store."
            }
            return "RECALL:D1|The team kept relational joins. Ask what changed."
        }
        speak("Let’s use a different database.", at: 1)
        try await waitUntil("sourced reminder") { model.coach.cue?.kind == .recall }
        XCTAssertTrue(try XCTUnwrap(model.coach.cue?.label).contains("Private title 0"))
        XCTAssertNil(model.coach.pin)
        let prefix = try XCTUnwrap(requests.prefixes.last)
        XCTAssertTrue(prefix.contains("Keep relational joins."))
        XCTAssertTrue(prefix.contains("Roadmap \(group.kind.rawValue) Atlas"))
        XCTAssertTrue(prefix.contains("Migration requires review."))
        for excluded in ["Excluded plan", "Unconfirmed idea", "Private title", "Private device", "Birch", "plan.md", "Roadmap \(MeetingContext.Kind.interview.rawValue)"] {
            XCTAssertFalse(prefix.contains(excluded), excluded)
        }
        speak(newer, at: 10, mic: true)
        try await waitUntil("correction captured") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertNil(model.coach.cue)
        speak("What did the review approve?", at: 15, speaker: 2)
        try await waitUntil("newer decision") { model.coach.online?.text == "The latest approval was for a document store." }
        XCTAssertTrue(try XCTUnwrap(model.coach.online?.origin).contains("You"))
        XCTAssertTrue(requests.prefixes.allSatisfy { $0 == prefix })
        let actual = try XCTUnwrap(MeetingNoteReview(record: XCTUnwrap(model.library.record), destination: nil))
        XCTAssertTrue(actual.transcript.contains(newer))
        XCTAssertFalse(actual.transcript.contains("Ask what changed."))
        XCTAssertFalse(actual.transcript.contains("The latest approval"))
    }

    func testLateReplyReplacesPendingFollowUpBeforeTheFirstDelta() async throws {
        let model = try await meeting()
        let earlier = "I chose a cache instead of another server."
        let followUp = "Why would that reduce load?"
        let release = Locked(false)
        requests.respond = { input in
            if input.recent.contains(where: { $0["text"] == earlier }) {
                return "IDEA|Cache hits avoid repeated work."
            }
            try await waitUntil("late microphone caught up") { release.value }
            return "IDEA|Another server shares the load."
        }
        speak(followUp, at: 15, speaker: 2)
        try await waitUntil("pending follow-up") { self.requests.active == 1 }
        speak(earlier, at: 5, end: 13, mic: true)
        try await waitUntil("late speech captured") { model.library.record?.segments.count == 2 }
        release.set(true)
        try await waitUntil("updated decision visible") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [followUp, followUp])
        XCTAssertEqual(requests.sent.last?.recent.first?["text"], earlier)
        XCTAssertEqual(model.coach.online?.text, "Cache hits avoid repeated work.")
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testAppleTrimsLeadingSilenceWithoutLeavingDuplicateDraftsOrChangingAttribution() async throws {
        let model = try await meeting()
        requests.respond = { [answer] input in input.speaker == "You" ? "SKIP|" : "IDEA|" + answer }
        let reply = "A labeled query set."
        speak(question, at: 0, end: 4.92, speaker: nil, draft: true, revised: true)
        speak(reply, at: 0, end: 7.8, mic: true, draft: true, revised: true)
        try await waitUntil("drafts on both tracks") { model.library.record?.segments.count == 2 }
        let ids = model.library.displayedTurns.map(\.id)
        speak(question, at: 1.92, end: 4.32, speaker: nil, revised: true)
        try await waitUntil("question confirmed") { model.coach.online?.pending == false }
        XCTAssertEqual(model.library.displayedTurns.first?.track, .microphone, "The first draft still starts at zero")
        speak(reply, at: 5.16, end: 7.8, mic: true, revised: true)
        try await waitUntil("reply confirmed") { self.requests.sent.last?.utterance == reply }
        XCTAssertEqual(model.library.displayedTurns.map(\.id), ids)
        XCTAssertEqual(model.library.displayedTurns.map(\.offset), [1.92, 5.16])
        XCTAssertEqual(model.library.displayedTurns.map(\.text), [question, reply])
        XCTAssertEqual(model.coach.pin?.offset, 1.92)
        XCTAssertEqual(requests.sent.map(\.utterance), [question, reply])
        model.stop()
        try await waitUntil("Apple session saved") { model.finished }
        XCTAssertEqual(model.library.record?.status, "complete")
        XCTAssertEqual(model.library.record?.segments.map(\.id), ids)
    }

    func testStableCallerSpeechGetsConsideredBeforeAPauseButOnlyFinalWordingCanBeShown() async throws {
        let model = try await meeting()
        let beginning = "How should we evaluate retrieval with a labeled dataset"
        let complete = beginning + " if half the documents have no labels?"
        requests.respond = { [answer] input in input.draft ? "IDEA|Use the full dataset." : "IDEA|" + answer }
        speak(beginning, at: 1, end: 5, draft: true)
        speak(beginning + " if", at: 1, end: 6, draft: true)
        try await waitUntil(timeout: .seconds(1), "stable words while speech continues") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertEqual(requests.sent.map(\.utterance), [beginning])
        XCTAssertEqual(requests.sent.first?.draft, true)
        XCTAssertNil(model.coach.pin)
        XCTAssertNil(model.coach.cue)
        speak(complete, at: 1, end: 10)
        try await waitUntil("the actual final answer") { model.coach.online?.pending == false }
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertEqual(model.coach.pin?.question, complete)
        XCTAssertEqual(requests.sent.map(\.utterance), [beginning, complete])
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    private func finishResponseDuringHandoff(beforeFirstWord: Bool = false) async throws -> MeetingModel {
        let model = try await meeting()
        let release = Locked(false)
        defer { release.set(true) }
        requests.respond = { [answer, question] input in
            guard input.utterance == question else { return "SKIP|" }
            try await waitUntil("release slow answer") { release.value }
            return "IDEA|" + answer
        }
        speak(question, at: 1, end: 2)
        try await waitUntil("question sent") { self.requests.active == 1 }
        speak("I would use a set of labeled results.", at: 3, end: 5, mic: true)
        try await waitUntil("reply understood") { model.performance.stats[.completion]?.count == 1 }
        if beforeFirstWord {
            feed.continuation.yield(.speech(.system, .continuing))
            feed.continuation.yield(.levels(0, 0.4))
            try await waitUntil("next speech began") { model.callLevel == 0.4 }
        } else {
            speak("What would you do if another team", at: 6, end: 7, draft: true)
            try await waitUntil("next question in progress") { model.library.record?.segments.count == 3 }
        }
        release.set(true)
        try await waitUntil("first decision complete") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertNil(model.coach.pin)
        XCTAssertNil(model.performance.stats[.opening])
        return model
    }

    func testSlowAnswerCannotFirstAppearDuringTheNextQuestionAfterAReply() async throws {
        let model = try await finishResponseDuringHandoff()
        let next = "What would you do if another team objected?"
        requests.respond = { _ in "IDEA|Ask the team to explain its concerns." }
        speak(next, at: 6, end: 8)
        try await waitUntil("new question answered") { model.coach.pin?.question == next && model.coach.online?.pending == false }
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        XCTAssertEqual(requests.sent.map(\.utterance), [question, "I would use a set of labeled results.", next])
    }

    func testMistakenHandoffRevisedToAcknowledgmentReleasesTheHeldAnswer() async throws {
        let model = try await finishResponseDuringHandoff()
        speak("Yeah.", at: 6, end: 7)
        try await waitUntil("original answer released") { model.coach.online?.text == self.answer }
        XCTAssertEqual(model.coach.pin?.question, question)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        XCTAssertEqual(requests.sent.count, 2)
    }

    func testBriefQuestionForAnotherPanelistDiscardsHeldAnswer() async throws {
        let model = try await finishResponseDuringHandoff()
        model.invite = .init(id: "panel", title: "Review", start: .now, end: .now.addingTimeInterval(600), guests: ["Kai Park"])
        speak("Kai, your thoughts?", at: 6, end: 7)
        try await waitUntil("brief handoff confirmed") { model.library.record?.segments.last?.final == true }
        XCTAssertNil(model.coach.pin)
        XCTAssertNil(model.performance.stats[.opening])
        XCTAssertEqual(requests.sent.count, 2)
    }

    func testCallActivityCanHoldALateAnswerUntilTheFirstWordIsKnown() async throws {
        let model = try await finishResponseDuringHandoff(beforeFirstWord: true)
        let next = "How should we segment the results?"
        requests.respond = { _ in "IDEA|Compare by language, query type and region." }
        speak(next, at: 6, end: 8)
        try await waitUntil("second question answered") { model.coach.pin?.question == next && model.coach.online?.pending == false }
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testEmptyCallNoiseReleasesALateAnswerWhenNoWordsWereDecoded() async throws {
        let model = try await finishResponseDuringHandoff(beforeFirstWord: true)
        speak("", at: 6, end: 7, cut: true, draft: true)
        try await waitUntil("empty result released the answer") { model.coach.online?.text == self.answer }
        XCTAssertEqual(model.coach.pin?.question, question)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        XCTAssertEqual(requests.sent.count, 2)
    }
}

extension MeetingContinuousTests {
    func testLateCallerFinalCorrectsTheHiddenPinAfterAnInterveningMicrophoneReply() async throws {
        let model = try await meeting()
        requests.respond = { [answer, question] input in input.utterance == question ? "IDEA|" + answer : "SKIP|" }
        speak(question, at: 1, end: 2)
        try await waitUntil("initial answer") { model.coach.online?.pending == false }
        let id = try XCTUnwrap(model.coach.pin?.id)
        let echo = "The pilot is next week."
        speak(echo, at: 3.1, end: 4.1, mic: true)
        speak("Small trial.", at: 5, end: 6, mic: true)
        speak("Thanks for sharing.", at: 7, end: 8, speaker: 2)
        try await waitUntil("apparent handoff") { model.coach.pin?.visible == false }
        speak(echo, at: 3, end: 4)
        try await waitUntil("earlier caller audio corrected the handoff") { model.coach.pin?.visible == true }
        XCTAssertEqual(model.coach.pin?.id, id)
        XCTAssertEqual(model.coach.pin?.replyWords, 2)
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        XCTAssertEqual(model.library.record?.segments.filter { $0.text == echo }.count, 2)
    }
}
