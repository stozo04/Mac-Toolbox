import AppKit
import XCTest
@testable import Toolbox

final class MeetingAssistantTests: XCTestCase {
    private let prompt = "How would you merge overlapping intervals?"
    private let fact = MeetingFact(topic: "Deployment", fact: "I supported the blue environment.", origin: "Interview prep",
                                   question: "What was your role in the deployment?")

    @MainActor func testTopLevelPagesAndQuickLaunch() {
        let pages = TopBar.pages.map { $0 == .home ? "All" : $0.logName }
        XCTAssertEqual(pages, ["AI Models", "All", "Audio", "Docs", "Images", "Mac", "Meeting", "Vault", "Video", "Logs"])
        XCTAssertEqual(AppState(arguments: []).page, .home)
        XCTAssertEqual(AppState(arguments: ["--page", "Meeting"]).page, .meeting)
        XCTAssertTrue(MeetingSettings().microphone)
        XCTAssertFalse(MeetingSettings().system)
        XCTAssertFalse(MeetingSettings().includeInvite)
    }

    func testPromptPreparationDoesNotGuessUnknownDetails() {
        XCTAssertEqual(MeetingPrep.suggestion("Engineering interview"), .both)
        XCTAssertEqual(MeetingPrep.suggestion("Technical panel"), .coding)
        XCTAssertEqual(MeetingPrep.suggestion("Recruiter screen"), .hr)
        XCTAssertEqual(MeetingPrep.suggestion("Planning session"), .none)
        XCTAssertEqual(MeetingCard.prepared(for: .both, facts: []).count, 12)
        XCTAssertEqual(MeetingQuestion(prompt, prep: .both, profile: []).instant?.origin, "Prepared cue")
        XCTAssertNil(MeetingQuestion(prompt, prep: .hr, profile: []).instant)
        let q = MeetingQuestion(fact.question, prep: .both, profile: [fact])
        XCTAssertEqual(q.instant?.evidence, fact)
        XCTAssertEqual(q.instant?.text, fact.fact)
        let missing = MeetingQuestion("How many engineers worked on the deployment?", prep: .both, profile: [fact])
        XCTAssertNil(missing.instant)
        XCTAssertEqual(missing.facts, [])
        XCTAssertNil(MeetingTopic.detect("How would you merge intervals and implement an LRU cache?"))
    }

    func testAutomaticQuestionsNeedAnUnambiguousRecipient() {
        func eligible(_ text: String, group: Bool = false, remote: Bool = true, overlap: Bool = false) -> Bool {
            MeetingQuestion.route(text, name: "Robin Lane", others: ["Sam Blue"], group: group, remote: remote, overlap: overlap) == .assistant
        }
        XCTAssertTrue(eligible(prompt))
        XCTAssertTrue(eligible("Robin, how would you merge overlapping ranges?", group: true))
        XCTAssertFalse(eligible("Sam, how would you merge ranges?"))
        XCTAssertFalse(eligible("How would you merge these ranges?", group: true))
        XCTAssertFalse(eligible("Would anyone else explain the deployment?"))
        XCTAssertFalse(eligible("I think that you should try next week."))
        XCTAssertFalse(eligible(prompt, remote: false))
        XCTAssertFalse(eligible(prompt, overlap: true))
    }

    @MainActor func testSliderDoesNotSendOnSwitchAndWorksWithoutConnection() throws {
        let model = MeetingModel(files: try meetingFiles())
        let coach = model.coach
        XCTAssertEqual(coach.mode, .local)
        coach.input = prompt
        coach.ask(prompt, profile: [])
        XCTAssertNotNil(coach.local)
        XCTAssertNil(coach.online)
        coach.automatic = true
        coach.mode = .both
        XCTAssertFalse(coach.automatic)
        XCTAssertNil(coach.local)
        XCTAssertNil(coach.online)
        XCTAssertEqual(coach.last, prompt)
        coach.ask(prompt, profile: [])
        XCTAssertNotNil(coach.local)
        XCTAssertTrue(coach.online?.failed == true)
        coach.mode = .chatGPT
        XCTAssertNil(coach.online)
        coach.ask(prompt, profile: [])
        XCTAssertNil(coach.local)
        XCTAssertTrue(coach.online?.failed == true)
        XCTAssertNil(model.performance.stats[.headers])
        XCTAssertEqual(model.performance.stats[.localOpening]?.count, 2)
    }

