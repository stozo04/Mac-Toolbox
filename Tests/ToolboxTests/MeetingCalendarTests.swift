import EventKit
import XCTest
@testable import Toolbox

@MainActor
final class MeetingCalendarTests: XCTestCase {
    final class Synced: MeetingCalendarAccess {
        var authorization: EKAuthorizationStatus = .fullAccess
        var decision: EKAuthorizationStatus = .fullAccess
        var requests = 0
        var reads = [String]()
        var items = [MeetingInvite]()
        var failure: Error?

        func choices() async throws -> [MeetingCalendar.Choice] {
            requests += 1
            if let failure { throw failure }
            if authorization == .notDetermined { authorization = decision }
            guard authorization == .fullAccess else { throw MeetingFailure("Calendar permission missing.", calendar: .accessOff) }
            return [.init(id: "work", title: "Google · Work"), .init(id: "home", title: "Google · Home")]
        }

        func events(_ id: String, start: Date, end: Date) throws -> [MeetingInvite] {
            guard authorization == .fullAccess else { throw MeetingFailure("Calendar permission missing.", calendar: .accessOff) }
            reads.append(id)
            if let failure { throw failure }
            XCTAssertEqual(end.timeIntervalSince(start), 48 * 3_600)
            return items
        }
    }

    private let current = MeetingInvite(id: "design", title: "Design review", start: Date().addingTimeInterval(-160),
                                        end: Date().addingTimeInterval(1_500), guests: ["Robin"])
    private let next = MeetingInvite(id: "panel", title: "Panel interview", start: Date().addingTimeInterval(120),
                                     end: Date().addingTimeInterval(1_500), guests: ["Lee"])

    func testSavedCalendarWithoutPermissionDecisionNeverPromptsPassively() async throws {
        let synced = Synced()
        synced.authorization = .notDetermined
        let files = try meetingFiles()
        try files.store(MeetingSettings(calendarID: "work"), in: "settings.json")
        let model = MeetingModel(files: files, calendarAccess: synced)
        await model.open(registerQuit: false)
        model.selectTab(.calendar)
        await model.refreshIfNeeded(force: true)
        XCTAssertFalse(model.checkCalendarAccess())
        let message = try XCTUnwrap(model.calendar.error)
        XCTAssertFalse(message.contains("System Settings"))
        XCTAssertEqual(model.calendar.recovery, .request)
        XCTAssertEqual(model.library.settings.calendarID, "work")
        XCTAssertTrue(synced.reads.isEmpty)
        XCTAssertEqual(synced.requests, 0)
        await model.library.flush()
    }

    func testGrantKeepsTheSavedCalendarAndRefreshesEvents() async throws {
        let synced = Synced()
        synced.authorization = .notDetermined
        synced.items = [current]
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.chooseCalendar("work")
        XCTAssertEqual(model.calendar.recovery, .request)
        await model.recoverCalendar()
        XCTAssertEqual(synced.requests, 1)
        XCTAssertEqual(synced.reads, ["work"])
        XCTAssertNil(model.calendar.error)
        XCTAssertNil(model.calendar.recovery)
        XCTAssertEqual(model.library.settings.calendarID, "work")
        XCTAssertEqual(model.calendar.events, [current])
        XCTAssertEqual(model.invite, current)
        await model.library.flush()
    }

    func testGrantOffersReplacementWhenTheCalendarHasDisappeared() async throws {
        let synced = Synced()
        synced.authorization = .notDetermined
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.chooseCalendar("removed")
        await model.recoverCalendar()
        XCTAssertNil(model.library.settings.calendarID)
        XCTAssertEqual(model.calendar.calendars.map(\.id), ["work", "home"])
        XCTAssertTrue(synced.reads.isEmpty)
        await model.chooseCalendar("home")
        XCTAssertEqual(synced.reads, ["home"])
        XCTAssertEqual(synced.requests, 1)
        await model.library.flush()
    }

    func testDecliningAndRestoringInSettingsKeepsTheSavedCalendar() async throws {
        let synced = Synced()
        synced.authorization = .notDetermined
        synced.decision = .denied
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.chooseCalendar("home")
        await model.recoverCalendar()
        XCTAssertEqual(model.calendar.recovery, .settings)
        XCTAssertEqual(model.library.settings.calendarID, "home")
        await model.refreshIfNeeded(force: true)
        XCTAssertTrue(synced.reads.isEmpty)
        synced.authorization = .fullAccess
        await model.refreshIfNeeded()
        XCTAssertNil(model.calendar.error)
        XCTAssertEqual(synced.reads, ["home"])
        XCTAssertEqual(synced.requests, 1)
        await model.library.flush()
    }

