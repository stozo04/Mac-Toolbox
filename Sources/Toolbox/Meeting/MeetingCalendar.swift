import AppKit
import EventKit
import Foundation

/// Read only. Guests are hints for addressing a question, never voice identities.
@MainActor @Observable
final class MeetingCalendar {
    struct Choice: Identifiable {
        let id: String
        let title: String
    }

    enum Recovery {
        case request, settings, restricted, choose

        init?(_ status: EKAuthorizationStatus) {
            switch status {
            case .fullAccess: return nil
            case .notDetermined: self = .request
            case .denied, .writeOnly: self = .settings
            case .restricted: self = .restricted
            @unknown default: self = .restricted
            }
        }

        var message: String {
            switch self {
            case .request: return "Allow full Calendar access to see events from your saved calendar."
            case .settings: return "Give Toolbox full access in System Settings → Privacy & Security → Calendars, then return here."
            case .restricted: return "Calendar access is restricted on this Mac. Contact your administrator or check Screen Time restrictions."
            case .choose: return "Your saved calendar is unavailable. Choose another synced calendar."
            }
        }
    }

    fileprivate var manualInvite = false
    fileprivate var completedInvites = Set<String>()
    fileprivate var lastRefresh = 0.0

    func resetSelection(after invite: MeetingInvite?) {
        if let invite { completedInvites.insert(invite.id) }
        manualInvite = false
    }

    private let local: any MeetingCalendarAccess
    private let performance: MeetingPerformance
    private(set) var calendars: [Choice] = []
    private(set) var events: [MeetingInvite] = []
    private(set) var updated: Date?
    private(set) var busy = false
    private var failure: String?
    private(set) var recovery: Recovery?
    var error: String? { failure ?? recovery?.message }
    private(set) var checkedCalendars = false
    static let direct = "google-primary"

    init(performance: MeetingPerformance, local: (any MeetingCalendarAccess)? = nil) {
        self.performance = performance
        self.local = local ?? MeetingMacCalendars()
    }

    static func imminent(_ list: [MeetingInvite], at now: Date) -> MeetingInvite? {
        let matches = list.filter { $0.start.timeIntervalSince(now) <= 600 && now < $0.end }
        return matches.count == 1 ? matches.first : nil
    }

    func loadChoices() async {
        guard !busy else { return }
        if let issue = Recovery(local.authorization), issue != .request {
            accessLost(issue)
            return
        }
        let loaded = await operation {
            calendars = []
            checkedCalendars = false
            calendars = try await local.choices()
            checkedCalendars = true
        }
        if !loaded, let issue = Recovery(local.authorization) {
            if issue == .request { recovery = issue }
            else { accessLost(issue) }
        }
    }

    /// Permission can change while System Settings is in front, even before
    /// the user picks a calendar. Checking the status never asks for access.
    func discardRevokedAccess(for id: String?) -> Bool {
        guard id != Self.direct else { return false }
        if id == nil && !checkedCalendars {
            guard failure == nil || recovery != nil else { return false }
            let issue = Recovery(local.authorization)
            if issue == .request && recovery == nil { return false }
            if recovery != issue { failure = nil }
            recovery = issue == .request ? nil : issue
            return false
        }
        guard let issue = Recovery(local.authorization) else {
            if recovery != nil && recovery != .choose {
                recovery = nil
                failure = nil
            }
            return false
        }
        accessLost(issue)
        return true
    }

    private func accessLost(_ issue: Recovery) {
        if recovery != issue {
            performance.metrics.event("Calendar access is off", stage: .calendar)
            failure = nil
        }
        clearCache()
        recovery = issue
    }

    func openAccounts() {
        guard !busy else { return }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension"),
              NSWorkspace.shared.open(url) else {
            let failure = MeetingFailure("Open System Settings → Internet Accounts to add Google, then enable Calendars.")
            self.failure = failure.message
            performance.metrics.event("Couldn’t open Internet Accounts", stage: .calendar, level: .warning, error: failure)
            return
        }
        failure = nil
    }

    func connect(_ url: URL) async -> Bool {
        var success = false
        await operation {
            try await MeetingGoogle.authorize(url)
            success = true
        }
        return success
    }

    private func clearCache() {
        events = []
        updated = nil
        calendars = []
        checkedCalendars = false
    }

    func disconnect(_ id: String?) async {
        guard !busy else { return }
        clearCache()
        failure = nil
        recovery = nil
        if id == Self.direct {
            await operation { try await MeetingGoogle.disconnect() }
        }
    }

