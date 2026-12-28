import XCTest
@testable import Toolbox

final class MeetingAnswerPinTests: XCTestCase {
    func testOnlyStandaloneRepliesAreFiltered() {
        for word in ["Mm-hmm", "mm", "Mm hmm.", "Mhm!", "OK", "Okay.", "RIGHT", "Uh-huh", "Yep", "Yeah"] {
            XCTAssertTrue(turn(word).isShortReply, word)
        }
        for words in ["Okay?", "Right?", "Yes.", "No", "Okay, but why?", "Right now", "Mm-hmm, keep going.", "That's right.", "OK to ship"] {
            XCTAssertFalse(turn(words).isShortReply, words)
        }
    }

    private func turn(_ text: String, _ offset: Double = 0, mic: Bool = false, final: Bool = true, overlap: Bool = false) -> MeetingTurn {
        MeetingTurn(text: text, final: final, offset: offset, sequence: Int(offset), track: mic ? .microphone : .system, overlap: overlap)
    }

    func testHandoffRequiresAnAnswerAndAConfidentChangeOfSpeaker() {
        var pin = MeetingAnswerPin(turn("Tell me about yourself.", 5))
        XCTAssertFalse(pin.observe(turn("Let’s move on.", 6), end: nil, speaking: false))
        XCTAssertFalse(pin.observe(turn("Uh, well, so, um, okay.", 7, mic: true), end: 8, speaking: false))
        XCTAssertFalse(pin.observe(turn("I work in software engineering.", 4, mic: true), end: 8, speaking: false))
        XCTAssertFalse(pin.observe(turn("I work in software engineering.", 9, mic: true, final: false), end: nil, speaking: true))
        XCTAssertEqual(pin.replyWords, 0)
        XCTAssertFalse(pin.observe(turn("I build tools.", 10, mic: true), end: 11, speaking: false))
        XCTAssertFalse(pin.observe(turn("Thanks for sharing.", 12), end: nil, speaking: false))
        XCTAssertFalse(pin.observe(turn("I work in product engineering.", 13, mic: true), end: 18, speaking: false))
        XCTAssertFalse(pin.observe(turn("I also work in product engineering.", 15), end: nil, speaking: false))
        XCTAssertFalse(pin.observe(turn("Let's move on.", 20, final: false), end: nil, speaking: false))
        XCTAssertFalse(pin.observe(turn("Let's move on.", 21, overlap: true), end: nil, speaking: false))
        XCTAssertFalse(pin.observe(turn("Let's move on.", 23), end: nil, speaking: true))
        XCTAssertFalse(pin.observe(turn("Mm-hmm.", 40), end: nil, speaking: false))
        XCTAssertFalse(pin.observe(turn("That makes sense.", 80), end: nil, speaking: false))
        XCTAssertTrue(pin.visible)
        XCTAssertTrue(pin.observe(turn("Thanks for sharing.", 83), end: nil, speaking: false))
        XCTAssertFalse(pin.visible)
        pin.showAgain()
        XCTAssertTrue(pin.visible)
        XCTAssertFalse(pin.observe(turn("Let's move on.", 84), end: nil, speaking: false))
    }

    func testThinkingAloudDoesNotCountAsAnAnswer() {
        for pause in ["Oh, that’s a good question.", "Well, let me think about that.", "Give me a second.", "Um, that's a really great question."] {
            var pin = MeetingAnswerPin(turn("When would you choose a queue?", 1))
            XCTAssertFalse(pin.observe(turn(pause, 5, mic: true), end: 6, speaking: false))
            XCTAssertFalse(pin.observe(turn("Take as much time as you need.", 7), end: 8, speaking: false))
            XCTAssertEqual(pin.replyWords, 0, pause)
            XCTAssertFalse(pin.observe(turn("Good question. I'd use it to absorb bursty traffic.", 9, mic: true), end: 11, speaking: false))
            XCTAssertTrue(pin.observe(turn("Thank you for sharing.", 12), end: 13, speaking: false))
        }
    }

