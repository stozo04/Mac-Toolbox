import XCTest
@testable import Toolbox

@MainActor
final class MeetingCalendarTests: XCTestCase {
    final class Synced: MeetingCalendarAccess {
        var authorized = true
        var requests = 0
        var reads = [String]()
        var items = [MeetingInvite]()

        func choices() async throws -> [MeetingCalendar.Choice] {
            requests += 1
            guard authorized else { throw MeetingFailure("Calendar permission missing.") }
            return [.init(id: "work", title: "Google · Work"), .init(id: "home", title: "Google · Home")]
        }

        func events(_ id: String, start: Date, end: Date) throws -> [MeetingInvite] {
            guard authorized else { throw MeetingFailure("Calendar permission missing.") }
            reads.append(id)
            XCTAssertEqual(end.timeIntervalSince(start), 48 * 3_600)
            return items
        }
    }

    private let current = MeetingInvite(id: "design", title: "Design review", start: Date().addingTimeInterval(-160),
                                        end: Date().addingTimeInterval(1_500), guests: ["Robin"])
    private let next = MeetingInvite(id: "panel", title: "Panel interview", start: Date().addingTimeInterval(120),
                                     end: Date().addingTimeInterval(1_500), guests: ["Lee"])

    func testSelectingTheSyncedCalendarFillsTheDraftWithoutStartingCapture() async throws {
        let files = try meetingFiles()
        let synced = Synced()
        let model = MeetingModel(files: files, calendarAccess: synced)
        await model.open(registerQuit: false)
        model.selectTab(.calendar)
        XCTAssertEqual(synced.requests, 0)
        await model.calendar.loadChoices()
        XCTAssertEqual(synced.requests, 1)
        XCTAssertEqual(model.calendar.calendars.map(\.id), ["work", "home"])
        XCTAssertTrue(synced.reads.isEmpty)
        let past = MeetingInvite(id: "closed", title: "Already over", start: Date().addingTimeInterval(-300), end: Date().addingTimeInterval(-1))
        synced.items = [current, past, current]
        await model.chooseCalendar("work")
        XCTAssertEqual(synced.reads, ["work"])
        XCTAssertEqual(model.calendar.events, [current])
        model.selectTab(.current)
        XCTAssertEqual(model.invite, current)
        XCTAssertEqual(model.library.title, current.title)
        XCTAssertTrue(model.ready)
        XCTAssertFalse(model.running)
        XCTAssertNil(model.library.record)
        XCTAssertNil(model.sheet)
        await model.library.flush()
        let saved = try files.read("settings.json", fallback: MeetingSettings())
        XCTAssertEqual(saved.calendarID, "work")
        XCTAssertEqual(try files.read("draft.json", fallback: MeetingDraft()), MeetingDraft())
        let reopened = MeetingModel(files: files, calendarAccess: synced)
        await reopened.open(registerQuit: false)
        XCTAssertEqual(reopened.invite, current)
        XCTAssertEqual(synced.reads, ["work", "work"])
        XCTAssertEqual(synced.requests, 1)
        await reopened.chooseCalendar(nil)
        XCTAssertNil(reopened.invite)
        XCTAssertTrue(reopened.calendar.events.isEmpty)
        XCTAssertTrue(reopened.calendar.calendars.isEmpty)
        XCTAssertNil(reopened.library.settings.calendarID)
        await reopened.library.flush()
    }

    func testNewMeetingDoesNotAutomaticallyReuseTheEventJustFinished() async throws {
        let synced = Synced()
        synced.items = [current]
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.chooseCalendar("work")
        model.library.begin(invite: model.invite, replay: false)
        await model.library.finish(failed: false)
        XCTAssertNil(model.library.record?.invite, "Saving invite details is opt-in")
        model.newMeeting()
        await model.refreshIfNeeded(force: true)
        XCTAssertNil(model.invite)
        XCTAssertTrue(model.library.draft.title.isEmpty)
        synced.items = [current, next]
        await model.refreshIfNeeded(force: true)
        XCTAssertEqual(model.invite, next)
        XCTAssertEqual(model.calendar.events, [current, next])
        model.useCalendarEvent(current)
        await model.refreshIfNeeded(force: true)
        XCTAssertEqual(model.invite, current, "The user can explicitly select the earlier invitation again")
        await model.library.flush()
    }

    func testMultipleEventsAndManualEditsRequireAnExplicitChoice() async throws {
        let synced = Synced()
        synced.items = [next, current]
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.chooseCalendar("work")
        XCTAssertNil(model.invite)
        model.library.draft = MeetingDraft(title: "An edited title", notes: "My notes", edited: true)
        model.useCalendarEvent(current)
        synced.items = [next]
        await model.refreshIfNeeded(force: true)
        XCTAssertNil(model.invite)
        XCTAssertEqual(model.library.title, "An edited title")
        XCTAssertEqual(model.library.draft.notes, "My notes")
        await model.chooseCalendar(nil)
        XCTAssertEqual(model.library.title, "An edited title")
        await model.library.flush()
    }