    func refresh(_ id: String) async -> Bool {
        await operation {
            let start = Date()
            let end = start.addingTimeInterval(48 * 3_600)
            let list: [MeetingInvite]
            do {
                if id == Self.direct { list = try await MeetingGoogle.events(start: start, end: end) }
                else { list = try local.events(id, start: start, end: end) }
            } catch {
                // Leaving the page or a temporary network failure says
                // nothing about whether a manually selected event exists.
                // Access failures, including an expired grant, clear it.
                if !Self.isCancellation(error) && !Self.isTemporary(error) { clearCache() }
                throw error
            }
            try Task.checkCancellation()
            var ids = Set<String>()
            events = list.sorted { $0.start < $1.start }.filter { $0.end > start && ids.insert($0.id).inserted }
            updated = Date()
            performance.metrics.event("Refreshed upcoming meetings", ["events": events.count, "direct": id == Self.direct ? 1 : 0], stage: .calendar)
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    private static func isTemporary(_ error: Error) -> Bool {
        if error is URLError { return true }
        guard let status = (error as? MeetingFailure)?.httpStatus else { return false }
        return status == 408 || status == 429 || (500...599).contains(status)
    }

    @discardableResult
    private func operation(_ work: () async throws -> Void) async -> Bool {
        guard !busy else { return false }
        busy = true
        let start = MeetingMetrics.now
        defer {
            busy = false
            performance.record(.calendar, MeetingMetrics.elapsed(start), warnAbove: 12_000)
        }
        do {
            try await work()
            recovery = nil
            failure = nil
            return true
        } catch {
            if Self.isCancellation(error) { return false }
            recovery = nil
            let issue = error as? MeetingFailure
            failure = issue?.message ?? "Calendar is unavailable. Retry or reconnect your account."
            if issue?.calendar == .calendarMissing { recovery = .choose }
            if issue?.calendar == .accessOff, let reason = Recovery(local.authorization) { accessLost(reason) }
            performance.metrics.event("Calendar operation failed", stage: .calendar, level: .warning, error: error)
            return false
        }
    }
}

extension MeetingModel {
    func select(_ item: MeetingInvite?, manually: Bool = true) {
        guard !running, !finished else { return }
        if manually { calendar.manualInvite = true }
        let old = invite
        invite = item
        if !library.draft.edited && (item != nil || old != nil) {
            library.draft.title = item?.title ?? ""
        }
        if old?.id != item?.id || old?.title != item?.title {
            let title = item?.title ?? ""
            let proposed = MeetingContext.suggestion(title, groups: groups)
            selectContext(proposed)
            let pack = MeetingPrep.suggestion(title)
            coach.prep = proposed.kind == .interview && pack == .none ? .both : pack
        }
    }

    func checkCalendarAccess() -> Bool {
        guard calendar.discardRevokedAccess(for: library.settings.calendarID) else { return true }
        calendar.lastRefresh = 0
        discardInvalidInvite()
        return false
    }

    /// Recheck the reviewed invitation at the transition to live capture.
    /// A refresh or permission change can occur while audio starts.
    func invitationStillValid() -> Bool {
        guard let invite, library.settings.calendarID != nil else { return true }
        guard checkCalendarAccess(), calendar.events.contains(invite) else {
            discardInvalidInvite()
            return false
        }
        // Cleanup also revalidates access. Only the caller attempting
        // to start a meeting should replace the current status message.
        return calendar.error == nil
    }

    private func discardInvalidInvite() {
        guard !running, !finished, invite != nil else { return }
        if sheet == .setup || sheet == .transcriptOnly || sheet == .startAssistant || sheet == .invite {
            sheet = nil
            notice = MeetingIssue("The calendar event changed or became unavailable. Review the meeting again.", isError: false)
        }
        calendar.manualInvite = false
        select(nil, manually: false)
    }

    func refreshIfNeeded(force: Bool = false) async {
        guard library.prepared, !calendar.busy, checkCalendarAccess(), let id = library.settings.calendarID else { return }
        if force || calendar.lastRefresh == 0 || MeetingMetrics.now - calendar.lastRefresh > 60_000 {
            guard await calendar.refresh(id) else {
                calendar.lastRefresh = 0
                if calendar.error != nil && calendar.events.isEmpty { discardInvalidInvite() }
                return
            }
            calendar.lastRefresh = MeetingMetrics.now
        }
        guard !running, !finished, library.settings.calendarID == id else { return }
        if calendar.error != nil || invite.map({ item in !calendar.events.contains { $0.id == item.id } }) == true {
            discardInvalidInvite()
            return
        }
        if sheet != nil {
            if let invite, !calendar.events.contains(invite) { discardInvalidInvite() }
            return
        }
        if calendar.manualInvite {
            if let invite { select(calendar.events.first { $0.id == invite.id }, manually: false) }
        } else if library.settings.autofill {
            select(MeetingCalendar.imminent(calendar.events.filter { !calendar.completedInvites.contains($0.id) }, at: Date()), manually: false)
        } else {
            select(nil, manually: false)
        }
    }

    func chooseCalendar(_ id: String?) async {
        guard !calendar.busy, !running else { return }
        let old = library.settings.calendarID
        if let old, old != id { await calendar.disconnect(old) }
        library.settings.calendarID = id
        calendar.manualInvite = false
        select(nil, manually: false)
        await refreshIfNeeded(force: true)
    }

    func recoverCalendar() async {
        guard !calendar.busy, !running, let id = library.settings.calendarID, id != MeetingCalendar.direct else { return }
        let replacing = calendar.recovery == .choose
        await calendar.loadChoices()
        guard calendar.checkedCalendars, library.settings.calendarID == id, checkCalendarAccess() else { return }
        if replacing || !calendar.calendars.contains(where: { $0.id == id }) {
            library.settings.calendarID = nil
            calendar.lastRefresh = 0
            discardInvalidInvite()
            return
        }
        await refreshIfNeeded(force: true)
    }

    var canUseCalendarEvent: Bool {
        !running && !calendar.busy && calendar.error == nil && (!finished || canStartDraft)
    }

    func useCalendarEvent(_ event: MeetingInvite) {
        guard canUseCalendarEvent, checkCalendarAccess(), library.settings.calendarID == nil || calendar.events.contains(event) else { return }
        selectTab(.current)
        select(event)
    }
}

/// Only an explicit calendar choice allows the app to look up event details.
@MainActor protocol MeetingCalendarAccess {
    var authorization: EKAuthorizationStatus { get }
    func choices() async throws -> [MeetingCalendar.Choice]
    func events(_ id: String, start: Date, end: Date) throws -> [MeetingInvite]
}

@MainActor final class MeetingMacCalendars: MeetingCalendarAccess {
    private let store = EKEventStore()
    var authorization: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }

    func choices() async throws -> [MeetingCalendar.Choice] {
        guard Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else {
            throw MeetingFailure("Open the signed Toolbox app to allow calendar access.", calendar: .unsignedApp)
        }
        if authorization == .notDetermined {
            _ = try await store.requestFullAccessToEvents()
        }
        if let issue = MeetingCalendar.Recovery(authorization) {
            throw MeetingFailure(issue.message, calendar: .accessOff)
        }
        return store.calendars(for: .event).map {
            MeetingCalendar.Choice(id: $0.calendarIdentifier, title: $0.source.title + " · " + $0.title)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func events(_ id: String, start: Date, end: Date) throws -> [MeetingInvite] {
        if let issue = MeetingCalendar.Recovery(authorization) {
            throw MeetingFailure(issue.message, calendar: .accessOff)
        }
        guard let selected = store.calendar(withIdentifier: id) else {
            throw MeetingFailure(MeetingCalendar.Recovery.choose.message, calendar: .calendarMissing)
        }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: [selected])
        return store.events(matching: predicate).compactMap { event in
            let attendees = event.attendees ?? []
            guard !event.isAllDay, event.status != .canceled, let title = event.title,
                  !attendees.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) else { return nil }
            let people = attendees.filter { !$0.isCurrentUser && $0.participantStatus != .declined && $0.participantType != .room }
            let guests = people.compactMap { $0.name ?? $0.url.absoluteString.replacingOccurrences(of: "mailto:", with: "") }
            return .init(id: event.calendarItemIdentifier + "/" + String(event.startDate.timeIntervalSince1970),
                         title: title, start: event.startDate, end: event.endDate, guests: guests,
                         organizer: event.organizer?.name, place: event.location, agenda: event.notes.map { String($0.prefix(4_096)) })
        }
    }
}

enum MeetingGoogle {
    private struct Client: Codable { let client_id: String; let client_secret: String }
    private struct Desktop: Decodable { let installed: Client }
    private struct Grant: Codable {
        let access_token: String
        let expires_in: Int
        var refresh_token: String?
        let scope: String?
    }
    private struct Login: Codable {
        var client: Client
        var grant: Grant
        var expires: Date
    }
    private struct Page: Decodable { let items: [Event]; let nextPageToken: String? }
    struct Event: Decodable {
        struct Boundary: Decodable { let dateTime: String? }
        struct Person: Decodable {
            let displayName: String?
            let email: String?
            let responseStatus: String?
            let isMe: Bool?
            let resource: Bool?
            enum CodingKeys: String, CodingKey {
                case displayName, email, responseStatus, resource
                case isMe = "self"
            }
            var name: String? { displayName ?? email }
        }
        let id: String
        let status: String?
        let summary: String?
        let start: Boundary?
        let end: Boundary?
        let attendees: [Person]?
        let organizer: Person?
        let description: String?
        let location: String?

