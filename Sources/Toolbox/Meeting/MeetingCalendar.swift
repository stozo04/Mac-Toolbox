import EventKit
import Foundation

/// Read only. Guests are hints for addressing a question, never voice identities.
@MainActor @Observable
final class MeetingCalendar {
    struct Choice: Identifiable {
        let id: String
        let title: String
    }

    private let store = EKEventStore()
    private let performance: MeetingPerformance
    private(set) var calendars: [Choice] = []
    private(set) var events: [MeetingInvite] = []
    private(set) var updated: Date?
    private(set) var busy = false
    private(set) var error: String?
    static let direct = "google-primary"

    init(performance: MeetingPerformance) { self.performance = performance }

    static func imminent(_ list: [MeetingInvite], at now: Date) -> MeetingInvite? {
        let matches = list.filter { $0.start.timeIntervalSince(now) <= 600 && now < $0.end }
        return matches.count == 1 ? matches.first : nil
    }

    func loadChoices() async {
        await operation {
            guard Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else {
                throw MeetingFailure("Open the signed Toolbox app to allow calendar access.")
            }
            guard try await store.requestFullAccessToEvents() else {
                throw MeetingFailure("Allow calendar access in System Settings or connect directly to Google.")
            }
            calendars = store.calendars(for: .event).map {
                Choice(id: $0.calendarIdentifier, title: $0.source.title + " · " + $0.title)
            }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    private func local(_ id: String, start: Date, end: Date) throws -> [MeetingInvite] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
              let selected = store.calendar(withIdentifier: id) else {
            throw MeetingFailure("Check Calendar permissions and select a calendar again.")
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

    func connect(_ url: URL) async -> Bool {
        var success = false
        await operation {
            try await MeetingGoogle.authorize(url)
            success = true
        }
        return success
    }

    func disconnect(_ id: String?) async {
        guard !busy else { return }
        events = []
        updated = nil
        calendars = []
        error = nil
        if id == Self.direct {
            await operation { try await MeetingGoogle.disconnect() }
        }
    }

    func refresh(_ id: String) async {
        await operation {
            let start = Date()
            let end = start.addingTimeInterval(48 * 3_600)
            let list: [MeetingInvite]
            if id == Self.direct { list = try await MeetingGoogle.events(start: start, end: end) }
            else { list = try local(id, start: start, end: end) }
            try Task.checkCancellation()
            var ids = Set<String>()
            events = list.sorted { $0.start < $1.start }.filter { $0.end > start && ids.insert($0.id).inserted }
            updated = Date()
            performance.metrics.event("Refreshed upcoming meetings", ["events": events.count, "direct": id == Self.direct ? 1 : 0], stage: .calendar)
        }
    }

    private func operation(_ work: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        error = nil
        let start = MeetingMetrics.now
        defer {
            busy = false
            performance.record(.calendar, MeetingMetrics.elapsed(start), warnAbove: 12_000)
        }
        do { try await work() }
        catch is CancellationError { return }
        catch {
            self.error = (error as? MeetingFailure)?.message ?? "Calendar is unavailable. Retry or reconnect your account."
            performance.metrics.event("Calendar operation failed", stage: .calendar, level: .warning, error: error)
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
            throw MeetingFailure("Choose a Google desktop OAuth client JSON file.")
        }
        let callback = try await MeetingAuthorization().start("https://accounts.google.com/o/oauth2/v2/auth", parameters: [
            "client_id": client.client_id, "scope": scope, "access_type": "offline", "prompt": "consent select_account"
        ])
        guard let code = callback.fields["code"], !code.isEmpty else { throw MeetingFailure("Calendar access was declined.") }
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
            throw MeetingFailure("Check that only read access to Google Calendar events is granted.")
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
            catch { throw MeetingFailure("Disconnected locally. Remove access in your Google account to finish.") }
        }
    }

    static func events(start: Date, end: Date) async throws -> [MeetingInvite] {
        guard let login = try MeetingKeychain.read(key, as: Login.self), let refresh = login.grant.refresh_token else {
            throw MeetingFailure("Connect Google Calendar again.")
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
        throw MeetingFailure("Too many events. Choose a smaller calendar synced to this Mac.")
    }
}
