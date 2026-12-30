import XCTest
@testable import Toolbox

@MainActor
final class MeetingSpeakerphoneTests: MeetingCoachingTestCase {
    func testOneMicrophoneCarriesBothVoicesWithoutAttributingEitherToTheListener() async throws {
        let model = try await meeting { model in
            model.library.settings.system = false
            model.library.settings.name = "Taylor"
        }
        let prompt = "How can two customers safely try to book the same seat?"
        let advice = "Reserve the seat atomically. Expire abandoned holds."
        let reply = "I would enforce a unique seat reservation."
        requests.respond = { input in input.utterance == prompt ? "IDEA|" + advice : "SKIP|" }
        speak(prompt, at: 2, end: 6, mic: true)
        try await waitUntil("one input still receives guidance") { model.coach.online?.pending == false }
        speak(reply, at: 8, end: 12, mic: true)
        try await waitUntil("the next speaker shares the same input") { self.requests.sent.last?.utterance == reply }
        let latest = try XCTUnwrap(requests.sent.last)
        XCTAssertEqual(latest.speaker, "Unknown speaker")
        XCTAssertEqual(latest.recent.compactMap { $0["speaker"] }, ["Unknown speaker"])
        XCTAssertEqual(latest.recent.compactMap { $0["text"] }, [prompt])
        XCTAssertEqual(model.coach.pin?.visible, true)
        XCTAssertEqual(model.coach.online?.text, advice)
        let record = try XCTUnwrap(model.library.record)
        XCTAssertEqual(record.segments.map(\.text), [prompt, reply])
        XCTAssertEqual(record.segments.map(record.name), ["Unknown speaker", "Unknown speaker"])
        let review = try XCTUnwrap(MeetingNoteReview(record: record, destination: nil))
        XCTAssertFalse(review.transcript.contains("Taylor"))
        XCTAssertFalse(review.transcript.contains(advice))
        let first = try XCTUnwrap(record.segments.first)
        model.library.name(first, as: "Recruiter")
        let named = try XCTUnwrap(model.library.record)
        XCTAssertEqual(named.segments.map(named.name), ["Recruiter", "Unknown speaker"])
    }

    func testNamingMySharedMicLineDoesNotSilenceQuestionsAddressedToMe() async throws {
        let model = try await meeting { model in
            model.library.settings.system = false
            model.library.settings.name = "Taylor"
        }
        speak("I can take the release.", at: 2, end: 4, mic: true)
        try await waitUntil("statement checked") { model.performance.stats[.completion]?.count == 1 }
        let first = try XCTUnwrap(model.library.record?.segments.first)
        model.library.name(first, as: "TAYLOR")
        let guidance = "Keep the old release ready. Shift traffic back."
        requests.respond = { _ in "IDEA|" + guidance }
        speak("Taylor, how would you handle a rollback?", at: 6, end: 10, mic: true)
        try await waitUntil("rollback answer visible") { model.coach.online?.pending == false }
        XCTAssertEqual(model.coach.online?.text, guidance)
        let latest = try XCTUnwrap(requests.sent.last)
        XCTAssertEqual(latest.speaker, "Unknown speaker")
        XCTAssertEqual(latest.recent.compactMap { $0["speaker"] }, ["Unknown speaker"])
        XCTAssertTrue(latest.utterance.contains("rollback"))
    }

    func testSharedMicCanRepairOneWrongSpeakerNumberWithoutRenamingBothPeople() async throws {
        let files = try meetingFiles()
        let library = MeetingLibrary(files, performance: MeetingPerformance())
        await library.open()
        library.settings.microphone = true
        library.settings.system = false
        library.begin(invite: nil, replay: false)
        let question = try XCTUnwrap(library.receive(.init(track: .microphone, text: "Who owns the release?", final: true, offset: 1, speaker: 2)))
        library.receive(.init(track: .microphone, text: "I own it.", final: true, offset: 5, speaker: 2))
        library.name(question, as: "Interviewer")
        await library.finish(failed: false)
        let reloaded = MeetingLibrary(files, performance: MeetingPerformance())
        await reloaded.open()
        let saved = try XCTUnwrap(reloaded.history.first)
        XCTAssertEqual(saved.segments.map(saved.name), ["Interviewer", "Unknown speaker 2"])
        let review = try XCTUnwrap(MeetingNoteReview(record: saved, destination: nil))
        XCTAssertTrue(review.transcript.contains("Interviewer — Who owns the release?"))
        XCTAssertTrue(review.transcript.contains("Unknown speaker 2 — I own it."))
        XCTAssertEqual(saved.segments.map(\.speaker), [2, 2])
        XCTAssertEqual(saved.segments.map(saved.sourceLabel), ["Unknown speaker 2", "Unknown speaker 2"])
    }