        var invite: MeetingInvite? {
            guard status != "cancelled", let title = summary, !title.isEmpty,
                  let start = start?.dateTime.flatMap(MeetingRecord.date), let end = end?.dateTime.flatMap(MeetingRecord.date),
                  start < end else { return nil }
            let participants = attendees ?? []
            guard !participants.contains(where: { $0.isMe == true && $0.responseStatus == "declined" }) else { return nil }
            let guests = participants.filter { $0.isMe != true && $0.resource != true && $0.responseStatus != "declined" }.compactMap(\.name)
            return .init(id: id, title: title, start: start, end: end, guests: guests, organizer: organizer?.name, place: location,
                         agenda: description.map { String($0.prefix(4_096)) })
        }
    }

    private static let scope = "https://www.googleapis.com/auth/calendar.events.readonly"
    private static let key = "calendar-google"
    private static let endpoint = "https://oauth2.googleapis.com/token"

    @MainActor static func authorize(_ url: URL) async throws {
        let data = try MeetingFiles.data(at: url, limit: 65_536)
        guard let client = try? JSONDecoder().decode(Desktop.self, from: data).installed,
              client.client_id.hasSuffix(".apps.googleusercontent.com") else {
            throw MeetingFailure("Choose a Google desktop OAuth client JSON file.", calendar: .clientFile)
        }
        let callback: MeetingAuthorization.Callback
        do {
            callback = try await MeetingAuthorization().start("https://accounts.google.com/o/oauth2/v2/auth", parameters: [
                "client_id": client.client_id, "scope": scope, "access_type": "offline", "prompt": "consent select_account"
            ])
        } catch var failure as MeetingFailure {
            failure.calendar = .signInFailed
            throw failure
        }
        guard let code = callback.fields["code"], !code.isEmpty else { throw MeetingFailure("Calendar access was declined.", calendar: .signInFailed) }
        _ = try await exchange(client, form: ["code": code, "code_verifier": callback.attempt.verifier,
                                             "redirect_uri": callback.redirect, "grant_type": "authorization_code"])
    }