    func testUnavailablePermissionsNeverRequestAndShowTheMatchingGuidance() async throws {
        let synced = Synced()
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        for status in [EKAuthorizationStatus.denied, .writeOnly, .restricted] {
            synced.authorization = status
            await model.chooseCalendar(nil)
            XCTAssertEqual(model.calendar.recovery, status == .restricted ? .restricted : .settings)
            await model.chooseCalendar("work")
            await model.refreshIfNeeded(force: true)
            await model.calendar.loadChoices()
            XCTAssertEqual(model.calendar.recovery, status == .restricted ? .restricted : .settings)
            XCTAssertEqual(model.calendar.error?.contains("System Settings"), status != .restricted)
        }
        XCTAssertTrue(synced.reads.isEmpty)
        XCTAssertEqual(synced.requests, 0)
        await model.library.flush()
    }

    func testRequestErrorIsStillVisibleAfterAPassiveCheck() async throws {
        let synced = Synced()
        synced.authorization = .notDetermined
        synced.failure = MeetingFailure("Open the signed app.", calendar: .unsignedApp)
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.chooseCalendar("work")
        await model.recoverCalendar()
        await model.refreshIfNeeded()
        XCTAssertEqual(model.calendar.recovery, .request)
        XCTAssertEqual(model.calendar.error, "Open the signed app.")
        XCTAssertEqual(synced.requests, 1)
        await model.library.flush()
    }

    func testMissingCalendarAfterSettingsOffersAnotherChoice() async throws {
        let synced = Synced()
        synced.authorization = .denied
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.chooseCalendar("removed")
        synced.authorization = .fullAccess
        synced.failure = MeetingFailure("Missing.", calendar: .calendarMissing)
        await model.refreshIfNeeded(force: true)
        XCTAssertEqual(model.calendar.recovery, .choose)
        XCTAssertEqual(synced.requests, 0)
        synced.failure = nil
        await model.recoverCalendar()
        XCTAssertNil(model.library.settings.calendarID)
        XCTAssertEqual(model.calendar.calendars.map(\.id), ["work", "home"])
        await model.library.flush()
    }

    func testDirectGoogleCalendarIgnoresMacPermissions() async throws {
        let synced = Synced()
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        model.library.settings.calendarID = MeetingCalendar.direct
        for status in [EKAuthorizationStatus.notDetermined, .denied, .writeOnly, .restricted] {
            synced.authorization = status
            XCTAssertTrue(model.checkCalendarAccess())
            await model.recoverCalendar()
            XCTAssertNil(model.calendar.recovery)
            XCTAssertNil(model.calendar.error)
        }
        XCTAssertTrue(synced.reads.isEmpty)
        XCTAssertEqual(synced.requests, 0)
        await model.library.flush()
    }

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

    func testCancellationKeepsTheSavedSelectionAndPermitsImmediateRefresh() async throws {
        let synced = Synced()
        synced.items = [current, next]
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.chooseCalendar("work")
        model.useCalendarEvent(next)
        for failure in [CancellationError() as Error, URLError(.cancelled)] {
            let before = model.calendar.updated
            synced.failure = failure
            await model.refreshIfNeeded(force: true)
            XCTAssertEqual(model.calendar.events, [current, next])
            XCTAssertEqual(model.invite, next)
            XCTAssertEqual(model.calendar.updated, before)
            XCTAssertNil(model.calendar.error)
            synced.failure = nil
            let reads = synced.reads.count
            await model.refreshIfNeeded()
            XCTAssertEqual(synced.reads.count, reads + 1)
        }
        await model.library.flush()
    }