    func testLosingCalendarAccessClearsStaleInvitationsAndAccountNames() async throws {
        let synced = Synced()
        synced.items = [current]
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.calendar.loadChoices()
        await model.chooseCalendar("work")
        model.useCalendarEvent(current)
        synced.authorized = false
        await model.refreshIfNeeded(force: true)
        XCTAssertNotNil(model.calendar.error)
        XCTAssertNil(model.calendar.updated)
        XCTAssertNil(model.invite)
        XCTAssertTrue(model.calendar.events.isEmpty)
        XCTAssertTrue(model.calendar.calendars.isEmpty)
        XCTAssertTrue(model.library.draft.title.isEmpty)
        XCTAssertTrue(model.ready)
        synced.authorized = true
        await model.refreshIfNeeded()
        XCTAssertEqual(model.invite, current)
        model.select(nil)
        await model.refreshIfNeeded(force: true)
        XCTAssertNil(model.invite, "Explicit removal survives a successful refresh")
        await model.chooseCalendar(nil)
        await model.library.flush()
    }

    func testRevocationBeforeChoosingACalendarForgetsTheListWithoutRequestingAccess() async throws {
        let synced = Synced()
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.calendar.loadChoices()
        XCTAssertEqual(model.calendar.calendars.count, 2)
        synced.authorized = false
        await model.refreshIfNeeded()
        XCTAssertTrue(model.calendar.calendars.isEmpty)
        XCTAssertEqual(synced.requests, 1)
        XCTAssertTrue(synced.reads.isEmpty)
        await model.library.flush()
    }

    func testRevocationWhileReviewingClearsTheOfferEvenInsideTheRefreshInterval() async throws {
        for stage in [MeetingSheet.setup, .startAssistant, .transcriptOnly, .invite] {
            let synced = Synced()
            synced.items = [current]
            let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
            await model.open(registerQuit: false)
            await model.chooseCalendar("work")
            XCTAssertEqual(model.invite, current)
            model.sheet = stage
            synced.authorized = false
            await model.refreshIfNeeded()
            XCTAssertNil(model.invite)
            XCTAssertNil(model.sheet)
            XCTAssertTrue(model.calendar.events.isEmpty)
            XCTAssertFalse(model.canConfirmAssistant)
            XCTAssertFalse(model.running)
            XCTAssertEqual(synced.reads, ["work"])
            await model.chooseCalendar(nil)
            await model.library.flush()
        }
    }

    func testEditedGuestsWithTheSameEventIDInvalidateAnOpenSourceReview() async throws {
        let synced = Synced()
        synced.items = [current]
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.chooseCalendar("work")
        model.sheet = .startAssistant
        var changed = current
        changed.guests = ["A different guest"]
        synced.items = [changed]
        await model.refreshIfNeeded(force: true)
        XCTAssertNil(model.sheet)
        XCTAssertFalse(model.canConfirmAssistant)
        XCTAssertNotEqual(model.invite, current)
        XCTAssertFalse(model.running)
        await model.chooseCalendar(nil)
        await model.library.flush()
    }

    func testAccessRevokedDuringStartupDoesNotCommitCalendarDetails() async throws {
        let synced = Synced()
        synced.items = [current]
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced) { _, _, _, _, _, output in
            MeetingFixture(feed, output: output)
        }
        await model.open(registerQuit: false)
        await model.chooseCalendar("work")
        model.library.settings.includeInvite = true
        await model.library.flush()
        model.start(assistant: false)
        XCTAssertEqual(model.phase, .starting)
        synced.authorized = false
        feed.continuation.yield(.ready(MeetingMetrics.now))
        try await waitUntil("startup resolved") { model.phase == .idle || model.phase == .live }
        XCTAssertEqual(model.phase, .idle)
        XCTAssertNil(model.library.record)
        XCTAssertNil(model.invite)
        XCTAssertTrue(model.library.history.isEmpty)
        if model.running { model.stop() }
        await model.library.flush()
    }

    func testACanceledEventClosesTheStaleInvitationWithoutLosingAnEditedTitle() async throws {
        let synced = Synced()
        synced.items = [current]
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.chooseCalendar("work")
        model.library.draft = MeetingDraft(title: "Manual title", notes: "My notes", edited: true)
        model.sheet = .invite
        synced.items = []
        await model.refreshIfNeeded(force: true)
        XCTAssertNil(model.sheet)
        XCTAssertNil(model.invite)
        XCTAssertEqual(model.library.title, "Manual title")
        XCTAssertEqual(model.library.draft.notes, "My notes")
        await model.chooseCalendar(nil)
        await model.library.flush()
    }
}
