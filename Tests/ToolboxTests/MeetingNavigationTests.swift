import XCTest
@testable import Toolbox

@MainActor
final class MeetingNavigationTests: XCTestCase {
    private let first = MeetingInvite(id: "one", title: "Design review", start: .now, end: Date().addingTimeInterval(1_500))
    private let second = MeetingInvite(id: "two", title: "Panel interview", start: Date().addingTimeInterval(120), end: Date().addingTimeInterval(2_000))

    private func finishedMeeting() async throws -> MeetingModel {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        model.select(first)
        model.library.draft.notes = "Keep this with the first meeting."
        model.library.begin(invite: first, replay: false)
        let id = try XCTUnwrap(model.library.record?.id)
        model.library.receive(.init(track: .microphone, text: "Ship the prototype.", final: true, offset: 1))
        model.library.saveNotes(.init(text: "Prepare a prototype.", turns: 1, source: nil), for: id)
        await model.library.finish(failed: false)
        XCTAssertTrue(model.finished)
        XCTAssertTrue(model.library.saved)
        XCTAssertEqual(model.tab, .current)
        model.library.selection = model.library.record
        model.tab = .history
        return model
    }

    func testCurrentAfterHistoryOpensAnIdleDraftAndKeepsTheFinishedMeeting() async throws {
        let model = try await finishedMeeting()
        let record = try XCTUnwrap(model.library.record)
        model.selectTab(.current)
        XCTAssertEqual(model.tab, .current)
        XCTAssertTrue(model.ready)
        XCTAssertFalse(model.focused)
        XCTAssertFalse(model.running)
        XCTAssertNil(model.sheet)
        XCTAssertNil(model.library.record)
        XCTAssertEqual(model.library.draft, MeetingDraft())
        XCTAssertNil(model.invite)
        await model.library.flush()
        await model.library.reload()
        XCTAssertEqual(model.library.history, [record])
        XCTAssertEqual(record.generatedNotes?.text, "Prepare a prototype.")
        XCTAssertEqual(record.notes, "Keep this with the first meeting.")
    }

    func testUseThisMeetingAfterFinishPicksTheNewEventInOneStep() async throws {
        let model = try await finishedMeeting()
        model.selectTab(.calendar)
        XCTAssertTrue(model.finished)
        model.useCalendarEvent(second)
        XCTAssertEqual(model.tab, .current)
        XCTAssertTrue(model.ready)
        XCTAssertNil(model.library.record)
        XCTAssertEqual(model.invite, second)
        XCTAssertEqual(model.library.title, second.title)
        XCTAssertEqual(model.library.draft.notes, "")
        XCTAssertFalse(model.running)
        XCTAssertNil(model.sheet)
        XCTAssertEqual(model.library.history.first?.title, first.title)
        await model.library.flush()
    }

    func testCurrentNeverClearsAnExistingDraftOrAnUnsavedChange() async throws {
        let model = try await finishedMeeting()
        let record = try XCTUnwrap(model.library.record)
        let line = try XCTUnwrap(record.segments.first)
        model.library.name(line, as: "Morgan")
        XCTAssertFalse(model.library.saved)
        model.selectTab(.calendar)
        model.useCalendarEvent(second)
        XCTAssertEqual(model.tab, .calendar)
        model.selectTab(.current)
        XCTAssertEqual(model.tab, .current)
        XCTAssertEqual(model.library.record?.id, record.id)
        XCTAssertEqual(model.library.record?.name(for: line), "Morgan")
        await model.library.flush()
        model.newMeeting()
        model.select(first)
        let draft = MeetingDraft(title: "Edited title", notes: "Questions to ask", edited: true)
        model.library.draft = draft
        model.selectTab(.calendar)
        model.selectTab(.current)
        XCTAssertEqual(model.library.draft, draft)
        XCTAssertEqual(model.invite, first)
        model.useCalendarEvent(second)
        XCTAssertEqual(model.invite, second)
        XCTAssertEqual(model.library.draft, draft)
        await model.library.flush()
    }

    func testCurrentReturnsToLiveAndPausedSessionsWithoutSwitchingTheEvent() async throws {
        let feed = MeetingFixture.Feed.makeStream()
        let model = MeetingModel(files: try meetingFiles()) { _, _, _, _, _, output in MeetingFixture(feed, output: output) }
        await model.open(registerQuit: false)
        model.select(first)
        model.start(assistant: false)
        feed.continuation.yield(.ready(MeetingMetrics.now))
        try await waitUntil("live meeting") { model.phase == .live }
        let id = try XCTUnwrap(model.library.record?.id)
        for phase in [MeetingModel.Phase.live, .paused] {
            model.selectTab(.calendar)
            model.useCalendarEvent(second)
            XCTAssertEqual(model.tab, .calendar)
            model.selectTab(.current)
            XCTAssertEqual(model.invite, first)
            XCTAssertEqual(model.library.record?.id, id)
            XCTAssertEqual(model.phase, phase)
            if phase == .live {
                model.pause()
                try await waitUntil("paused meeting") { model.phase == .paused }
            }
        }
        model.stop()
        try await waitUntil("saved after pause") { model.finished }
    }
}
