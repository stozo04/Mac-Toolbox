import XCTest
@testable import Toolbox

@MainActor
final class MeetingSpeakerphoneSchedulingTests: MeetingCoachingTestCase {
    private let prompt = "Compare rolling and blue-green deployments."
    private let response = "Roll gradually across instances. Switch traffic between two complete environments."

    private func sharedMic() async throws -> MeetingModel {
        try await meeting { $0.library.settings.system = false }
    }

    func testQueuedSharedQuestionAndReplyBothGetCheckedWhenBothStreamsAreBusy() async throws {
        let model = try await sharedMic()
        let stalled = Locked(true)
        defer { stalled.set(false) }
        let mistake = "Precision and recall always give exactly the same result."
        let correction = "Precision and recall use different denominators."
        requests.respond = { [question, answer] input in
            if input.utterance == question { return "IDEA|" + answer }
            if input.utterance == mistake { return "CORRECT:IDEA|" + mistake + "|" + correction }
            try await waitUntil("release both older checks") { !stalled.value }
            return "SKIP|"
        }
        speak("We use a search index.", at: 1, end: 3, mic: true)
        try await waitUntil("first stream occupied") { self.requests.active == 1 }
        speak("The pilot uses a small corpus.", at: 4, end: 6, mic: true)
        try await waitUntil("both streams occupied") { self.requests.active == 2 }
        speak(question, at: 7, end: 9, mic: true)
        speak(mistake, at: 9.1, end: 12, mic: true)
        try await waitUntil("both speakers heard") { model.library.record?.segments.count == 4 }
        XCTAssertEqual(requests.sent.count, 2)
        stalled.set(false)
        try await waitUntil("queued question answered") { model.coach.online?.pending == false }
        try await waitUntil("mistake received a correction") { model.coach.cue?.text == correction }
        XCTAssertEqual(requests.sent.suffix(2).map(\.utterance), [question, mistake])
        XCTAssertEqual(model.coach.pin?.question, question)
        XCTAssertEqual(requests.peak, 2)
    }

