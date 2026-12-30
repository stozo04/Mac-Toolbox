import Foundation

/// A single authenticated Responses connection for a single approval. The prepared
/// response is used once. Subsequent turns are independent, never children of an answer.
struct MeetingResponseSocket: Sendable {
    let send: @Sendable (String) async throws -> Void
    let read: @Sendable () async throws -> Data
    let close: @Sendable () -> Void
    var handshakeStatus: @Sendable () -> Int? = { nil }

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
        }, handshakeStatus: { (socket.response as? HTTPURLResponse)?.statusCode })
    }

    struct Result {
        let id: String
        let deltas: Int
        let processing: MeetingStream.Processing
    }

    /// Only retry a failed warmup, a closed connection before any answer, or an expired
    /// parent. Never retry an account, model or quota failure or a partial completion.
    enum Connection: Error { case unavailable, expired }

    /// A failed upgrade may surface as a transport error before there are
    /// any response events. Preserve account restrictions on that path too.
    private func checkTransport(_ error: Error) throws {
        if let failure = error as? MeetingFailure { throw failure }
        if let status = handshakeStatus(), MeetingFailure.requiresReview(status) {
            throw MeetingStream.Fault.failure(status: status)
        }
        if let url = error as? URLError, [.userAuthenticationRequired, .userCancelledAuthentication].contains(url.code) {
            throw MeetingStream.Fault.failure(status: 401)
        }
        try Task.checkCancellation()
    }

    func run(_ payload: String, preparing: Bool, onOutput: @escaping @MainActor @Sendable () -> Void = {},
             update: @escaping @Sendable (String) async -> Void) async throws -> Result {
        let watchdog = Task {
            try await Task.sleep(for: .seconds(preparing ? 5 : 25))
            if !Task.isCancelled { close() }
        }
        defer { watchdog.cancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            do { try await send(payload) } catch {
                try checkTransport(error)
                throw Connection.unavailable
            }
            var response = MeetingStream()
            var receivedOutput = false
            for _ in 0..<2_000 {
                try Task.checkCancellation()
                let data: Data
                do { data = try await read() } catch {
                    try checkTransport(error)
                    if !receivedOutput { throw Connection.unavailable }
                    throw MeetingFailure("The connection stopped during a suggestion. Review Assistant to reconnect.", reply: .interrupted)
                }
                try Task.checkCancellation()
                guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let type = event["type"] as? String else {
                    throw MeetingFailure("Unexpected live response.", reply: .malformed)
                }
                if type == "error" || type == "response.failed" || type == "response.incomplete" {
                    let fault = MeetingStream.Fault(event)
                    if fault.failure.requiresReview { throw fault.failure }
                    guard type != "response.incomplete", !receivedOutput else { throw fault.failure }
                    if !preparing && ["previous_response_not_found", "previous_response_id_not_found"].contains(fault.code) {
                        throw Connection.expired
                    }
                    if preparing && ["unsupported_parameter", "websocket_unsupported", "unsupported_websocket", "unknown_parameter"].contains(fault.code) {
                        throw Connection.unavailable
                    }
                    throw fault.failure
                }
                // Only an empty generate:false result can supply the first
                // parent. Generated content also rules out an HTTP replay.
                if !receivedOutput, MeetingStream.isOutput(type) {
                    if preparing { throw MeetingFailure("Unexpected output during preparation.", reply: .malformed) }
                    // Even an empty final message may have used the plan.
                    // Never replay it when only the completion receipt is lost.
                    receivedOutput = true
                    await onOutput()
                }
                if type == "response.completed" {
                    guard let result = event["response"] as? [String: Any], result["status"] as? String == "completed",
                          result["error"] == nil || result["error"] is NSNull,
                          let id = result["id"] as? String, !id.isEmpty else {
                        throw MeetingStream.Fault(event).failure
                    }
                    if preparing, let output = result["output"], !(output is NSNull), (output as? [Any])?.isEmpty != true {
                        throw MeetingFailure("Unexpected output during preparation.", reply: .malformed)
                    }
                    if !preparing { try response.validateResult(result) }
                    return Result(id: id, deltas: response.deltas, processing: preparing ? .unreported : .init(result))
                }
                if !preparing, type == "response.output_item.added" || type == "response.output_text.delta" {
                    guard data.count < MeetingStream.eventLimit, String(data: data, encoding: .utf8) != nil else {
                        throw MeetingFailure("Couldn’t decode guidance.", reply: .malformed)
                    }
                    if try response.acceptOutput(event, type: type) { await update(response.text) }
                }
            }
            throw MeetingFailure("Unexpected live response length.", reply: .malformed)
        } onCancel: { close() }
    }
}
