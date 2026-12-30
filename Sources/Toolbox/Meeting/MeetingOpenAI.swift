import CryptoKit
import Foundation

struct MeetingAccount: Codable, Identifiable, Equatable {
    let id: String
    let client: String
    let label: String
    func matches(_ account: Self) -> Bool { id == account.id && client == account.client }
    var title: String { "\(label) · \(id.prefix(5))" }
    static func key(client: String, subject: String) -> String {
        Data(SHA256.hash(data: Data((client + "/" + subject).utf8))).meetingBase64
    }
}

@MainActor @Observable
final class MeetingOpenAI {
    struct Token: Codable {
        let access_token: String
        let refresh_token: String?
        let token_type: String
        let id_token: String?
        let expires_in: Int
        let scope: String?
    }

    struct Session: Codable {
        let account: MeetingAccount
        let token: Token
        let expires: Date
        let idToken: String
        let refresh: String
        var pendingReview: Bool?

        init(account: MeetingAccount, token: Token, previous: Session? = nil) throws {
            guard let refresh = token.refresh_token ?? previous?.refresh, !refresh.isEmpty,
                  let identity = token.id_token ?? previous?.idToken, !identity.isEmpty,
                  !token.access_token.isEmpty, token.token_type.lowercased() == "bearer", token.expires_in > 0,
                  token.scope?.split(separator: " ").contains("chatgpt.tokens.use.direct") ?? (previous != nil)
            else { throw MeetingFailure("No permission to use the ChatGPT plan. Check your account and workspace.") }
            self.account = account
            self.token = token
            self.refresh = refresh
            self.idToken = identity
            pendingReview = previous?.pendingReview
            expires = Date().addingTimeInterval(TimeInterval(token.expires_in))
        }
    }

    /// Keep tests entirely in memory, including token rotation, model discovery and revocation.
    struct Services {
        let read: (String, _ interactive: Bool) throws -> Session?
        let write: (Session, String, _ interactive: Bool) throws -> Void
        let delete: (String) throws -> Void
        let data: (URLRequest) async throws -> Data
        let post: (String, [String: String]) async throws -> Data

        typealias Stream = (URLRequest, @escaping @Sendable (Int) async -> Void, @escaping @Sendable (String) async -> Void) async throws -> MeetingStream.Receipt
        var stream: Stream?
        var socket: ((URLRequest) -> MeetingResponseSocket)?

        static let live = Self(read: { try MeetingKeychain.read($0, as: Session.self, interactive: $1) },
                               write: { try MeetingKeychain.write($0, name: $1, interactive: $2) },
                               delete: MeetingKeychain.delete, data: MeetingHTTP.data, post: MeetingHTTP.post, stream: MeetingResponses.online, socket: MeetingResponseSocket.open)
    }

    private struct Catalog: Decodable { let models: [MeetingModelChoice] }
    private let issuer = "https://auth.openai.com"
    private let accounts = "https://auth.openai.com/api/accounts"
    private let resource = "https://api.openai.com/v1"
    private let files: MeetingFiles
    private var session: Session?
    private let services: Services
    private(set) var registrations = MeetingAccounts.loading
    private(set) var models: [MeetingModelChoice] = []
    private(set) var busy = false
    var selected = ""
    var livePreferences = [String: String]()
    var fastLiveModels = Set<String>()
    var welcome: Bool { session?.pendingReview == true }
    var account: MeetingAccount? { session?.account }
    var ready: Bool { account != nil && models.contains { $0.id == selected } && !busy }
    private var renewing: Task<Session, Error>?
    private var generation = UUID()

    init(files: MeetingFiles, services: Services = .live) {
        self.files = files
        self.services = services
    }

    func loadAccounts() throws {
        guard !busy, session == nil else { return }
        try reloadAccounts()
    }

    private func reloadAccounts() throws {
        do { registrations = try MeetingAccounts.read(files) }
        catch {
            registrations = .unavailable
            throw error
        }
    }

    private func checkRegistration(_ existing: MeetingAccount?) throws {
        try reloadAccounts()
        guard registrations.permits(existing) else {
            throw MeetingFailure("Only one ChatGPT account can be saved. Disconnect the other sign-in first.")
        }
    }

    private func registration(_ existing: MeetingAccount?) throws -> (MeetingAuthorization, [String: String]) {
        let host = try files.read("host.json", fallback: "urn:uuid:" + UUID().uuidString.lowercased())
        try files.store(host, in: "host.json")
        let login = MeetingAuthorization()
        var params = ["client_id": existing?.client ?? "dynamic_agent_client", "resource": resource, "ext_agent_host_id": host,
                      "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct", "nonce": login.nonce]
        if existing == nil { params["agent_name_hint"] = "Toolbox" }
        return (login, params)
    }