    private static func exchange(_ client: Client, form: [String: String]) async throws -> String {
        var params = form
        params["client_id"] = client.client_id
        params["client_secret"] = client.client_secret
        let bytes = try await MeetingHTTP.post(endpoint, params)
        var grant = try JSONDecoder().decode(Grant.self, from: bytes)
        if grant.refresh_token == nil { grant.refresh_token = form["refresh_token"] }
        guard grant.scope == scope || (grant.scope == nil && form["refresh_token"] != nil),
              grant.refresh_token?.isEmpty == false, !grant.access_token.isEmpty, grant.expires_in > 0 else {
            throw MeetingFailure("Check that only read access to Google Calendar events is granted.", calendar: .wrongScope)
        }
        let login = Login(client: client, grant: grant, expires: Date().addingTimeInterval(Double(grant.expires_in)))
        try Task.checkCancellation()
        try MeetingKeychain.write(login, name: key)
        return grant.access_token
    }

    static func disconnect() async throws {
        let saved = try MeetingKeychain.read(key, as: Login.self)
        try MeetingKeychain.delete(key)
        if let token = saved?.grant.refresh_token {
            do { _ = try await MeetingHTTP.post("https://oauth2.googleapis.com/revoke", ["token": token]) }
            catch { throw MeetingFailure("Disconnected locally. Remove access in your Google account to finish.", calendar: .revokeFailed) }
        }
    }

    static func events(start: Date, end: Date) async throws -> [MeetingInvite] {
        guard let login = try MeetingKeychain.read(key, as: Login.self), let refresh = login.grant.refresh_token else {
            throw MeetingFailure("Connect Google Calendar again.", calendar: .notConnected)
        }
        var token = login.grant.access_token
        if login.expires.timeIntervalSinceNow < 120 {
            token = try await exchange(login.client, form: ["grant_type": "refresh_token", "refresh_token": refresh])
        }
        let format = ISO8601DateFormatter()
        var query = ["timeMin": format.string(from: start), "timeMax": format.string(from: end),
                     "singleEvents": "true", "orderBy": "startTime", "maxResults": "250",
                     "fields": "nextPageToken,items(id,status,summary,start,end,attendees,organizer,location,description)"]
        var list = [MeetingInvite]()
        for _ in 0..<10 {
            try Task.checkCancellation()
            let url = try MeetingHTTP.url("https://www.googleapis.com/calendar/v3/calendars/primary/events", query: query)
            var request = URLRequest(url: url)
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let page = try JSONDecoder().decode(Page.self, from: await MeetingHTTP.data(request))
            list.append(contentsOf: page.items.compactMap(\.invite))
            guard let next = page.nextPageToken else { return list }
            query["pageToken"] = next
        }
        throw MeetingFailure("Too many events. Choose a smaller calendar synced to this Mac.", calendar: .tooManyEvents)
    }
}