    func testLateReplyChecksTheAlreadyFinishedHandoff() {
        let question = turn("How would you merge intervals?", 1)
        let reply = turn("Sort all intervals by start first.", 3, mic: true)
        let next = turn("Thanks for sharing.", 9)
        for callerFirst in [true, false] {
            var pin = MeetingAnswerPin(question)
            if callerFirst {
                XCTAssertFalse(pin.observe(next, end: nil, speaking: true))
                XCTAssertTrue(pin.observe(reply, end: 8, speaking: false))
            } else {
                XCTAssertFalse(pin.observe(reply, end: 8, speaking: false))
                XCTAssertTrue(pin.observe(next, end: nil, speaking: false))
            }
            XCTAssertFalse(pin.visible)
        }
        var overlap = MeetingAnswerPin(question)
        XCTAssertFalse(overlap.observe(next, end: nil, speaking: true))
        XCTAssertFalse(overlap.observe(reply, end: 10, speaking: false))
        XCTAssertTrue(overlap.visible)
    }

    @MainActor func testNewerQuestionWinsEvenAfterDismissalAndAMicrophoneEchoDoesNotBlockIt() async throws {
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = MeetingModel(files: try meetingFiles()) { _, _, _, _, _, output in MeetingFixture(feed, output: output) }
        await model.open(registerQuit: false)
        model.library.settings.system = true
        model.start(assistant: true)
        let start = MeetingMetrics.now - 40_000
        feed.continuation.yield(.ready(start))
        try await waitUntil("call started") { model.phase == .live }
        let question = "How would you merge intervals?"
        feed.continuation.yield(.text(.init(track: .microphone, text: question, final: true, offset: 12.1)))
        feed.continuation.yield(.text(.init(track: .system, text: question, final: true, offset: 12)))
        try await waitUntil("question recognized from system audio") { model.coach.pin != nil }
        let id = try XCTUnwrap(model.coach.pin?.id)
        XCTAssertEqual(model.coach.pin?.replyWords, 0)
        model.coach.dismissPin(id)
        feed.continuation.yield(.text(.init(track: .system, text: "How would you implement an LRU cache?", final: true, offset: 7)))
        feed.continuation.yield(.text(.init(track: .system, text: question, final: true, offset: 12.05)))
        try await waitUntil("all questions arrived") { model.library.record?.segments.count == 4 }
        XCTAssertEqual(model.coach.pin?.id, id)
        XCTAssertEqual(model.coach.pin?.visible, false)
        model.coach.restorePin(id)
        feed.continuation.yield(.text(.init(track: .microphone, text: "I sort by start and then walk through each interval.",
                                            final: true, offset: 14, speechEnd: start + 30_000, forced: true)))
        feed.continuation.yield(.text(.init(track: .microphone, text: "That's it.", final: true, offset: 30)))
        feed.continuation.yield(.text(.init(track: .system, text: "Thanks for sharing.", final: true, offset: 32)))
        try await waitUntil("long reply counted") { model.coach.pin?.visible == false }
        model.stop()
        try await waitUntil("test call ended") { model.finished }
    }

    @MainActor func testPreApprovalFinalNeverAdoptsNewerDraftTime() async throws {
        for revises in [false, true] {
            let feed = MeetingFixture.Feed.makeStream()
            defer { feed.continuation.finish() }
            let model = MeetingModel(files: try meetingFiles()) { _, _, _, _, _, output in MeetingFixture(feed, output: output) }
            await model.open(registerQuit: false)
            model.library.settings.system = true
            model.start()
            let start = MeetingMetrics.now - 5_200
            feed.continuation.yield(.ready(start))
            try await waitUntil("call active") { model.phase == .live }
            model.coach.automatic = true
            let time = (model.coach.enabledAt - start) / 1_000
            feed.continuation.yield(.text(.init(track: .system, text: "Newer line", final: false, offset: time + 0.3, revisesStart: revises)))
            feed.continuation.yield(.text(.init(track: .system, text: "How would you merge intervals?", final: true, offset: time - 0.2, revisesStart: revises)))
            try await waitUntil("older final withheld") { model.coach.withheld == 1 }
            XCTAssertNil(model.coach.pin)
            XCTAssertNil(model.coach.local)
            if !revises {
                XCTAssertEqual(model.library.record?.segments.count, 2)
                XCTAssertEqual(model.library.displayedTurns.first?.offset, time - 0.2)
                XCTAssertEqual(model.library.displayedTurns.last?.text, "Newer line")
            }
            model.stop()
            try await waitUntil("test call saved") { model.finished }
        }
    }