    @MainActor func testTurningOffCancelsPendingWorkAndWithholdsSpeechFromBeforeResume() throws {
        let model = MeetingModel(files: try meetingFiles())
        let coach = model.coach
        let turn = MeetingTurn(text: prompt, final: true, offset: 1, sequence: 0, track: .system)
        coach.automatic = true
        let old = coach.enabledAt - 2_000
        coach.ask("Which tradeoffs matter for a Q&A?", profile: [])
        XCTAssertTrue(coach.local?.pending == true)
        coach.automatic = false
        XCTAssertEqual(model.performance.cancelled, 1)
        XCTAssertNil(coach.local)
        coach.automatic = true
        coach.autoSuggest(turn, name: "", invite: nil, profile: [], speechEnd: nil, started: old)
        XCTAssertNil(coach.local)
        XCTAssertEqual(coach.withheld, 1)
        coach.autoSuggest(turn, name: "", invite: nil, profile: [], speechEnd: nil, started: coach.enabledAt)
        XCTAssertNotNil(coach.local)
        coach.shared.insert(fact.id)
        model.newMeeting()
        XCTAssertEqual(coach.shared, [])
        XCTAssertFalse(coach.automatic)
        XCTAssertEqual(coach.last, "")
    }

    @MainActor func testExplicitAssistantOffDoesNotTouchRecordingOrNotes() async throws {
        let model = MeetingModel(files: try meetingFiles())
        await model.open(registerQuit: false)
        model.library.draft.notes = "Still here"
        model.setAssistant(false)
        XCTAssertFalse(model.assistantOn)
        XCTAssertEqual(model.library.draft.notes, "Still here")
        XCTAssertFalse(model.running)
        model.setAssistant(true)
        XCTAssertFalse(model.assistantOn, "Without a connected service the Assistant stays off.")
        XCTAssertNil(model.sheet)
        await model.library.flush()
    }