    func testSharedSpeakerGroupEditKeepsOtherLineCorrections() async throws {
        let library = MeetingLibrary(try meetingFiles(), performance: MeetingPerformance())
        await library.open()
        library.settings.microphone = true
        library.settings.system = false
        library.begin(invite: nil, replay: false)
        let first = try XCTUnwrap(library.receive(.init(track: .microphone, text: "Who owns it?", final: true, offset: 1, speaker: 2)))
        let second = try XCTUnwrap(library.receive(.init(track: .microphone, text: "I do.", final: true, offset: 4, speaker: 2)))
        library.receive(.init(track: .microphone, text: "I'll send a link.", final: true, offset: 6, speaker: 2))
        library.name(first, as: "Host")
        library.name(second, as: "Taylor", allLines: true)
        let group = try XCTUnwrap(library.record)
        XCTAssertEqual(group.segments.map(group.name), ["Host", "Taylor", "Taylor"])
        library.name(second, as: "Jordan")
        XCTAssertEqual(library.record?.name(for: second), "Jordan")
        library.name(second, as: "")
        XCTAssertEqual(library.record?.name(for: second), "Taylor")
        library.name(first, as: "Dana", allLines: true)
        let renamed = try XCTUnwrap(library.record)
        XCTAssertEqual(renamed.segments.map(renamed.name), ["Dana", "Dana", "Dana"])
        await library.finish(failed: false)
    }

    func testHistoricalSingleMicTranscriptCannotAssertTheCandidateSaidEveryLine() async throws {
        let files = try meetingFiles()
        let review = MeetingSourceReview(files, performance: MeetingPerformance())
        let turn = MeetingTurn(text: "I manage the store.", final: true, offset: 0, sequence: 0, track: .microphone)
        let record = MeetingRecord(title: "First round", notes: "", status: "complete", segments: [turn],
                                   input: "Microphone", model: "Local", speakerNames: ["mic": "Taylor"])
        review.open(.init(.interview, "Acorn"), facts: [], practice: [], history: [record])
        try await waitUntil("single microphone review") { !review.reading }
        let excerpt = try XCTUnwrap(review.chosen.items.first)
        XCTAssertTrue(excerpt.text.hasSuffix("Unknown speaker: " + turn.text))
        XCTAssertFalse(excerpt.text.contains("Taylor"))
        XCTAssertFalse(excerpt.text.contains("You:"))
        XCTAssertNil(MeetingResponses.live("QUOTE:D1|I manage the", sources: [excerpt], complete: true))
        XCTAssertNil(MeetingResponses.live("D1|I manage the store.", sources: [excerpt], complete: true))
    }

    func testACompletedRecordingCanHaveAnUnresolvedDraftWithoutAFalseInterruption() async throws {
        for failed in [false, true] {
            let library = MeetingLibrary(try meetingFiles(), performance: MeetingPerformance())
            await library.open()
            library.begin(invite: nil, replay: false)
            library.receive(.init(track: .microphone, text: "It might be", final: false, offset: 5))
            library.receive(.init(track: .microphone, text: "Check the written terms.", final: true, offset: 10))
            await library.finish(failed: failed)
            let saved = try XCTUnwrap(library.history.first)
            XCTAssertEqual(saved.status, failed ? "interrupted" : "complete")
            XCTAssertEqual(saved.segments.map(\.final), [false, true])
            let review = try XCTUnwrap(MeetingNoteReview(record: saved, destination: nil))
            XCTAssertEqual(review.turns, 1)
            XCTAssertEqual(review.transcript, "[00:10] Unknown speaker — Check the written terms.")
        }
    }

    func testMicWithASeparateCallTrackKeepsItsNameAndOverlapNeverGetsOne() async throws {
        let library = MeetingLibrary(try meetingFiles(), performance: MeetingPerformance())
        await library.open()
        library.settings.name = "Taylor"
        library.settings.system = true
        library.begin(invite: nil, replay: false)
        library.receive(.init(track: .microphone, text: "My example.", final: true, offset: 1))
        library.receive(.init(track: .system, text: "More, please.", final: true, offset: 3, speaker: 2))
        library.receive(.init(track: .microphone, text: "Second part.", final: true, offset: 5))
        let mixed = try XCTUnwrap(library.receive(.init(track: .system, text: "Both.", final: true, offset: 8, overlap: true)))
        library.name(mixed, as: "Someone")
        let record = try XCTUnwrap(library.record)
        XCTAssertEqual(record.segments.map(record.name), ["Taylor", "Speaker 2", "Taylor", "Overlapping voices"])
        await library.finish(failed: false)
    }
}
