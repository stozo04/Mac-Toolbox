import Foundation

/// A single authenticated Responses connection for a single approval. The prepared
/// response stays on this connection. Fork each turn from it, never from an answer.
/// The server keeps only the latest response of each lane, so a turn on the prepared
/// response's own lane would evict it. Every turn needs a new lane.
struct MeetingResponseSocket: Sendable {
    let send: @Sendable (String) async throws -> Void
    let read: @Sendable () async throws -> Data
    let close: @Sendable () -> Void

    static func open(_ request: URLRequest) -> Self {
        let session = MeetingHTTP.liveSession()
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 2_000_000
        socket.resume()
        return Self(send: { try await socket.send(.string($0)) }, read: {
            switch try await socket.receive() {
            case .data(let data): return data
            case .string(let text): return Data(text.utf8)
            @unknown default: throw MeetingFailure("Unexpected live message.")
            }
        }, close: {
            socket.cancel(with: .goingAway, reason: nil)
            session.invalidateAndCancel()
        })
    }

    /// The server refuses a 33rd named lane on one connection.
    static let laneLimit = 32
    private static let connectionProblems: Set<String> = [
        "unsupported_parameter", "unknown_parameter", "websocket_unsupported", "unsupported_websocket", "invalid_stream_id",
        "websocket_stream_limit_reached", "websocket_connection_limit_reached"
    ]

    struct Result {
        let id: String
        let deltas: Int
    }

    /// Only retry a failed warmup, a closed or refused connection before any answer, or an
    /// expired parent. Never retry an account, model or quota failure or a partial completion.
    enum Connection: Error { case unavailable, expired }

    func run(_ payload: String, preparing: Bool, update: @escaping @Sendable (String) async -> Void) async throws -> Result {
        let watchdog = Task {
            try await Task.sleep(for: .seconds(preparing ? 5 : 25))
            if !Task.isCancelled { close() }
        }
        defer { watchdog.cancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            do { try await send(payload) } catch {
                try Task.checkCancellation()
                throw Connection.unavailable
            }
            var response = MeetingStream()
            for _ in 0..<2_000 {
                try Task.checkCancellation()
                let data: Data
                do { data = try await read() } catch {
                    try Task.checkCancellation()
                    if response.deltas == 0 { throw Connection.unavailable }
                    throw MeetingFailure("The connection stopped during a suggestion. Review Assistant to reconnect.")
                }
                try Task.checkCancellation()
                guard let event = try JSONSerialization.jsonObject(with: data) as? [String: Any], let type = event["type"] as? String else {
                    throw MeetingFailure("Unexpected live response.")
                }
                if type == "error" || type == "response.failed" {
                    let result = event["response"] as? [String: Any]
                    let reason = (result?["error"] ?? event["error"]) as? [String: Any]
                    let code = (reason?["code"] ?? event["code"]) as? String ?? ""
                    if !preparing && response.deltas == 0 && ["previous_response_not_found", "previous_response_id_not_found"].contains(code) {
                        throw Connection.expired
                    }
                    let status = (event["status"] ?? event["status_code"]) as? Int
                    if code.contains("usage") || code.contains("rate_limit") || status == 429 {
                        throw MeetingFailure("ChatGPT usage limit reached. Check Manage usage.", httpStatus: 429)
                    }
                    if code.contains("auth") || status == 401 || status == 403 {
                        throw MeetingFailure("Reconnect ChatGPT in Settings.", httpStatus: status ?? 401)
                    }
                    if response.deltas == 0 && Self.connectionProblems.contains(code) {
                        throw Connection.unavailable
                    }
                    throw MeetingFailure("ChatGPT couldn’t finish this suggestion.", httpStatus: status)
                }
                if type == "response.completed" {
                    guard let result = event["response"] as? [String: Any], result["status"] as? String == "completed",
                          result["error"] == nil || result["error"] is NSNull,
                          let id = result["id"] as? String, !id.isEmpty, preparing || response.deltas > 0 else {
                        throw MeetingFailure("ChatGPT returned an incomplete response.")
                    }
                    return Result(id: id, deltas: response.deltas)
                }
                if type == "response.incomplete" { throw MeetingFailure("ChatGPT stopped before completing its answer.") }
                if type == "response.output_text.delta", !preparing {
                    guard let event = String(data: data, encoding: .utf8) else { throw MeetingFailure("Couldn’t decode guidance.") }
                    _ = try response.accept("data: " + event)
                    if try response.accept("") { await update(response.text) }
                }
            }
            throw MeetingFailure("Unexpected live response length.")
        } onCancel: { close() }
    }
}
