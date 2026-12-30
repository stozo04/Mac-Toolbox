import XCTest
@testable import Toolbox

/// Both the session and the transport tests consume the same stream of events.
final class MeetingSocketFixture: Sendable {
    let outgoing = Locked([String]())
    let closed = Locked(0)
    private let incoming: Locked<[String]>
    private let onRead: @Sendable (String) async throws -> Void
    var remaining: Int { incoming.value.count }

    init(_ messages: [String], onRead: @escaping @Sendable (String) async throws -> Void = { _ in }) {
        incoming = Locked(messages)
        self.onRead = onRead
    }

    var socket: MeetingResponseSocket {
        .init(send: { [outgoing] text in outgoing.update { $0.append(text) } }, read: { [incoming, onRead] in
            var output: String?
            incoming.update { if !$0.isEmpty { output = $0.removeFirst() } }
            guard let output else { throw URLError(.networkConnectionLost) }
            try await onRead(output)
            return Data(output.utf8)
        }, close: { [closed] in closed.update { $0 += 1 } })
    }

    func payload(_ number: Int) throws -> [String: Any] {
        let text = try outgoing.value.element(at: number)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }
}

final class MeetingResponseSocketTests: XCTestCase {
    func testLostReceiptAfterOutputCannotTriggerASecondRequest() async {
        let events = [
            #"{"type":"response.output_item.done","output_index":0,"item":{"type":"message","phase":"final_answer","content":[{"type":"output_text","text":""}]}}"#,
            #"{"type":"response.output_text.done","output_index":0,"text":"SKIP|"}"#
        ]
        for message in events {
            for ending in [[], [#"{"type":"error","error":{"code":"previous_response_not_found"}}"#]] {
                let channel = MeetingSocketFixture([message] + ending)
                do {
                    _ = try await channel.socket.run("{}", preparing: false) { _ in XCTFail("No validated guidance") }
                    XCTFail("No completed response")
                } catch is MeetingResponseSocket.Connection {
                    XCTFail("The server already produced an output. Retrying could spend another Fast request.")
                } catch {
                    XCTAssertTrue(error is MeetingFailure)
                }
            }
        }
    }

    func testProcessingComesOnlyFromValidatedCompletionsOnEitherTransport() async throws {
        let tiers: [(String, MeetingStream.Processing)] = [("priority", .fast), ("fast", .fast), ("default", .standard), ("auto", .unreported), ("other", .unreported)]
        for (value, expected) in tiers {
            let events = [
                #"{"type":"response.created","response":{"service_tier":"fast"}}"#,
                #"{"type":"response.output_text.delta","delta":"SKIP|"}"#,
                #"{"type":"response.completed","response":{"id":"a","status":"completed","service_tier":"\#(value)"}}"#
            ]
            var stream = MeetingStream()
            for event in events {
                XCTAssertEqual(stream.processing, .unreported)
                _ = try stream.accept("data: " + event)
                _ = try stream.accept("")
            }
            XCTAssertEqual(stream.processing, expected)
            let channel = MeetingSocketFixture(events)
            let response = try await channel.socket.run("{}", preparing: false, update: { _ in })
            XCTAssertEqual(response.processing, expected)
        }
    }

    func testSocketAndHTTPValidateTheSameDeltas() async throws {
        let deltas = ["IDEA|Check ", "", "the résumé."]
        let events = deltas.map { #"{"type":"response.output_text.delta","delta":"\#($0)"}"# }
            + [#"{"type":"response.completed","response":{"id":"answer","status":"completed"}}"#]
        try await checkUpdates(events, ["IDEA|Check ", "IDEA|Check the résumé."], count: deltas.count)
    }

    func testIntermediateUpdatesNeverAppearOrMergeWithTheFinalDecision() async throws {
        for decision in ["IDEA|Check the dashboard.", "SKIP|"] {
            let events = [
                #"{"type":"response.output_item.added","output_index":0,"item":{"type":"reasoning"}}"#,
                #"{"type":"response.output_item.added","output_index":1,"item":{"type":"message","phase":"commentary"}}"#,
                #"{"type":"response.output_text.delta","output_index":1,"delta":"IDEA|Look at last "}"#,
                #"{"type":"response.output_text.delta","output_index":1,"delta":"week’s report."}"#,
                #"{"type":"response.output_item.done","output_index":1,"item":{"type":"message","phase":"commentary"}}"#,
                #"{"type":"response.output_item.added","output_index":2,"item":{"type":"message","phase":"final_answer"}}"#,
                #"{"type":"response.output_text.delta","output_index":2,"delta":"\#(decision)"}"#,
                #"{"type":"response.completed","response":{"id":"answer","status":"completed"}}"#
            ]
            try await checkUpdates(events, [decision], count: 3)
        }
    }

    func testExplicitlyEmptyFinalMessageAfterProgressStaysSilent() async throws {
        let events = [
            #"{"type":"response.output_item.added","output_index":0,"item":{"type":"message","phase":"commentary"}}"#,
            #"{"type":"response.output_text.delta","output_index":0,"delta":"IDEA|Check the dashboard."}"#,
            #"{"type":"response.output_item.added","output_index":1,"item":{"type":"message","phase":"final_answer"}}"#,
            #"{"type":"response.completed","response":{"id":"done","status":"completed","output":[{"type":"message","phase":"final_answer","content":[{"type":"output_text","text":""}]}]}}"#
        ]
        try await checkUpdates(events, [], count: 1)
    }

    func testExplicitlyEmptyFinalMessageWithoutProgressStaysSilent() async throws {
        let events = [
            #"{"type":"response.output_item.added","output_index":0,"item":{"type":"message","phase":"final_answer"}}"#,
            #"{"type":"response.output_item.done","output_index":0,"item":{"type":"message","phase":"final_answer","content":[{"type":"output_text","text":""}]}}"#,
            #"{"type":"response.completed","response":{"id":"done","status":"completed","output":[{"type":"message","phase":"final_answer","content":[{"type":"output_text","text":""}]}]}}"#
        ]
        try await checkUpdates(events, [], count: 0)
    }

    func testDroppedFinalDeltasCannotChooseAnotherFactOrTruncateADecision() async throws {
        for (partial, full) in [("FACT|D1", "FACT|D10"), ("IDEA|Check the result.|", "IDEA|Check the result.|FACT|D1")] {
            let delta = #"{"type":"response.output_text.delta","delta":"\#(partial)"}"#
            let message = #"{"type":"message","phase":"final_answer","content":[{"type":"output_text","text":"\#(full)"}]}"#
            let finish = #"{"type":"response.completed","response":{"id":"done","status":"completed","output":[\#(message)]}}"#
            var stream = MeetingStream()
            _ = try stream.accept("data: " + delta)
            XCTAssertTrue(try stream.accept(""))
            _ = try stream.accept("data: " + finish)
            XCTAssertThrowsError(try stream.accept("")) { error in
                XCTAssertEqual(MeetingMetrics.safeDetails(error)["response_issue"], "interrupted")
            }
            XCTAssertFalse(stream.complete)
            let socket = MeetingSocketFixture([delta, finish]).socket
            do {
                _ = try await socket.run("{}", preparing: false) { _ in }
                XCTFail("The final message differed from the received text")
            } catch {
                XCTAssertEqual(MeetingMetrics.safeDetails(error)["response_issue"], "interrupted")
            }
        }
    }

    func testCompletedContentMatchesOnlyTheFinalAnswerOnBothTransports() async throws {
        let reasoning = #"{"type":"reasoning"}"#
        let progress = #"{"type":"message","phase":"commentary","content":[{"type":"output_text","text":"Checking."}]}"#
        let final = #"{"type":"message","phase":"final_answer","content":[{"type":"output_text","text":"IDEA|Check the résumé."}]}"#
        let events = [
            #"{"type":"response.output_item.added","output_index":1,"item":{"type":"message","phase":"commentary"}}"#,
            #"{"type":"response.output_text.delta","output_index":1,"delta":"Checking."}"#,
            #"{"type":"response.output_text.delta","output_index":2,"delta":"IDEA|Check the résumé."}"#,
            #"{"type":"response.completed","response":{"id":"done","status":"completed","output":[\#(reasoning),\#(progress),\#(final)]}}"#
        ]
        try await checkUpdates(events, ["IDEA|Check the résumé."], count: 2)
    }

    func testAnEmptyEndingCannotHideAnEarlierLostAnswerOrARefusal() throws {
        let blank = #"{"type":"message","phase":"final_answer","content":[{"type":"output_text","text":""}]}"#
        for part in [#"{"type":"refusal","refusal":"declined"}"#, #"{"type":"output_text","text":"never streamed"}"#] {
            let other = #"{"type":"message","phase":"final_answer","content":[\#(part)]}"#
            var stream = MeetingStream()
            _ = try stream.acceptOutput(["item": ["phase": "commentary"], "output_index": 0], type: "response.output_item.added")
            _ = try stream.accept(#"data: {"type":"response.completed","response":{"status":"completed","output":[\#(other),\#(blank)]}}"#)
            XCTAssertThrowsError(try stream.accept(""))
            XCTAssertFalse(stream.complete)
        }
    }

    func testMissingFinalTextAndRefusalsStillFailAfterAProgressUpdate() throws {
        for part in [#"{"type":"refusal","refusal":"declined"}"#, #"{"type":"output_text","text":"never streamed"}"#, #"{"type":"output_text"}"#] {
            var stream = MeetingStream()
            _ = try stream.acceptOutput(["item": ["phase": "commentary"], "output_index": 0], type: "response.output_item.added")
            let output = #"[{"type":"message","phase":"final_answer","content":[\#(part)]}]"#
            _ = try stream.accept(#"data: {"type":"response.completed","response":{"status":"completed","output":\#(output)}}"#)
            XCTAssertThrowsError(try stream.accept("")) { error in
                XCTAssertEqual(MeetingMetrics.safeDetails(error)["response_issue"], "empty")
            }
            XCTAssertFalse(stream.complete)
        }
    }

    func testConnectionLossAfterACommentCannotTriggerARequestReplay() async {
        let socket = MeetingSocketFixture([
            #"{"type":"response.output_item.added","output_index":0,"item":{"type":"message","phase":"commentary"}}"#,
            #"{"type":"response.output_text.delta","output_index":0,"delta":"IDEA|Check the source."}"#
        ]).socket
        do {
            _ = try await socket.run("{}", preparing: false) { _ in XCTFail("Commentary is not a decision") }
            XCTFail("Expected an interrupted stream")
        } catch {
            XCTAssertEqual(MeetingMetrics.safeDetails(error)["response_issue"], "interrupted")
        }
    }

    func testCommentaryRequiresAnIndexAndStillCountsTowardsTheSizeLimit() throws {
        var stream = MeetingStream()
        let item = ["type": "message", "phase": "commentary"]
        let added = "response.output_item.added"
        let delta = "response.output_text.delta"
        var malformed = stream
        XCTAssertThrowsError(try malformed.acceptOutput(["item": item], type: added))
        XCTAssertFalse(try stream.acceptOutput(["item": item, "output_index": 1], type: added))
        malformed = stream
        XCTAssertThrowsError(try malformed.acceptOutput(["delta": "ambiguous"], type: delta))
        XCTAssertFalse(try stream.acceptOutput(["output_index": 1, "delta": String(repeating: "a", count: 16_375)], type: delta))
        XCTAssertThrowsError(try stream.acceptOutput(["output_index": 2, "delta": String(repeating: "b", count: 10)], type: delta))
        XCTAssertTrue(stream.text.isEmpty)
    }

    func testCommentaryCannotChangeItsIndexToBecomeAnAnswer() throws {
        var stream = MeetingStream()
        let item = ["type": "message", "phase": "commentary", "id": "c"]
        XCTAssertFalse(try stream.acceptOutput(["item": item, "output_index": 1], type: "response.output_item.added"))
        let conflicting: [String: Any] = ["output_index": 2, "item_id": "c", "delta": "IDEA|Check the report."]
        XCTAssertThrowsError(try stream.acceptOutput(conflicting, type: "response.output_text.delta"))
        XCTAssertTrue(stream.text.isEmpty)
    }

    func testWarmupWithGeneratedTextCannotBecomeAParentOrBeRetried() async {
        let completion = #"{"type":"response.completed","response":{"id":"base","status":"completed"}}"#
        let message = #"{"type":"response.output_item.added","output_index":0,"item":{"type":"message","phase":"commentary"}}"#
        let delta = #"{"type":"response.output_text.delta","output_index":0,"delta":"IDEA|Check the dashboard."}"#
        let unexpected = #"{"type":"response.completed","response":{"id":"base","status":"completed","output":[{"type":"message","phase":"final_answer"}]}}"#
        for input in [[message, delta, completion], [delta], [unexpected]] {
            let socket = MeetingSocketFixture(input).socket
            do {
                _ = try await socket.run("{}", preparing: true) { _ in XCTFail("Unexpected warm-up output") }
                XCTFail("Generated content cannot supply a parent response")
            } catch {
                XCTAssertEqual(MeetingMetrics.safeDetails(error)["response_issue"], "malformed")
            }
        }
    }

    private func checkUpdates(_ events: [String], _ expected: [String], count: Int) async throws {
        var stream = MeetingStream()
        var http = [String]()
        for event in events {
            _ = try stream.accept("data: " + event)
            if try stream.accept("") { http.append(stream.text) }
        }
        let received = Locked([String]())
        let socket = MeetingSocketFixture(events).socket
        let result = try await socket.run("{}", preparing: false) { text in received.update { $0.append(text) } }
        XCTAssertEqual(http, expected)
        XCTAssertEqual(received.value, expected)
        XCTAssertEqual(result.deltas, count)
        XCTAssertEqual(result.deltas, stream.deltas)
    }

    func testMalformedOrOversizedSocketDeltaIsTerminal() async {
        let extra = String(repeating: "x", count: 1_048_576)
        let large = String(repeating: "é", count: 8_192)
        for event in [#"{"type":"response.output_text.delta","delta":null}"#,
                      #"{"type":"response.output_text.delta","delta":"ok","extra":"\#(extra)"}"#,
                      #"{"type":"response.output_text.delta","delta":"\#(large)"}"#] {
            let socket = MeetingResponseSocket(send: { _ in }, read: { Data(event.utf8) }, close: {})
            do {
                _ = try await socket.run("{}", preparing: false) { _ in XCTFail("Invalid delta delivered") }
                XCTFail("Malformed stream completed")
            } catch {
                XCTAssertEqual(MeetingMetrics.safeDetails(error)["response_issue"], "malformed")
            }
        }
    }

    func testTerminalStatusTakesPrecedenceOverFallbackAndPreservesNoServerText() async {
        let events: [(String, Int?, String)] = [
            (#"{"type":"error","status":429,"error":{"code":"previous_response_not_found"}}"#, 429, "failed"),
            (#"{"type":"error","status":"failed","status_code":403,"code":"previous_response_id_not_found"}"#, 403, "failed"),
            (#"{"type":"error","status":503,"code":"previous_response_id_not_found"}"#, 503, "failed"),
            (#"{"type":"error","error":{"status_code":429,"code":"previous_response_not_found"}}"#, 429, "failed"),
            (#"{"type":"response.failed","response":{"error":{"status":403,"message":"private-value"}}}"#, 403, "failed"),
            (#"{"type":"response.failed","response":{"error":{"code":"insufficient_quota"}}}"#, 429, "failed"),
            (#"{"type":"error","code":"previous_response_id_not_found","response":{"error":null},"error":{"code":"rate_limit_exceeded"}}"#, 429, "failed"),
            (#"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_unavailable"}}}"#, 503, "failed"),
            (#"{"type":"response.failed","response":{"error":{"code":"private-value","type":"rate_limit_error"}}}"#, 429, "failed"),
            (#"{"type":"response.incomplete","response":{"error":{"code":"private-value"}}}"#, nil, "incomplete"),
            (#"{"type":"response.completed","response":{"id":"answer","status":"completed"}}"#, nil, "empty")
        ]
        for (event, status, issue) in events {
            let socket = MeetingResponseSocket(send: { _ in }, read: { Data(event.utf8) }, close: {})
            do {
                _ = try await socket.run("{}", preparing: false) { _ in XCTFail("Unexpected output") }
                XCTFail("A failed decision cannot succeed")
            } catch let failure as MeetingFailure {
                XCTAssertEqual(failure.httpStatus, status)
                let details = MeetingMetrics.safeDetails(failure)
                XCTAssertEqual(details["response_issue"], issue)
                XCTAssertFalse(String(describing: details).contains("private-value"))
            } catch {
                XCTFail("Expected a terminal failure with status \(status ?? 0), got \(error)")
            }
        }
    }

    func testRejectedUpgradeCannotBeRetriedAsAnUnavailableSocket() async {
        for status in [401, 403, 429, 503] {
            for rejectSend in [true, false] {
                let socket = MeetingResponseSocket(send: { _ in
                    if rejectSend { throw URLError(.badServerResponse) }
                }, read: {
                    throw URLError(.networkConnectionLost)
                }, close: {}, handshakeStatus: { status })
                do {
                    _ = try await socket.run("{}", preparing: true) { _ in XCTFail("Unexpected output") }
                    XCTFail("A rejected upgrade cannot succeed")
                } catch let error as MeetingFailure {
                    XCTAssertEqual(error.httpStatus, status)
                    XCTAssertTrue(error.requiresReview)
                } catch {
                    XCTFail("Upgrade failure must stop sharing")
                }
            }
        }
    }
}