    func testLateCallbackDoesNotTurnTouchingSampleRangesIntoOverlappingVoices() async throws {
        let model = try await sharedMic()
        requests.respond = { [prompt, response] input in input.utterance == prompt ? "IDEA|" + response : "SKIP|" }
        feed.continuation.yield(.text(.init(track: .microphone, text: prompt, final: true, offset: 0,
                                            speechEnd: start + 24_005, speaker: 1, forced: true, quietMS: 0, endOffset: 24)))
        feed.continuation.yield(.speech(.microphone, .continuing))
        feed.continuation.yield(.text(.init(track: .microphone, text: "I think we should", final: false,
                                            offset: 24, speechEnd: start + 25_006, speaker: 2, endOffset: 25)))
        try await waitUntil("question settles on the new voice’s draft") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [prompt])
        XCTAssertEqual(model.library.record?.segments.last?.final, false)
    }

    func testSharedMicrophoneSettlesTheCutQuestionWhileTheOtherVoiceIsStillSpeaking() async throws {
        let model = try await sharedMic()
        requests.respond = { [prompt, response] input in input.utterance == prompt ? "IDEA|" + response : "SKIP|" }
        feed.continuation.yield(.text(.init(track: .microphone, text: prompt, final: true, offset: 1,
                                            speaker: 1, forced: true, quietMS: 200, endOffset: 24.8)))
        feed.continuation.yield(.speech(.microphone, .continuing))
        feed.continuation.yield(.text(.init(track: .microphone, text: "My first thought", final: false,
                                            offset: 25.04, speaker: 2, endOffset: 26.1)))
        try await waitUntil("guidance before the reply ends") { model.coach.online?.pending == false }
        XCTAssertEqual(requests.sent.map(\.utterance), [prompt])
        XCTAssertEqual(model.coach.pin?.question, prompt)
        XCTAssertEqual(model.library.record?.segments.last?.final, false)
    }

    func testBufferedSpeakerEvidenceDoesNotCountAsSilenceAfterACut() async throws {
        let model = try await sharedMic()
        let beginning = "Compare rolling and blue-green deployments"
        let qualifier = "for the standby database."
        let whole = beginning + " " + qualifier
        requests.respond = { [response] input in input.utterance == whole ? "IDEA|" + response : "SKIP|" }
        feed.continuation.yield(.text(.init(track: .microphone, text: beginning, final: true, offset: 0.1,
                                            speaker: 1, forced: true, quietMS: 520, endOffset: 23.58)))
        try await waitUntil("forced segment stored") { model.library.record?.segments.count == 1 }
        try await pause(for: .milliseconds(210), because: "The room mic is still assigning the first frames after the cut to a voice.")
        XCTAssertTrue(requests.sent.isEmpty)
        feed.continuation.yield(.speech(.microphone, .continuing))
        feed.continuation.yield(.text(.init(track: .microphone, text: qualifier, final: true, offset: 24.1,
                                            speaker: 1, endOffset: 26)))
        try await waitUntil("qualifier received") { self.requests.sent.last?.utterance.contains("standby") == true }
        XCTAssertEqual(requests.sent.map(\.utterance), [whole])
    }

    func testAConfirmedImpliedRequestSurvivesTheReplyStartingOnTheSameInput() async throws {
        let model = try await sharedMic()
        let stalled = Locked(true)
        defer { stalled.set(false) }
        requests.respond = { [prompt, response] input in
            guard input.utterance == prompt else { return "SKIP|" }
            try await waitUntil("listener started speaking") { !stalled.value }
            return "IDEA|" + response
        }
        speak(prompt, at: 1, end: 4, mic: true)
        try await waitUntil("judging implied request") { self.requests.active == 1 }
        speak("Let me think.", at: 4.1, end: 5, mic: true)
        try await waitUntil("speakerphone reply") { model.library.record?.segments.count == 2 }
        stalled.set(false)
        try await waitUntil("decisions published") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(requests.sent.count, 2)
        XCTAssertEqual(model.coach.pin?.question, prompt)
        XCTAssertEqual(model.coach.online?.text, response)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testClarificationOnASharedMicDoesNotDecideWhetherToDropTheRequest() async throws {
        let model = try await sharedMic()
        let clarification = "Do you mean on the application servers?"
        let stalled = Locked(true)
        defer { stalled.set(false) }
        requests.respond = { [prompt, response] input in
            guard input.utterance == prompt else { return "SKIP|" }
            try await waitUntil("clarification present") { !stalled.value }
            return "IDEA|" + response
        }
        speak(prompt, at: 1, end: 4, mic: true)
        try await waitUntil("comparison in flight") { self.requests.active == 1 }
        speak(clarification, at: 4.1, end: 6, mic: true)
        try await waitUntil("clarification judged") { self.requests.sent.last?.utterance == clarification }
        stalled.set(false)
        try await waitUntil("clarification and answer published") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertEqual(model.coach.pin?.question, prompt)
        XCTAssertEqual(model.coach.online?.text, response)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testAStandaloneAcknowledgmentAfterACutCannotEraseAnImpliedRequest() async throws {
        let model = try await sharedMic()
        requests.respond = { [response] _ in "IDEA|" + response }
        speak(prompt, at: 0, end: 24, cut: true, mic: true)
        speak("Sure.", at: 24.2, end: 24.55, mic: true)
        speak("Now consider a canary release.", at: 28, end: 30, mic: true)
        try await waitUntil("all words considered") { self.requests.sent.last?.utterance == "Now consider a canary release." }
        XCTAssertEqual(requests.sent.first?.utterance, prompt)
        XCTAssertEqual(requests.sent.last?.recent.compactMap { $0["text"] }, [prompt])
        XCTAssertEqual(model.library.record?.segments.map(\.text), [prompt, "Sure.", "Now consider a canary release."])
    }

    func testANewerImpliedAnswerWinsEvenWhenTheFirstRequestFinishesAfterDismissal() async throws {
        let model = try await sharedMic()
        let follow = "Contrast the costs as well."
        let stalled = Locked(true)
        defer { stalled.set(false) }
        requests.respond = { [prompt, response] input in
            if input.utterance == prompt {
                try await waitUntil("earlier request released") { !stalled.value }
                return "IDEA|" + response
            }
            return "IDEA|Compare spare capacity with duplicate infrastructure."
        }
        speak(prompt, at: 1, end: 4, mic: true)
        try await waitUntil("old request started") { self.requests.active == 1 }
        speak(follow, at: 5, end: 8, mic: true)
        try await waitUntil("new answer shown") { model.coach.online?.pending == false }
        let pin = try XCTUnwrap(model.coach.pin)
        model.coach.dismissPin(pin.id)
        stalled.set(false)
        try await waitUntil("old request finished") { self.requests.active == 0 }
        XCTAssertEqual(model.coach.pin?.question, follow)
        XCTAssertFalse(try XCTUnwrap(model.coach.pin).visible)
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }

    func testLateEarlierSpeechRefreshesTheUnansweredMicrophoneRequest() async throws {
        let model = try await sharedMic()
        let earlier = "We cannot provision a second complete environment."
        let stalled = Locked(true)
        defer { stalled.set(false) }
        requests.respond = { [response] input in
            if input.recent.isEmpty {
                try await waitUntil("old context released") { !stalled.value }
                return "IDEA|" + response
            }
            return "IDEA|Use a rolling update to fit capacity."
        }
        speak(prompt, at: 8, end: 10, mic: true)
        try await waitUntil("started before constraint") { self.requests.active == 1 }
        speak(earlier, at: 1, end: 7, mic: true)
        try await waitUntil("earlier speech stored") { model.library.record?.segments.count == 2 }
        stalled.set(false)
        try await waitUntil("updated decision complete") { model.coach.online?.pending == false && self.requests.active == 0 }
        XCTAssertEqual(requests.sent.last?.recent.compactMap { $0["text"] }, [earlier])
        XCTAssertEqual(model.coach.online?.text, "Use a rolling update to fit capacity.")
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
    }
}
