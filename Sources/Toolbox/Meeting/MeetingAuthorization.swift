import AppKit
import CryptoKit
import LocalAuthentication
import Network
import Security

enum MeetingKeychain {
    private static func key(_ name: String, interactive: Bool = true) -> [String: Any] {
        let service = "com.toolbox.app.meeting" + (AppInfo.isDevelopmentRun ? ".dev" : "")
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: name, kSecAttrSynchronizable as String: false]
        if !interactive {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }
        return query
    }

    static func read<T: Decodable>(_ name: String, as type: T.Type, interactive: Bool = true) throws -> T? {
        var query = key(name, interactive: interactive)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        if status == errSecInteractionNotAllowed { throw MeetingFailure("Unlock your keychain, then click Reconnect.") }
        guard status == errSecSuccess, let data = item as? Data else { throw MeetingFailure("Couldn’t read the Meeting keychain item.") }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func write<T: Encodable>(_ item: T, name: String, interactive: Bool = true) throws {
        let query = key(name, interactive: interactive)
        let values: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(item),
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound && interactive {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw MeetingFailure("Couldn’t save the connection in Keychain.") }
    }

    static func delete(_ name: String) throws {
        let status = SecItemDelete(key(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw MeetingFailure("Remove this connection in Keychain Access.") }
    }
}

extension Data {
    var meetingBase64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init?(meetingBase64 value: String) {
        let data = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: data + String(repeating: "=", count: (4 - data.count % 4) % 4))
    }
}

enum MeetingHTTP {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static let session = makeSession(resourceTimeout: 45)

    static func liveSession() -> URLSession { makeSession(resourceTimeout: 3_600) }

    private static func makeSession(resourceTimeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = resourceTimeout
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }

    static func url(_ address: String, query: [String: String] = [:]) throws -> URL {
        guard var parts = URLComponents(string: address), parts.scheme == "https" else { throw MeetingFailure("Invalid service address.") }
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = parts.url else { throw MeetingFailure("Invalid service address.") }
        return url
    }

    static func check(_ response: URLResponse) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw MeetingFailure("Invalid service response.") }
        switch status {
        case 200...299: break
        case 401, 403: throw MeetingFailure("Access is unavailable. Reconnect and check the selected account’s permissions.", httpStatus: status)
        case 429: throw MeetingFailure("Usage limit reached. Review usage or try again later.", httpStatus: status)
        default: throw MeetingFailure("The service returned HTTP \(status).", httpStatus: status)
        }
    }

    static func data(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        try check(response)
        guard data.count <= 10_000_000 else { throw MeetingFailure("Unexpectedly large service response.") }
        return data
    }

    static func post(_ address: String, _ form: [String: String]) async throws -> Data {
        var request = URLRequest(url: try url(address))
        request.httpMethod = "POST"
        if address.hasSuffix("/revoke") { request.timeoutInterval = 4 }
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let body = form.map { key, value in key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }.joined(separator: "&")
        request.httpBody = Data(body.utf8)
        return try await data(request)
    }
}

/// A short-lived OAuth listener restricted to IPv4 loopback. Never log requests or their query strings.
@MainActor
final class MeetingAuthorization {
    struct Attempt {
        let verifier = random()
        let nonce = random()
        let state = random()
        var challenge: String { Data(SHA256.hash(data: Data(verifier.utf8))).meetingBase64 }

        private static func random() -> String {
            var generator = SystemRandomNumberGenerator()
            return Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).meetingBase64
        }

        func fields(redirect: String) -> [String: String] {
            ["redirect_uri": redirect, "state": state, "response_type": "code", "code_challenge_method": "S256", "code_challenge": challenge]
        }