    @MainActor func testIntroStaysPinnedAcrossLateMicrophoneAndBackchannelsUntilHandoff() async throws {
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = MeetingModel(files: try meetingFiles()) { _, _, _, _, _, output in MeetingFixture(feed, output: output) }
        await model.open(registerQuit: false)
        let library = model.library
        library.settings.system = true
        model.references.save(.init(title: "Intro", question: "Tell me about yourself.", text: "I build scheduling tools.", source: "Test"))
        model.start(assistant: true)
        let start = MeetingMetrics.now - 65_000
        feed.continuation.yield(.ready(start))
        try await waitUntil("two tracks started") { model.phase == .live }
        let question = "Tell me about yourself and what made you apply today?"
        feed.continuation.yield(.text(.init(track: .system, text: question, final: true, offset: 21.0, speaker: 1)))
        try await waitUntil("saved answer appeared") { model.coach.reference != nil }
        let id = try XCTUnwrap(model.coach.pin?.id)
        feed.continuation.yield(.text(.init(track: .microphone, text: "I started by building scheduling tools.", final: true, offset: 27.0, speechEnd: start + 36_000)))
        for (word, time) in [("Mm-hmm.", 36.0), ("Okay.", 41.0), ("Right.", 47.5)] {
            feed.continuation.yield(.text(.init(track: .system, text: word, final: true, offset: time, speaker: 1)))
        }
        feed.continuation.yield(.text(.init(track: .microphone, text: "I enjoy building tools for teams.", final: true, offset: 45.0, speechEnd: start + 49_000)))
        feed.continuation.yield(.text(.init(track: .system, text: "Mm", final: true, offset: 54.0)))
        feed.continuation.yield(.text(.init(track: .system, text: "Yeah.", final: true, offset: 65.0)))
        try await waitUntil("backchannels settled") { library.record?.segments.count == 8 }
        XCTAssertEqual(model.coach.pin?.id, id)
        XCTAssertEqual(model.coach.pin?.visible, true)
        XCTAssertEqual(library.transcript.shortCount, 5)
        XCTAssertEqual(library.transcript.reordered, 1)
        XCTAssertEqual(library.displayedTurns.map(\.offset), [21.0, 27.0, 45.0])
        library.transcript.showAll = true
        XCTAssertEqual(library.displayedTurns.map(\.offset), [21.0, 27.0, 36.0, 41.0, 45.0, 47.5, 54.0, 65.0])
        library.transcript.showAll = false
        model.noteMaker.prepare()
        XCTAssertTrue(try XCTUnwrap(model.noteMaker.review?.transcript).contains("Mm-hmm."))
        XCTAssertFalse(try XCTUnwrap(model.noteMaker.review?.transcript).contains("I build scheduling tools."))
        feed.continuation.yield(.text(.init(track: .system, text: "Let me describe the next part of the interview.", final: true, offset: 67)))
        try await waitUntil("interviewer has the floor") { model.coach.pin?.visible == false }
        model.coach.restorePin(id)
        XCTAssertEqual(model.coach.pin?.visible, true)
        model.coach.dismissPin(id)
        XCTAssertEqual(model.coach.pin?.visible, false)
        feed.continuation.yield(.text(.init(track: .system, text: "How would you merge intervals?", final: true, offset: 74)))
        try await waitUntil("new question replaces dismissed one") { model.coach.pin?.visible == true }
        XCTAssertNotEqual(model.coach.pin?.id, id)
        model.coach.dismissPin(id)
        XCTAssertEqual(model.coach.pin?.visible, true)
        model.stop()
        try await waitUntil("all words saved") { model.finished && library.saved }
        XCTAssertNil(model.coach.pin)
        XCTAssertEqual(library.transcript.shortCount, 0)
        XCTAssertEqual(library.displayedTurns.count, 10)
        XCTAssertEqual(library.displayedTurns, library.record?.segments)
        XCTAssertEqual(library.history.first?.segments, library.displayedTurns)
    }

