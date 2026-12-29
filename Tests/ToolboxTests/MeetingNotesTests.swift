import Foundation
import XCTest
@testable import Toolbox

@MainActor private final class NoteService: MeetingNotesProvider {
    var notesDestination: MeetingNotesDestination? = .init(account: "mock-a", label: "Sample", model: "fixture")
    var requests = [MeetingNoteReview]()
    var fail = false
    var output = "A trial was agreed.\n• Morgan will review it on Friday."

    func generate(_ approved: MeetingNoteReview, update: @escaping @Sendable (String) async -> Void) async throws -> Int {
        requests.append(approved)
        await update("A trial")
        if fail { throw MeetingFailure("Test response was interrupted.") }
        await update(output)
        return 2
    }
}

final class MeetingNotesTests: XCTestCase {
    @MainActor private func fixture() async throws -> (MeetingLibrary, NoteService, MeetingNoteMaker) {
        let store = MeetingLibrary(try meetingFiles(), performance: MeetingPerformance())
        await store.open()
        store.draft.title = "Private event title"
        store.draft.notes = "Keep typed notes separate."
        store.begin(invite: nil, replay: false)
        let provider = NoteService()
        let maker = MeetingNoteMaker(plan: provider, library: store)
        return (store, provider, maker)
    }

    func testSummaryWithoutSourceStillOpensTheOriginalTranscriptAndTypedNotes() throws {
        var record = MeetingRecord(title: "Project review", notes: "Follow up", input: "Mic", model: "Local")
        record.segments = [MeetingTurn(text: "Let's schedule it.", final: true, offset: 3, sequence: 1, track: .microphone)]
        record.generatedNotes = MeetingGeneratedNotes(text: "Schedule a review.", turns: 1, source: nil)
        let data = try JSONEncoder().encode(record)
        XCTAssertFalse(try XCTUnwrap(String(data: data, encoding: .utf8)).contains("\"source\""))
        let reopened = try JSONDecoder().decode(MeetingRecord.self, from: data).validated()
        XCTAssertEqual(reopened.notes, record.notes)
        XCTAssertEqual(reopened.segments, record.segments)
        let notes = try XCTUnwrap(reopened.generatedNotes)
        XCTAssertEqual(notes.text, "Schedule a review.")
        XCTAssertFalse(notes.matches(reopened))
    }

    func testSharedMicrophoneNotesKeepTheReviewExactAndAvoidGuessingWhoSpoke() throws {
        let transcript = [
            "This is Robin. Hi Robyn. This is Lee.",
            "Can you send a sample today? Yes. We may decide in three weeks.",
            "If we move forward, would you be... Correct."
        ]
        let lines = transcript.enumerated().map { index, text in
            MeetingTurn(text: text, final: true, offset: Double(index * 10), sequence: index, track: .microphone)
        }
        let record = MeetingRecord(title: "Private client name", notes: "Private answer", status: "complete", segments: lines,
                                   input: "Microphone", model: "Fixture", speakerNames: ["mic": "Local name"])
        let destination = MeetingNotesDestination(account: "fictional", label: "Test", model: "fixture")
        let review = try XCTUnwrap(MeetingNoteReview(record: record, destination: destination))
        let data = try XCTUnwrap(review.request(token: "inert").httpBody)
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let messages = try XCTUnwrap(request["input"] as? [[String: String]])
        XCTAssertEqual(messages, [["role": "user", "content": review.transcript]])
        XCTAssertEqual(review.transcript, zip(["00:00", "00:10", "00:20"], transcript).map { "[\($0)] Unknown speaker — \($1)" }.joined(separator: "\n"))
        let directions = try XCTUnwrap(request["instructions"] as? String)
        XCTAssertTrue(directions.contains("Next steps"))
        XCTAssertTrue(directions.contains("multiple people"))
        XCTAssertTrue(directions.contains("truncated"))
        let payload = try XCTUnwrap(String(data: data, encoding: .utf8))
        for excluded in [record.title, record.notes, "Local name"] {
            XCTAssertFalse(payload.contains(excluded))
        }
    }