    func testResponseParserShowsExactEvidenceAndRejectsUnverifiedClaims() throws {
        func parse(_ text: String) -> MeetingSuggestion? { MeetingResponses.parse(text, facts: [fact], engine: "Test") }
        let answer = try XCTUnwrap(parse("F1 | I founded the business and hired 900 people."))
        XCTAssertEqual(answer.text, fact.fact)
        XCTAssertEqual(answer.evidence?.origin, fact.origin)
        XCTAssertNil(parse("F2|I hired a team."))
        XCTAssertNil(parse("IDEA|I invented a product."))
        XCTAssertNil(parse("F1|claim|F2"))
        XCTAssertEqual(parse("UNKNOWN|nothing")?.abstained, true)
        XCTAssertEqual(parse("A repeated question.\nUNKNOWN|What was the cause?")?.abstained, true)
        XCTAssertEqual(parse("IDEA|Hello.\nUNKNOWN | No source.")?.abstained, true)
        XCTAssertEqual(parse("IDEA|Unsupported. Unknown|No source.")?.abstained, true)
        XCTAssertNil(parse("A repeated question.\nF1|unverified"))
        XCTAssertNil(parse("IDEA|Use a unique key. F1|An unsupported claim."))
        XCTAssertEqual(parse("F1|I cannot verify that number.")?.abstained, true)
        XCTAssertEqual(parse("IDEA|Use a hash map.")?.text, "Use a hash map.")
        XCTAssertEqual(parse(#"{"id":"F1"}|untrusted claim"#)?.text, fact.fact)
    }

    func testCloudPayloadExcludesProfileMetadataAndHistory() throws {
        let context = try MeetingResponses.context("How?", facts: [fact])
        XCTAssertFalse(context.contains(fact.origin))
        XCTAssertFalse(context.contains(fact.question))
        XCTAssertFalse(context.contains(fact.id.uuidString))
        XCTAssertTrue(context.contains(fact.fact))
        let request = try MeetingResponses.request(model: "demo", text: context, token: "synthetic-test")
        XCTAssertEqual(request.url?.host, "api.openai.com")
        let data = try XCTUnwrap(request.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertNil(body["audio"])
        XCTAssertNil(body["tools"])
        XCTAssertNil(body["previous_response_id"])
    }

    func testSSEByteBoundariesPreserveEmptyLinesAndUTF8() throws {
        let samples = [
            ": heartbeat",
            "event: response.output_text.delta",
            #"data: {"type":"response.output_text.delta","delta":"IDEA|Check "}"#, "",
            #"data: {"type":"response.output_text.delta","delta":"the résumé."}"#, "",
            #"data: {"type":"response.completed","response":{"status":"completed","error":null}}"#, "", ""
        ]
        for ending in ["\n", "\r\n", "\r"] {
            var stream = MeetingStream()
            var updates: [String] = []
            for byte in samples.joined(separator: ending).utf8 where try stream.accept(byte: byte) {
                updates.append(stream.text)
            }
            XCTAssertTrue(stream.complete)
            XCTAssertEqual(stream.deltas, 2)
            XCTAssertEqual(updates, ["IDEA|Check ", "IDEA|Check the résumé."])
        }
    }

    func testStreamingFailuresKeepOnlyTheActionableStatusAndCategory() throws {
        let events: [(String, Int?, String)] = [
            (#"{"type":"error","code":"rate_limit_exceeded"}"#, 429, "failed"),
            (#"{"type":"error","error":{"type":"rate_limit_error"}}"#, 429, "failed"),
            (#"{"type":"error","status":400,"error":{"type":"authentication_error"}}"#, 401, "failed"),
            (#"{"type":"error","status":400,"status_code":403}"#, 403, "failed"),
            (#"{"type":"error","status":400,"code":"subscription_sharing_usage_limit_exceeded"}"#, 429, "failed"),
            (#"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit"}}}"#, 429, "failed"),
            (#"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#, 429, "failed"),
            (#"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_unavailable"}}}"#, 503, "failed"),
            (#"{"type":"response.failed","response":{"error":null},"error":{"code":"subscription_sharing_usage_unavailable"}}"#, 503, "failed"),
            (#"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_user_not_eligible"}}}"#, 403, "failed"),
            (#"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_invalid_user"}}}"#, 401, "failed"),
            (#"{"type":"error","error":{"code":"chatpass_v2_scope_not_authorized"}}"#, 403, "failed"),
            (#"{"type":"response.failed","response":{"status_code":503,"error":{"code":"private-value"}}}"#, 503, "failed"),
            (#"{"type":"response.failed","status_code":403}"#, 403, "failed"),
            (#"{"type":"error","status":401}"#, 401, "failed"),
            (#"{"type":"response.failed","response":{"error":{"code":"private-value"}}}"#, nil, "failed"),
            (#"{"type":"response.incomplete"}"#, nil, "incomplete"),
            (#"{"type":"response.completed","response":{"status":"completed","error":null}}"#, nil, "empty")
        ]
        for (event, status, reason) in events {
            var stream = MeetingStream()
            _ = try stream.accept("data: " + event)
            XCTAssertThrowsError(try stream.accept("")) { error in
                XCTAssertEqual((error as? MeetingFailure)?.httpStatus, status)
                let details = MeetingMetrics.safeDetails(error)
                XCTAssertEqual(details["response_issue"], reason)
                XCTAssertFalse(String(describing: details).contains("private-value"))
            }
            XCTAssertFalse(stream.complete)
        }
    }

    func testInterruptedOrFailedEventsCannotBeMarkedComplete() throws {
        let invalid = [
            #"data: {"type":"response.completed","response":{"status":"completed"}}"#,
            #"data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit"}}}"#,
            #"data: {"type":"error","code":"rate_limit"}"#,
            #"data: {"type":"response.incomplete"}"#,
            #"data: junk"#
        ]
        for line in invalid {
            var stream = MeetingStream()
            _ = try stream.accept(line)
            XCTAssertThrowsError(try stream.accept(""))
            XCTAssertFalse(stream.complete)
        }
        var stream = MeetingStream()
        XCTAssertThrowsError(try stream.accept(String(repeating: "x", count: 1_048_576)))
    }

    func testAuthorizationStateAndIdentityChecks() throws {
        let attempt = MeetingAuthorization.Attempt()
        let path = "/auth/callback"
        XCTAssertNotNil(attempt.parse("\(path)?state=\(attempt.state)&code=demo", path: path))
        XCTAssertNil(attempt.parse("\(path)?state=fake&code=demo", path: path))
        XCTAssertNil(attempt.parse("\(path)?state=\(attempt.state)&code=a&code=b", path: path))
        XCTAssertNil(attempt.parse("/other?state=\(attempt.state)&code=demo", path: path))
        let now = Date()
        var claims: [String: Any] = ["iss": "https://auth.openai.com", "aud": "desktop", "nonce": attempt.nonce,
                                     "sub": "sample", "exp": now.timeIntervalSince1970 + 60]
        XCTAssertEqual(try MeetingIdentity.validate(claims, client: "desktop", nonce: attempt.nonce, now: now).subject, "sample")
        XCTAssertThrowsError(try MeetingIdentity.validate(claims, client: "other", nonce: attempt.nonce, now: now))
        XCTAssertThrowsError(try MeetingIdentity.validate(claims, client: "desktop", nonce: "wrong", now: now))
        claims["exp"] = now.timeIntervalSince1970 - 1
        XCTAssertThrowsError(try MeetingIdentity.validate(claims, client: "desktop", nonce: attempt.nonce, now: now))
    }
}