    @MainActor func testRetractedDraftAndPartialAcknowledgmentKeepTheRightLines() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        let store = model.library
        store.begin(invite: nil, replay: false)
        store.receive(.init(track: .system, text: "Okay", final: false, offset: 5))
        store.receive(.init(track: .microphone, text: "My draft", final: false, offset: 4))
        store.receive(.init(track: .system, text: "Right.", final: true, offset: 8))
        XCTAssertEqual(store.displayedTurns.map(\.text), ["My draft"])
        store.receive(.init(track: .microphone, text: "", final: false, offset: 4))
        XCTAssertTrue(store.displayedTurns.isEmpty)
        store.receive(.init(track: .system, text: "Okay, but why?", final: true, offset: 5))
        XCTAssertEqual(store.displayedTurns.map(\.text), ["Okay, but why?"])
        XCTAssertEqual(store.transcript.shortCount, 1)
        store.transcript.showAll = true
        XCTAssertEqual(store.displayedTurns.map(\.text), ["Okay, but why?", "Right."])
        await store.finish(failed: false)
        XCTAssertFalse(store.transcript.showAll)
    }

    func testReassembledTurnPinsFirstRowAndUsesEndOfLastQualifier() throws {
        var pieces = MeetingLiveTurns()
        let start = turn("How would you measure retrieval", 4)
        let qualifier = turn("without generation?", 28)
        XCTAssertNil(pieces.accept(.init(turn: start, end: 28, role: .caller), forced: true).settled.first)
        let pending = pieces.accept(.init(turn: qualifier, end: 32, role: .caller), forced: false)
        let question = try XCTUnwrap(pending.settled.first)
        XCTAssertEqual(question.segmentIDs, [start.id, qualifier.id])
        var pin = MeetingAnswerPin(question.turn, questionEnd: question.end)
        XCTAssertEqual(pin.id, start.id)
        XCTAssertEqual(pin.question, "How would you measure retrieval without generation?")
        XCTAssertFalse(pin.observe(turn("I can hear everything now.", 27, mic: true), end: 30, speaking: false))
        XCTAssertEqual(pin.replyWords, 0)
        XCTAssertFalse(pin.observe(turn("I would score the rankings.", 33, mic: true), end: 36, speaking: false))
        XCTAssertTrue(pin.observe(turn("Thanks for sharing.", 38), end: 40, speaking: false))
        XCTAssertFalse(pin.visible)
    }

    @MainActor func testOfflineRehearsalReassemblesTheQuestionAndNeverNeedsAnOnlineSession() async throws {
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = MeetingModel(files: try meetingFiles()) { _, _, _, _, _, output in MeetingFixture(feed, output: output) }
        await model.open(registerQuit: false)
        model.library.settings.system = true
        model.start(assistant: true)
        feed.continuation.yield(.ready(MeetingMetrics.now - 40_000))
        try await waitUntil("rehearsal started") { model.phase == .live }
        feed.continuation.yield(.text(.init(track: .system, text: "How would you merge", final: true, offset: 1, forced: true, endOffset: 25)))
        feed.continuation.yield(.speech(.system, .continuing))
        feed.continuation.yield(.text(.init(track: .system, text: "intervals?", final: true, offset: 25, endOffset: 28)))
        try await waitUntil("full question pinned") { model.coach.pin?.question == "How would you merge intervals?" }
        XCTAssertNil(model.coach.live)
        XCTAssertNil(model.coach.online)
        XCTAssertEqual(model.library.record?.segments.map(\.text), ["How would you merge", "intervals?"])
        model.stop()
        try await waitUntil("ended rehearsal") { model.finished }
    }

    func testPreviewMatchingPreservesTechnicalAndNumericDistinctions() {
        func wording(_ text: String) -> String { MeetingSpokenTurn(turn: turn(text, 2), role: .caller).wording }
        XCTAssertNotEqual(wording("Test .NET"), wording("Test NET"))
        XCTAssertNotEqual(wording("Is it C++?"), wording("Is it C?"))
        XCTAssertNotEqual(wording("Should we use -0.5?"), wording("Should we use 0.5?"))
        XCTAssertNotEqual(wording("Up by 5.1%"), wording("Up by 51%"))
        XCTAssertNotEqual(wording("Use .5"), wording("Use 5"))
        XCTAssertEqual(wording("One step. Another."), wording("One step, another."))
    }

    func testDiscardingAnEarlierEchoPreservesOnlyTheRealReply() {
        var pin = MeetingAnswerPin(turn("How would you approach the launch?", 1))
        let echo = turn("The pilot is next week.", 3, mic: true)
        XCTAssertFalse(pin.observe(echo, end: 4, speaking: false))
        XCTAssertFalse(pin.observe(turn("Small trial.", 5, mic: true), end: 6, speaking: false))

        pin.discardEcho(echo.id)
        pin.discardEcho(echo.id)
        XCTAssertEqual(pin.replyWords, 2)
        XCTAssertFalse(pin.observe(turn("Thanks for sharing.", 7), end: 8, speaking: false))
        XCTAssertTrue(pin.visible)
        XCTAssertFalse(pin.observe(turn("Then expand.", 9, mic: true), end: 10, speaking: false))
        XCTAssertTrue(pin.observe(turn("Let's move on.", 11), end: 12, speaking: false))
    }

    func testUndoingAnEchoReversesOnlyAnUnsupportedAutomaticHandoff() {
        let question = turn("How would you approach the launch?", 1)
        let echo = turn("The pilot is next week.", 3, mic: true)
        let handoff = turn("Thanks for sharing.", 7)
        var hidden = MeetingAnswerPin(question)
        XCTAssertFalse(hidden.observe(echo, end: 4, speaking: false))
        XCTAssertTrue(hidden.observe(handoff, end: 8, speaking: false))
        XCTAssertFalse(hidden.visible)
        hidden.discardEcho(echo.id)
        XCTAssertTrue(hidden.visible)
        XCTAssertEqual(hidden.replyWords, 0)
        XCTAssertFalse(hidden.observe(turn("We start with volunteers.", 9, mic: true), end: 10, speaking: false))
        XCTAssertTrue(hidden.observe(turn("Let's move on.", 11), end: 12, speaking: false))

        var dismissed = MeetingAnswerPin(question)
        XCTAssertFalse(dismissed.observe(echo, end: 4, speaking: false))
        dismissed.dismiss()
        dismissed.discardEcho(echo.id)
        XCTAssertFalse(dismissed.visible)
        dismissed.showAgain()
        XCTAssertTrue(dismissed.visible)
        XCTAssertEqual(dismissed.replyWords, 0)

        var realReply = MeetingAnswerPin(question)
        XCTAssertFalse(realReply.observe(echo, end: 4, speaking: false))
        XCTAssertFalse(realReply.observe(turn("We start with volunteers.", 5, mic: true), end: 6, speaking: false))
        XCTAssertTrue(realReply.observe(handoff, end: 8, speaking: false))
        realReply.discardEcho(echo.id)
        XCTAssertEqual(realReply.replyWords, 4)
        XCTAssertFalse(realReply.visible)
    }

    func testLaterReplyAndHandoffStillCountAfterAnEchoWasRemoved() {
        var pin = MeetingAnswerPin(turn("How would you approach the launch?", 1))
        let echo = turn("The pilot is next week.", 3, mic: true)
        XCTAssertFalse(pin.observe(echo, end: 4, speaking: false))
        XCTAssertTrue(pin.observe(turn("Thanks for sharing.", 5), end: 6, speaking: false))
        XCTAssertFalse(pin.observe(turn("Start with a small trial.", 7, mic: true), end: 8, speaking: false))
        XCTAssertFalse(pin.observe(turn("Let's move on.", 9), end: 10, speaking: false))
        pin.discardEcho(echo.id)
        XCTAssertEqual(pin.replyWords, 5)
        XCTAssertFalse(pin.visible)
    }

    func testFoldingOlderSpeechKeepsTheOriginalReplyWhenRecentAudioIsAnEcho() {
        var pin = MeetingAnswerPin(turn("How would you approach the launch?", 1))
        for index in 0..<(MeetingRecentSpeech.capacity + 1) {
            let time = Double(2 + index)
            XCTAssertFalse(pin.observe(turn("Continue.", time, mic: true), end: time + 0.5, speaking: false))
        }
        let time = Double(MeetingRecentSpeech.capacity + 4)
        let echo = turn("The pilot is next week.", time, mic: true)
        XCTAssertFalse(pin.observe(echo, end: time + 1, speaking: false))
        pin.discardEcho(echo.id)
        XCTAssertEqual(pin.replyWords, MeetingRecentSpeech.capacity + 1)
        XCTAssertTrue(pin.observe(turn("Let's move on.", time + 2), end: time + 3, speaking: false))
    }
}