    private func authorize(_ existing: MeetingAccount?) async throws -> Session {
        let configuration = try await services.data(URLRequest(url: MeetingHTTP.url(issuer + "/.well-known/openid-configuration")))
        guard let config = try JSONSerialization.jsonObject(with: configuration) as? [String: Any],
              config["issuer"] as? String == issuer, config["authorization_endpoint"] as? String == accounts + "/authorize",
              config["token_endpoint"] as? String == accounts + "/oauth/token", config["revocation_endpoint"] as? String == accounts + "/oauth/revoke",
              config["jwks_uri"] as? String == issuer + "/.well-known/jwks.json" else { throw MeetingIdentity.invalid }
        let (login, params) = try registration(existing)
        let callback = try await login.start(accounts + "/authorize", parameters: params)
        guard let client = callback.fields["client_id"] ?? existing?.client, !client.isEmpty, client != "dynamic_agent_client",
              existing == nil || existing?.client == client, let code = callback.fields["code"] else { throw MeetingIdentity.invalid }
        let bytes = try await services.post(accounts + "/oauth/token", ["client_id": client, "code": code, "redirect_uri": callback.redirect,
            "resource": resource, "code_verifier": callback.attempt.verifier, "grant_type": "authorization_code"])
        let token = try JSONDecoder().decode(Token.self, from: bytes)
        do {
            let keys = try await services.data(URLRequest(url: MeetingHTTP.url(issuer + "/.well-known/jwks.json")))
            let id = try MeetingIdentity.verify(token: token.id_token ?? "", keySet: keys, client: client, nonce: callback.attempt.nonce)
            let account = MeetingAccount(id: MeetingAccount.key(client: client, subject: id.subject), client: client, label: id.label)
            guard existing == nil || account.id == existing?.id else { throw MeetingIdentity.invalid }
            return try Session(account: account, token: token)
        } catch {
            if let refresh = token.refresh_token { _ = await revoke(client, refresh) }
            throw error
        }
    }

    private func refreshed(_ saved: Session, interactive: Bool = false) async throws -> Session {
        try Task.checkCancellation()
        guard saved.expires.timeIntervalSinceNow < 120 else { return saved }
        let revision = generation
        let data = try await services.post(accounts + "/oauth/token", [
            "grant_type": "refresh_token", "refresh_token": saved.refresh, "resource": resource, "client_id": saved.account.client])
        let replacement = try Session(account: saved.account, token: JSONDecoder().decode(Token.self, from: data), previous: saved)
        guard generation == revision else {
            _ = await revoke(saved.account.client, replacement.refresh)
            throw CancellationError()
        }
        try services.write(replacement, "plan-" + saved.account.id, interactive)
        return replacement
    }

    /// Reopening Meeting can refresh the one saved session. Only an explicit click may
    /// open a browser. A temporary outage must never revoke or forget a saved account.
    func connect(_ existing: MeetingAccount?, interactive: Bool = true) async throws {
        guard !busy, session == nil else { throw MeetingFailure("ChatGPT is already connected or connecting.") }
        try Task.checkCancellation()
        try checkRegistration(existing)
        busy = true
        defer { busy = false }
        if let existing, let value = try services.read("plan-" + existing.id, interactive) {
            guard value.account.matches(existing) else { throw MeetingIdentity.invalid }
            do {
                // Once a refresh starts, persist the rotated grant even if the window closes.
                let rotation = Task { try await self.refreshed(value, interactive: interactive) }
                let candidate = try await rotation.value
                let eligible = try await availableModels(candidate)
                try checkRegistration(existing)
                activate(candidate, models: eligible)
                return
            } catch let error as MeetingFailure where interactive && [400, 401, 403].contains(error.httpStatus) {
                // The saved grant can no longer be used. Reauthorize the same registration.
            }
        }
        guard interactive else { throw MeetingFailure("Reconnect your saved ChatGPT account in Settings.") }
        try Task.checkCancellation()
        var candidate = try await authorize(existing)
        candidate.pendingReview = true
        let key = "plan-" + candidate.account.id
        var written = false
        do {
            let eligible = try await availableModels(candidate)
            try checkRegistration(existing)
            try services.write(candidate, key, true)
            written = true
            try files.store([candidate.account], in: "accounts.json")
            registrations = .saved(candidate.account)
            activate(candidate, models: eligible)
        } catch {
            if written { try? services.delete(key) }
            _ = await revoke(candidate.account.client, candidate.refresh)
            throw error
        }
    }