        func parse(_ target: String, path: String) -> [String: String]? {
            guard target.hasPrefix(path + "?"), let parts = URLComponents(string: target), parts.path == path, parts.fragment == nil else { return nil }
            var fields = [String: String]()
            for item in parts.queryItems ?? [] {
                guard fields[item.name] == nil else { return nil }
                fields[item.name] = item.value ?? ""
            }
            guard fields["state"] == state, fields["error"] != nil || fields["code"]?.isEmpty == false else { return nil }
            return fields
        }
    }

    struct Callback {
        let attempt: Attempt
        let redirect: String
        let fields: [String: String]
    }

    private var listener: NWListener?
    private var timeout: Task<Void, Never>?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var waiting: CheckedContinuation<Callback, Error>?
    private let path = "/auth/callback"
    private let attempt = Attempt()

    func start(_ address: String, parameters: [String: String]) async throws -> Callback {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let service = try NWListener(using: params)
        listener = service
        service.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection) }
        }
        service.stateUpdateHandler = { [weak self, weak service] state in
            Task { @MainActor in
                guard let self, self.waiting != nil else { return }
                switch state {
                case .ready:
                    guard let port = service?.port else { return self.end(.failure(MeetingFailure("Missing sign-in port."))) }
                    let redirect = "http://127.0.0.1:\(port.rawValue)" + self.path
                    let fields = parameters.merging(self.attempt.fields(redirect: redirect)) { _, new in new }
                    guard let request = try? MeetingHTTP.url(address, query: fields), NSWorkspace.shared.open(request) else {
                        return self.end(.failure(MeetingFailure("Couldn’t open sign-in in your browser.")))
                    }
                case .failed: self.end(.failure(MeetingFailure("Couldn’t start the local sign-in listener.")))
                default: break
                }
            }
        }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                waiting = continuation
                service.start(queue: .main)
                timeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(300))
                    if !Task.isCancelled { self?.end(.failure(MeetingFailure("Sign-in expired. Try again."))) }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.end(.failure(CancellationError())) }
        }
    }

    var nonce: String { attempt.nonce }

    private func end(_ result: Result<Callback, Error>) {
        timeout?.cancel()
        timeout = nil
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
        waiting?.resume(with: result)
        waiting = nil
    }

    private func accept(_ connection: NWConnection) {
        guard waiting != nil, connections.count < 8 else { connection.cancel(); return }
        connections[ObjectIdentifier(connection)] = connection
        connection.start(queue: .main)
        receive(connection, data: Data())
        Task { [weak self, weak connection] in
            try? await Task.sleep(for: .seconds(8))
            if let connection { self?.connections[ObjectIdentifier(connection)] = nil; connection.cancel() }
        }
    }

    private func receive(_ connection: NWConnection, data: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] chunk, _, done, error in
            Task { @MainActor in
                guard let self, let chunk, error == nil, self.waiting != nil, let port = self.listener?.port else { connection.cancel(); return }
                let buffer = data + chunk
                guard buffer.count <= 16_384 else { connection.cancel(); return }
                if !done && buffer.range(of: Data("\r\n\r\n".utf8)) == nil { self.receive(connection, data: buffer); return }
                guard let head = String(data: buffer, encoding: .utf8) else { connection.cancel(); return }
                let request = head.components(separatedBy: "\r\n")
                let words = request.first?.split(separator: " ") ?? []
                let host = "127.0.0.1:\(port.rawValue)"
                guard words.count == 3, words.first == "GET", request.contains(where: { $0.lowercased() == "host: " + host }),
                      let fields = self.attempt.parse(String(words[1]), path: self.path) else {
                    connection.cancel()
                    self.connections[ObjectIdentifier(connection)] = nil
                    return
                }
                self.connections[ObjectIdentifier(connection)] = nil
                let body = "Return to Toolbox to check the connection. You can close this tab."
                let message = "HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n" +
                    "Content-Type: text/plain; charset=utf-8\r\nConnection: close\r\nContent-Length: \(body.utf8.count)\r\n\r\n" + body
                connection.send(content: Data(message.utf8), completion: .contentProcessed { _ in connection.cancel() })
                if fields["error"] != nil {
                    self.end(.failure(MeetingFailure("Sign-in was declined or cancelled.")))
                } else {
                    self.end(.success(Callback(attempt: self.attempt, redirect: "http://" + host + self.path, fields: fields)))
                }
            }
        }
    }
}