    func testTransientRefreshFailureKeepsManualChoiceWithoutSavingStaleDetails() async throws {
        let synced = Synced()
        var later = next
        later.start = Date().addingTimeInterval(1_200)
        synced.items = [current, later]
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.chooseCalendar("work")
        model.useCalendarEvent(later)
        let date = model.calendar.updated
        for failure in [URLError(.notConnectedToInternet) as Error, MeetingFailure("Temporarily unavailable.", httpStatus: 503)] {
            synced.failure = failure
            await model.refreshIfNeeded(force: true)
            XCTAssertNotNil(model.calendar.error)
            XCTAssertEqual(model.calendar.updated, date)
            XCTAssertFalse(model.invitationStillValid())
            XCTAssertFalse(model.canUseCalendarEvent)
            XCTAssertEqual(model.invite, later)
            XCTAssertEqual(model.library.draft.title, later.title)
        }
        synced.failure = nil
        await model.refreshIfNeeded(force: true)
        XCTAssertEqual(model.invite, later, "The other imminent meeting must not take over the draft")
        XCTAssertTrue(model.invitationStillValid())
        synced.failure = MeetingFailure("No longer allowed.", httpStatus: 403)
        await model.refreshIfNeeded(force: true)
        XCTAssertTrue(model.calendar.events.isEmpty)
        XCTAssertNil(model.invite)
        await model.library.flush()
    }

    func testACalendarWarningNamesTheReasonWithoutTheMessage() async throws {
        let sink = MemorySink(minimumLevel: .warning)
        Log.configure(sinks: [sink])
        defer { Log.configure(sinks: []) }
        let access = MeetingMacCalendars()
        let calendar = MeetingCalendar(performance: MeetingPerformance(), local: access)
        let refreshed = await calendar.refresh("no-such-calendar")
        XCTAssertFalse(refreshed)
        let message = try XCTUnwrap(calendar.error)
        let warning = try XCTUnwrap(sink.events.first { $0.message == "Calendar operation failed" })
        XCTAssertEqual(warning.metadata["calendar_issue"], access.authorization == .fullAccess ? "calendarMissing" : "accessOff")
        XCTAssertEqual(warning.signature, "meeting | Calendar operation failed | Meeting | 1")
        XCTAssertFalse(warning.metadata.values.contains { $0.contains(message) })
    }

    func testCalendarStoreErrorsKeepTheirDomainWithoutPrivateDetails() {
        let error = NSError(domain: EKErrorDomain, code: 29, userInfo: [NSLocalizedDescriptionKey: "private fixture"])
        let details = MeetingMetrics.safeDetails(error)
        XCTAssertEqual(details["error_domain"], EKErrorDomain)
        XCTAssertEqual(details["error_code"], "29")
        XCTAssertFalse(details.values.joined().contains("private fixture"))
    }

    func testLosingCalendarAccessClearsStaleInvitationsAndAccountNames() async throws {
        let synced = Synced()
        synced.items = [current]
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced)
        await model.open(registerQuit: false)
        await model.calendar.loadChoices()
        await model.chooseCalendar("work")
        model.useCalendarEvent(current)
        synced.authorization = .denied
        await model.refreshIfNeeded(force: true)
        XCTAssertNotNil(model.calendar.error)
        XCTAssertNil(model.calendar.updated)
        XCTAssertNil(model.invite)
        XCTAssertTrue(model.calendar.events.isEmpty)
        XCTAssertTrue(model.calendar.calendars.isEmpty)
        XCTAssertTrue(model.library.draft.title.isEmpty)
        XCTAssertTrue(model.ready)
        synced.authorization = .fullAccess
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
        synced.authorization = .denied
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
            synced.authorization = .denied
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

    private actor Unplugged: MeetingRunning {
        let gate: AsyncStream<Void>
        init(_ gate: AsyncStream<Void>) { self.gate = gate }
        func run(from frame: Int) async throws {
            for await _ in gate { break }
            throw MeetingFailure("Input disconnected.", capture: .micDisconnected)
        }
        func stop() async {}
    }

    func testTemporaryCalendarFailureDuringStartupPreservesTheAudioError() async throws {
        let synced = Synced()
        synced.items = [current]
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        let model = MeetingModel(files: try meetingFiles(), calendarAccess: synced) { _, _, _, _, _, _ in
            Unplugged(gate.stream)
        }
        await model.open(registerQuit: false)
        await model.chooseCalendar("work")
        model.start()
        XCTAssertEqual(model.phase, .starting)
        synced.failure = URLError(.timedOut)
        await model.refreshIfNeeded(force: true)
        gate.continuation.finish()
        try await waitUntil("audio failure resolved") { !model.running }
        XCTAssertTrue(try XCTUnwrap(model.notice).isError)
        XCTAssertEqual(model.notice?.reason, MeetingFailure.Capture.micDisconnected.rawValue)
        XCTAssertEqual(model.notice?.message, "Input disconnected.")
        XCTAssertEqual(model.notice?.recovery, .inputs)
        XCTAssertNotNil(model.calendar.error)
        XCTAssertEqual(model.invite, current)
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
        synced.authorization = .denied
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