    private func availableModels(_ candidate: Session) async throws -> [MeetingModelChoice] {
        try Task.checkCancellation()
        var request = URLRequest(url: try MeetingHTTP.url(resource + "/models"))
        request.setValue("Bearer " + candidate.token.access_token, forHTTPHeaderField: "Authorization")
        let catalog = try JSONDecoder().decode(Catalog.self, from: await services.data(request))
        var seen = Set<String>()
        let eligible = catalog.models.filter {
            $0.visibility == "list" && $0.slug.range(of: "^[a-zA-Z0-9_.:-]{1,128}$", options: .regularExpression) != nil && seen.insert($0.slug).inserted
        }
        guard !eligible.isEmpty else { throw MeetingFailure("No compatible models were listed for this workspace.") }
        try Task.checkCancellation()
        return eligible
    }

    private func activate(_ candidate: Session, models eligible: [MeetingModelChoice]) {
        session = candidate
        generation = UUID()
        models = eligible
        selected = eligible.first { $0.slug.lowercased() == "gpt-6.3-astra" }?.slug ?? eligible.first?.slug ?? ""
    }

    func acknowledgeUsage() throws {
        guard var current = session, welcome, !busy else { return }
        current.pendingReview = false
        try services.write(current, "plan-" + current.account.id, true)
        session = current
    }

    /// Do not quit between the server rotating an in-use grant and the Keychain write.
    func finishRenewal() async {
        _ = await renewing?.result
    }

    func openSocket(token: String) -> MeetingResponseSocket? {
        guard let factory = services.socket, let url = URL(string: "wss://api.openai.com/v1/responses") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return factory(request)
    }

    func stream(_ request: URLRequest, headers: @escaping @Sendable (Int) async -> Void,
                update: @escaping @Sendable (String) async -> Void) async throws -> MeetingStream.Receipt {
        guard let stream = services.stream else { throw MeetingFailure("The test service has no reply stream.") }
        return try await stream(request, headers, update)
    }

    func token() async throws -> String {
        guard let current = session, ready, !welcome else { throw MeetingFailure("Connect your ChatGPT plan in Settings first.") }
        if current.expires.timeIntervalSinceNow >= 120 { return current.token.access_token }
        let id = generation
        if let renewing {
            let updated = try await renewing.value
            guard id == generation else { throw CancellationError() }
            return updated.token.access_token
        }
        let task = Task { try await self.refreshed(current) }
        renewing = task
        defer { renewing = nil }
        let updated = try await task.value
        guard generation == id else { throw CancellationError() }
        session = updated
        return updated.token.access_token
    }

    private func revoke(_ client: String, _ token: String) async -> Bool {
        let form = ["client_id": client, "token": token, "token_type_hint": "refresh_token"]
        // Also run after the originating sign-in task has been cancelled.
        let url = accounts + "/oauth/revoke"
        return await Task {
            do {
                _ = try await services.post(url, form)
                return true
            } catch {
                return (try? await services.post(url, form)) != nil
            }
        }.value
    }

    private func recoveryInstructions(_ key: String) -> MeetingFailure {
        MeetingFailure("Couldn’t verify the saved credential. Revoke this sign-in in ChatGPT, remove “\(key)” from Keychain Access, then click Disconnect again.")
    }

    func disconnect(_ target: MeetingAccount, locallyRemoved: () -> Void = {}) async throws {
        guard !busy, session?.account.matches(target) != false else { throw MeetingFailure("Check the active ChatGPT account.") }
        try reloadAccounts()
        let remaining = try registrations.removing(target)
        busy = true
        defer { busy = false }
        let key = "plan-" + target.id
        let old: Session?
        do { old = try session ?? services.read(key, true) }
        catch is DecodingError { throw recoveryInstructions(key) }
        if let old, !old.account.matches(target) { throw recoveryInstructions(key) }
        try services.delete(key)
        generation = UUID()
        session = nil
        models = []
        livePreferences.removeAll()
        fastLiveModels.removeAll()
        // Forget model choices even if the subsequent online revocation fails.
        locallyRemoved()
        selected = ""
        renewing?.cancel()
        do {
            try files.store(remaining, in: "accounts.json")
            registrations = MeetingAccounts(remaining)
        } catch {
            if let old { _ = await revoke(old.account.client, old.refresh) }
            throw error
        }
        if let old, await !revoke(old.account.client, old.refresh) {
            throw MeetingFailure("Local connection removed. Confirm disconnection in ChatGPT settings.")
        }
    }
}