    @MainActor func testOnlyApprovedFinalTextAndLabelsGoIntoOneStreamingRequest() async throws {
        let (store, provider, maker) = try await fixture()
        maker.prepare()
        XCTAssertNil(maker.review)
        store.receive(.init(track: .microphone, text: "Not finished", final: false, offset: 0))
        maker.prepare()
        XCTAssertNil(maker.review)
        let turn = try XCTUnwrap(store.receive(.init(track: .system, text: "Let’s do a trial.", final: true, offset: 2, speaker: 1)))
        store.name(turn, as: "Morgan")
        maker.prepare()
        let review = try XCTUnwrap(maker.review)
        XCTAssertTrue(provider.requests.isEmpty)
        XCTAssertEqual(review.transcript, "[00:02] Morgan — Let’s do a trial.")
        store.receive(.init(track: .microphone, text: "Late addition", final: true, offset: 4))
        XCTAssertTrue(maker.approve(review.id))
        XCTAssertFalse(maker.approve(review.id))
        try await waitUntil("the note stream finished") { !maker.busy }
        XCTAssertEqual(provider.requests.count, 1)
        let request = try XCTUnwrap(provider.requests.first).request(token: "inert")
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["stream"] as? Bool, true)
        XCTAssertEqual(json["store"] as? Bool, false)
        XCTAssertEqual(json["model"] as? String, "fixture")
        let messages = try XCTUnwrap(json["input"] as? [[String: String]])
        XCTAssertEqual(messages, [["role": "user", "content": review.transcript]])
        XCTAssertEqual(store.record?.notes, "Keep typed notes separate.")
        XCTAssertEqual(store.record?.generatedNotes?.text, provider.output)
        XCTAssertEqual(store.record?.generatedNotes?.turns, 1)
        let stored = try XCTUnwrap(store.record)
        XCTAssertFalse(try XCTUnwrap(stored.generatedNotes).matches(stored))
        await store.finish(failed: false)
    }

    @MainActor func testApprovalDoesNotSurviveDismissalModelAccountOrMeetingChanges() async throws {
        let (store, provider, maker) = try await fixture()
        store.receive(.init(track: .system, text: "A finished line.", final: true, offset: 1))
        let original = provider.notesDestination
        maker.prepare()
        let cancel = try XCTUnwrap(maker.review)
        maker.dismiss()
        XCTAssertFalse(maker.approve(cancel.id))
        for change in [MeetingNotesDestination(account: "mock-a", label: "Sample", model: "different"),
                       MeetingNotesDestination(account: "mock-b", label: "Sample", model: "fixture"), nil] {
            provider.notesDestination = original
            maker.prepare()
            let review = try XCTUnwrap(maker.review)
            provider.notesDestination = change
            XCTAssertFalse(maker.canApprove(review.id))
            XCTAssertFalse(maker.approve(review.id))
        }
        maker.prepare()
        let offline = try XCTUnwrap(maker.review)
        XCTAssertThrowsError(try offline.request(token: "inert"))
        provider.notesDestination = original
        XCTAssertFalse(maker.approve(offline.id))
        maker.prepare()
        let late = try XCTUnwrap(maker.review)
        await store.finish(failed: false)
        store.newDraft()
        XCTAssertFalse(maker.approve(late.id))
        XCTAssertTrue(provider.requests.isEmpty)
        await store.flush()
    }

    @MainActor func testRenamesInvalidateSummaryAndFailedRegenerationPreservesBothNotes() async throws {
        let (store, provider, maker) = try await fixture()
        let turn = try XCTUnwrap(store.receive(.init(track: .system, text: "I’ll review it on Friday.", final: true, offset: 12, speaker: 2)))
        store.name(turn, as: "Morgan")
        await store.finish(failed: false)
        maker.prepare()
        XCTAssertTrue(maker.approve(try XCTUnwrap(maker.review).id))
        try await waitUntil("generated notes persisted") { !maker.busy && store.saved }
        let initial = try XCTUnwrap(store.record)
        let notes = try XCTUnwrap(initial.generatedNotes)
        XCTAssertTrue(notes.matches(initial))
        store.name(turn, as: "Taylor")
        XCTAssertFalse(notes.matches(try XCTUnwrap(store.record)))
        provider.fail = true
        maker.prepare()
        let retry = try XCTUnwrap(maker.review)
        XCTAssertTrue(retry.transcript.contains("Taylor"))
        XCTAssertTrue(maker.approve(retry.id))
        try await waitUntil("failed regeneration") { !maker.busy }
        XCTAssertNotNil(maker.error)
        XCTAssertTrue(maker.partial.isEmpty)
        XCTAssertNil(maker.review)
        XCTAssertFalse(maker.approve(retry.id))
        await store.flush()
        let reopened = MeetingLibrary(store.files, performance: MeetingPerformance())
        await reopened.open()
        let saved = try XCTUnwrap(reopened.history.first)
        XCTAssertEqual(saved.generatedNotes, notes)
        XCTAssertEqual(saved.name(for: turn), "Taylor")
        XCTAssertEqual(saved.notes, "Keep typed notes separate.")
        XCTAssertEqual(saved.segments.count, 1)
        XCTAssertFalse(notes.matches(saved))
    }

    @MainActor func testCancelledJobCannotPublishOrReuseApproval() async throws {
        let (store, provider, maker) = try await fixture()
        store.receive(.init(track: .system, text: "A finished line.", final: true, offset: 1))
        maker.prepare()
        let review = try XCTUnwrap(maker.review)
        XCTAssertTrue(maker.approve(review.id))
        maker.cancel()
        XCTAssertFalse(maker.busy)
        XCTAssertFalse(maker.approve(review.id))
        await store.finish(failed: false)
        XCTAssertTrue(provider.requests.isEmpty)
        XCTAssertNil(store.record?.generatedNotes)
    }
}
