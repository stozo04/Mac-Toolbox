import Foundation
import XCTest
@testable import Toolbox

/// A private, in-memory Keychain and model catalog. Every test uses fictional accounts.
@MainActor
final class MeetingPlanFixture {
    let first = MeetingAccount(id: "alpha", client: "one", label: "Demo account")
    let second = MeetingAccount(id: "bravo", client: "two", label: "Demo account")
    var sessions = [String: MeetingOpenAI.Session]()
    var reads = [String]()
    var keychainInteraction = [Bool]()
    var removed = [String]()
    var requests = [URLRequest]()
    var operations = [String]()
    var status: Int?
    var holdCatalog = false
    var testModels: Data?
    var holdRefresh = false
    var shortRefresh = false
    var rejectRefresh = false
    var rejectRemoval = false
    var rejectRevocation = false

    func save(_ account: MeetingAccount, expiresIn: Int = 3_600) throws {
        let token = MeetingOpenAI.Token(access_token: "sample", refresh_token: "sample", token_type: "bearer", id_token: "sample",
                                        expires_in: expiresIn, scope: "chatgpt.tokens.use.direct")
        sessions["plan-" + account.id] = try MeetingOpenAI.Session(account: account, token: token)
    }

    var services: MeetingOpenAI.Services {
        .init(read: { key, interactive in
            self.keychainInteraction.append(interactive)
            self.reads.append(key)
            return self.sessions[key]
        }, write: { session, key, interactive in
            self.keychainInteraction.append(interactive)
            self.sessions[key] = session
        }, delete: { key in
            if self.rejectRemoval { throw MeetingFailure("Simulated Keychain failure") }
            self.removed.append(key)
            self.sessions[key] = nil
        }, data: { request in
            self.requests.append(request)
            guard request.url?.absoluteString == "https://api.openai.com/v1/models" else {
                XCTFail("Unexpected interactive sign-in or data request")
                throw MeetingIdentity.invalid
            }
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            if self.holdCatalog { try await waitUntil("the catalog is released") { !self.holdCatalog } }
            if let status = self.status { throw MeetingFailure("Simulated catalog error", httpStatus: status) }
            if let data = self.testModels { return data }
            return Data(#"{"models":[{"slug":"demo","visibility":"list"},{"slug":"hidden","visibility":"hidden"}]}"#.utf8)
        }, post: { url, form in
            if url.hasSuffix("/oauth/revoke") {
                self.operations.append("revoke")
                if self.rejectRevocation { throw URLError(.notConnectedToInternet) }
                return Data()
            }
            XCTAssertTrue(url.hasSuffix("/oauth/token"))
            XCTAssertEqual(form["grant_type"], "refresh_token")
            self.operations.append("refresh")
            if self.holdRefresh { try await waitUntil("the refresh finishes") { !self.holdRefresh } }
            if self.rejectRefresh { throw MeetingFailure("Simulated expired grant", httpStatus: 400) }
            if self.shortRefresh { return Data(#"{"access_token":"short","token_type":"bearer","refresh_token":"short","expires_in":30}"#.utf8) }
            return Data(#"{"access_token":"rotated","token_type":"bearer","refresh_token":"rotated","expires_in":3600}"#.utf8)
        })
    }
}

final class MeetingAccountTests: XCTestCase {
    @MainActor func testNoSavedAccountStaysSignedOutUntilExplicitSignIn() async throws {
        let fixture = MeetingPlanFixture()
        let model = MeetingModel(files: try meetingFiles(), planServices: fixture.services)
        await model.open(registerQuit: false)
        XCTAssertEqual(model.plan.registrations, .signedOut)
        XCTAssertTrue(model.plan.registrations.permits(nil))
        XCTAssertFalse(model.plan.registrations.permits(fixture.first))
        XCTAssertNil(model.login)
        XCTAssertTrue(fixture.reads.isEmpty && fixture.requests.isEmpty && fixture.operations.isEmpty)
    }

    @MainActor func testOpeningMeetingRestoresOneAccountWithoutSharingOrASecondConnection() async throws {
        let fixture = MeetingPlanFixture()
        let files = try meetingFiles()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        try await waitUntil("the plan reconnects") { model.login == nil }
        XCTAssertTrue(model.canUsePlan)
        XCTAssertEqual(model.plan.account, fixture.first)
        XCTAssertEqual(model.plan.selected, "demo")
        XCTAssertEqual(model.plan.models.count, 1)
        XCTAssertFalse(model.plan.welcome || model.coach.automatic)
        XCTAssertTrue(model.coach.shared.isEmpty)
        XCTAssertEqual(model.coach.mode, .local)
        XCTAssertNil(model.sheet)
        XCTAssertNil(model.connectionIssue)
        await model.open(registerQuit: false)
        model.connect(nil)
        model.connect(fixture.second)
        XCTAssertNil(model.login)
        try await assertBlocked(model.plan, nil)
        try await assertBlocked(model.plan, fixture.first)
        XCTAssertEqual(fixture.reads.count, 1)
        XCTAssertEqual(fixture.keychainInteraction, [false])
        XCTAssertEqual(fixture.requests.count, 1)
        XCTAssertTrue(fixture.operations.isEmpty)
        XCTAssertEqual(try MeetingAccounts.read(files), .saved(fixture.first))
    }

    @MainActor func testChosenChatModelPersistsOnlyWhenStillAvailableAndDoesNotEnableSharing() async throws {
        let fixture = MeetingPlanFixture()
        let files = try meetingFiles()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        let services = fixture.services
        fixture.testModels = Data(#"{"models":[{"slug":"gpt-6-luna","visibility":"list"},{"slug":"gpt-6.3-astra","visibility":"list"}]}"#.utf8)
        let model = MeetingModel(files: files, planServices: services)
        await model.open(registerQuit: false)
        try await waitUntil("test account") { model.login == nil }
        XCTAssertEqual(model.plan.selected, "gpt-6.3-astra")
        model.selectChatModel("not-listed")
        XCTAssertNil(model.library.settings.preferredChatModel)
        model.selectChatModel("gpt-6-luna")
        XCTAssertEqual(model.plan.selected, "gpt-6-luna")
        XCTAssertEqual(model.library.settings.preferredChatModel, "gpt-6-luna")
        await model.library.flush()
        let reopened = MeetingModel(files: files, planServices: services)
        await reopened.open(registerQuit: false)
        try await waitUntil("restore chosen model") { reopened.login == nil }
        XCTAssertEqual(reopened.plan.selected, "gpt-6-luna")
        XCTAssertFalse(reopened.coach.automatic)
        XCTAssertNil(reopened.coach.live)
        fixture.testModels = nil
        let changed = MeetingModel(files: files, planServices: fixture.services)
        await changed.open(registerQuit: false)
        try await waitUntil("new catalog") { changed.login == nil }
        XCTAssertEqual(changed.plan.selected, "demo")
        XCTAssertTrue(changed.serviceAvailable)
    }

    @MainActor func testNewOrDifferentRegistrationBlockedBySavedAccountBeforeAnyIO() async throws {
        let fixture = MeetingPlanFixture()
        let files = try meetingFiles()
        try files.store([fixture.first], in: "accounts.json")
        let plan = MeetingOpenAI(files: files, services: fixture.services)
        try plan.loadAccounts()
        XCTAssertFalse(plan.registrations.permits(nil))
        try await assertBlocked(plan, nil)
        try await assertBlocked(plan, fixture.second)
        do {
            try await plan.disconnect(fixture.second)
            XCTFail("Removing an unrelated account must fail")
        } catch is MeetingFailure {}
        XCTAssertTrue(fixture.reads.isEmpty && fixture.requests.isEmpty && fixture.removed.isEmpty && fixture.operations.isEmpty)
        XCTAssertEqual(try MeetingAccounts.read(files), .saved(fixture.first))
    }

    @MainActor func testTwoLegacySignInsWithSameLabelRequireExplicitResolution() async throws {
        let fixture = MeetingPlanFixture()
        let files = try meetingFiles()
        try files.store([fixture.first, fixture.second], in: "accounts.json")
        try fixture.save(fixture.first)
        try fixture.save(fixture.second)
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        XCTAssertNil(model.login)
        XCTAssertEqual(model.plan.registrations, .multiple([fixture.first, fixture.second]))
        try await assertBlocked(model.plan, nil)
        try await assertBlocked(model.plan, fixture.first)
        XCTAssertTrue(fixture.reads.isEmpty && fixture.requests.isEmpty)
        try await model.plan.disconnect(fixture.second)
        XCTAssertEqual(try MeetingAccounts.read(files), .saved(fixture.first))
        XCTAssertEqual(fixture.removed, ["plan-bravo"])
        XCTAssertEqual(fixture.operations, ["revoke"])
        try await assertBlocked(model.plan, nil)
        await model.open(registerQuit: false)
        try await waitUntil("only the remaining account reconnects") { model.login == nil }
        XCTAssertEqual(model.plan.account, fixture.first)
        model.connect(fixture.first, disconnect: true)
        try await waitUntil("the last account disconnects") { model.login == nil }
        XCTAssertTrue(model.plan.registrations.permits(nil))
        XCTAssertNil(model.plan.account)
        XCTAssertFalse(model.plan.ready)
        XCTAssertTrue(model.plan.models.isEmpty)
        XCTAssertEqual(try MeetingAccounts.read(files), .signedOut)
        XCTAssertEqual(fixture.operations, ["revoke", "revoke"])
        XCTAssertTrue(fixture.sessions.isEmpty)
    }

    @MainActor func testTransientCatalogFailurePreservesRotatedCredentialsAndRetries() async throws {
        let fixture = MeetingPlanFixture()
        let files = try meetingFiles()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first, expiresIn: 60)
        fixture.status = 503
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        try await waitUntil("offline attempt finishes") { model.login == nil }
        XCTAssertNotNil(model.connectionIssue)
        XCTAssertNil(model.plan.account)
        XCTAssertFalse(model.plan.registrations.permits(nil))
        XCTAssertEqual(fixture.operations, ["refresh"])
        XCTAssertEqual(fixture.sessions["plan-alpha"]?.refresh, "rotated")
        XCTAssertEqual(fixture.keychainInteraction, [false, false])
        XCTAssertTrue(fixture.removed.isEmpty)
        fixture.status = nil
        model.connect(fixture.first)
        try await waitUntil("retry connects") { model.login == nil }
        XCTAssertTrue(model.plan.ready)
        XCTAssertNil(model.connectionIssue)
        XCTAssertEqual(fixture.requests.count, 2)
        XCTAssertEqual(fixture.operations, ["refresh"])
    }

    @MainActor func testMissingOrExpiredGrantNeverOpensBrowserOnItsOwn() async throws {
        for expired in [false, true] {
            let fixture = MeetingPlanFixture()
            let files = try meetingFiles()
            try files.store([fixture.first], in: "accounts.json")
            if expired { try fixture.save(fixture.first, expiresIn: 20) }
            fixture.rejectRefresh = true
            let model = MeetingModel(files: files, planServices: fixture.services)
            await model.open(registerQuit: false)
            try await waitUntil("the saved account needs an explicit reconnect") { model.login == nil }
            XCTAssertEqual(model.plan.registrations, .saved(fixture.first))
            XCTAssertNotNil(model.connectionIssue)
            XCTAssertNil(model.plan.account)
            XCTAssertTrue(fixture.requests.isEmpty && fixture.removed.isEmpty)
            XCTAssertEqual(fixture.operations, expired ? ["refresh"] : [])
        }
    }

    @MainActor func testConcurrentClicksAndStaleModelListCannotReplaceASavedAccount() async throws {
        let fixture = MeetingPlanFixture()
        let files = try meetingFiles()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        fixture.holdCatalog = true
        defer { fixture.holdCatalog = false }
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        try await waitUntil("model lookup starts") { !fixture.requests.isEmpty }
        try await assertBlocked(model.plan, fixture.first)
        try await assertBlocked(model.plan, nil)
        model.connect(fixture.first, disconnect: true)
        try files.store([fixture.second], in: "accounts.json")
        fixture.holdCatalog = false
        try await waitUntil("stale model lookup is discarded") { model.login == nil }
        XCTAssertNil(model.plan.account)
        XCTAssertEqual(model.plan.registrations, .saved(fixture.second))
        XCTAssertEqual(fixture.requests.count, 1)
        XCTAssertTrue(fixture.operations.isEmpty && fixture.removed.isEmpty)
    }

    @MainActor func testUnreadableListAndConflictingIdentifiersBlockNewRegistration() async throws {
        let fixture = MeetingPlanFixture()
        let files = try meetingFiles()
        let conflict = MeetingAccount(id: fixture.first.id, client: "other", label: "Demo")
        let model = MeetingModel(files: files, planServices: fixture.services)
        try files.store("not an account list", in: "accounts.json")
        await model.open(registerQuit: false)
        XCTAssertEqual(model.plan.registrations, .unavailable)
        XCTAssertFalse(model.plan.registrations.permits(nil))
        try files.store([fixture.first, conflict], in: "accounts.json")
        model.loadAccounts()
        XCTAssertEqual(model.plan.registrations, .unavailable)
        try files.store([fixture.first, fixture.first], in: "accounts.json")
        model.loadAccounts()
        XCTAssertEqual(model.plan.registrations, .saved(fixture.first))
        XCTAssertTrue(fixture.reads.isEmpty && fixture.requests.isEmpty)
    }

    @MainActor func testCancellingDuringRefreshPreservesReplacementWithoutActivating() async throws {
        let files = try meetingFiles()
        let fixture = MeetingPlanFixture()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first, expiresIn: 30)
        fixture.holdRefresh = true
        defer { fixture.holdRefresh = false }
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        try await waitUntil("refresh in progress") { !fixture.operations.isEmpty }
        model.login?.cancel()
        fixture.holdRefresh = false
        try await waitUntil("rotated token stored after cancellation") { model.login == nil }
        XCTAssertNil(model.plan.account)
        XCTAssertTrue(fixture.requests.isEmpty)
        XCTAssertEqual(fixture.operations, ["refresh"])
        XCTAssertEqual(fixture.sessions["plan-alpha"]?.refresh, "rotated")
        await model.open(registerQuit: false)
        try await waitUntil("reopening uses the rotated token") { model.login == nil }
        XCTAssertTrue(model.canUsePlan)
        XCTAssertEqual(fixture.operations, ["refresh"])
    }

    @MainActor func testReconnectingNeverChangesTranscriptOnlyChoiceOrSilentlyEnablesAssistant() async throws {
        for pendingOnlineChoice in [false, true] {
            let fixture = MeetingPlanFixture()
            let files = try meetingFiles()
            try files.store([fixture.first], in: "accounts.json")
            try fixture.save(fixture.first)
            fixture.holdCatalog = true
            let feed = MeetingFixture.Feed.makeStream()
            defer { fixture.holdCatalog = false; feed.continuation.finish() }
            let model = MeetingModel(files: files, planServices: fixture.services) { _, _, _, _, _, output in MeetingFixture(feed, output: output) }
            await model.open(registerQuit: false)
            try await waitUntil("automatic reconnect in progress") { !fixture.requests.isEmpty }
            model.library.settings.system = true
            model.beginSetup()
            XCTAssertFalse(model.serviceAvailable)
            model.chooseAssistant(true)
            XCTAssertEqual(model.sheet, .setup)
            XCTAssertFalse(model.canConfirmAssistant)
            model.chooseAssistant(false)
            XCTAssertEqual(model.sheet, .transcriptOnly)
            if !pendingOnlineChoice { model.startTranscript() }
            fixture.holdCatalog = false
            try await waitUntil("models become available during setup") { model.serviceAvailable }
            if pendingOnlineChoice {
                XCTAssertEqual(model.sheet, .transcriptOnly)
                model.startTranscript()
            }
            feed.continuation.yield(.ready(MeetingMetrics.now))
            try await waitUntil("the meeting starts") { model.phase == .live }
            XCTAssertFalse(model.assistantOn)
            XCTAssertNil(model.coach.live)
            XCTAssertNil(model.notice)
            model.stop()
            try await waitUntil("the meeting ends") { model.finished }
            await model.library.flush()
        }
    }

    @MainActor func testUnansweredUsageReviewSurvivesReopeningAndTokenRotation() async throws {
        let fixture = MeetingPlanFixture()
        let files = try meetingFiles()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first, expiresIn: 25)
        fixture.sessions["plan-alpha"]?.pendingReview = true
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        try await waitUntil("reconnected with pending usage review") { model.login == nil }
        XCTAssertTrue(model.plan.welcome)
        XCTAssertFalse(model.canUsePlan)
        XCTAssertNil(model.plan.notesDestination)
        XCTAssertNil(model.sheet)
        model.reviewUsage()
        XCTAssertTrue(model.canUsePlan)
        let reopened = MeetingModel(files: files, planServices: fixture.services)
        await reopened.open(registerQuit: false)
        try await waitUntil("usage review remembered") { reopened.login == nil }
        XCTAssertTrue(reopened.canUsePlan)
        XCTAssertFalse(reopened.plan.welcome)
    }

    @MainActor func testQuitFinishesActiveTokenRenewalBeforeReturning() async throws {
        let fixture = MeetingPlanFixture()
        let files = try meetingFiles()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first, expiresIn: 30)
        fixture.shortRefresh = true
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        try await waitUntil("connected with short-lived grant") { model.canUsePlan }
        fixture.shortRefresh = false
        fixture.holdRefresh = true
        defer { fixture.holdRefresh = false }
        let request = Task { try await model.plan.token() }
        try await waitUntil("renewal started") { fixture.operations.count == 2 }
        let quitting = Task {
            let closed = await model.shutdown()
            XCTAssertTrue(closed)
            XCTAssertEqual(fixture.sessions["plan-alpha"]?.refresh, "rotated")
        }
        try await pause(for: .milliseconds(20), because: "quit must not finish before a delayed token rotation")
        fixture.holdRefresh = false
        _ = try await request.value
        await quitting.value
        XCTAssertEqual(fixture.operations, ["refresh", "refresh"])
    }

    @MainActor func testOfflineRevocationClearsChoicesAsSoonAsLocalSignInIsRemoved() async throws {
        let files = try meetingFiles()
        let fixture = MeetingPlanFixture()
        fixture.testModels = MeetingPlanFixture.effortCatalog
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        try await waitUntil("connected") { model.login == nil }
        model.selectChatModel("gpt-6-luna")
        model.selectLiveEffort(.max)
        model.selectFastMode(true)
        model.performance.recordProcessing(.standard, fastRequested: true, request: 1)
        fixture.rejectRevocation = true
        model.connect(fixture.first, disconnect: true)
        try await waitUntil("local removal") { model.login == nil }
        XCTAssertEqual(model.plan.registrations, .signedOut)
        XCTAssertTrue(model.connectionIssue?.contains("Local connection removed") == true)
        XCTAssertEqual(fixture.operations, ["revoke", "revoke"])
        XCTAssertEqual(model.performance.processing, MeetingProcessingCounts())
        XCTAssertNil(model.library.settings.fastOptIn)
        XCTAssertNil(model.library.settings.preferredChatModel)
        XCTAssertNil(model.library.settings.preferredLiveEfforts)
        try files.store([fixture.second], in: "accounts.json")
        try fixture.save(fixture.second)
        let next = MeetingModel(files: files, planServices: fixture.services)
        await next.open(registerQuit: false)
        try await waitUntil("another account") { next.login == nil }
        XCTAssertEqual(next.plan.account, fixture.second)
        XCTAssertEqual(next.plan.selected, "gpt-6.3-astra")
        next.selectChatModel("gpt-6-luna")
        XCTAssertEqual(next.plan.liveEffort, .off)
    }

    @MainActor func testFailedDisconnectCannotUnlockAnotherSignIn() async throws {
        let fixture = MeetingPlanFixture()
        let files = try meetingFiles()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        try await waitUntil("connected") { model.login == nil }
        model.library.settings.preferredChatModel = "demo"
        model.library.settings.preferredLiveEfforts = ["gpt-6-luna": "high"]
        model.performance.recordProcessing(.fast, fastRequested: true, request: 1)
        fixture.rejectRemoval = true
        model.connect(fixture.first, disconnect: true)
        try await waitUntil("disconnect failed") { model.login == nil }
        XCTAssertNotNil(model.connectionIssue)
        XCTAssertEqual(model.plan.account, fixture.first)
        XCTAssertFalse(model.plan.registrations.permits(nil))
        XCTAssertEqual(try MeetingAccounts.read(files), .saved(fixture.first))
        XCTAssertTrue(fixture.operations.isEmpty && fixture.removed.isEmpty)
        XCTAssertEqual(model.performance.processing.fast, 1)
        XCTAssertEqual(model.library.settings.preferredChatModel, "demo")
        XCTAssertEqual(model.library.settings.preferredLiveEfforts, ["gpt-6-luna": "high"])
    }

    @MainActor private func assertBlocked(_ plan: MeetingOpenAI, _ account: MeetingAccount?) async throws {
        do {
            try await plan.connect(account)
            XCTFail("An unapproved account reached sign-in")
        } catch is MeetingFailure {}
    }
}
