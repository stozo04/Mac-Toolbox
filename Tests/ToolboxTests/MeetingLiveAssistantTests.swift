import XCTest
@testable import Toolbox

/// Test both transports through the real meeting setup. No network, mic, or user data.
final class MeetingLiveAssistantTests: XCTestCase {
    private typealias Feed = (stream: MeetingFixture.Feed, continuation: MeetingFixture.Feed.Continuation)
    private let ready = #"{"type":"response.completed","response":{"id":"base","status":"completed"}}"#
    private let completed = #"{"type":"response.completed","response":{"id":"answer","status":"completed"}}"#
    private let declined = #"{"type":"error","status":429,"error":{"code":"rate_limit_exceeded"}}"#
    private let expired = #"{"type":"error","error":{"code":"previous_response_not_found"}}"#
    private let partial = #"{"type":"response.output_text.delta","delta":"D1|I listened to users and changed the workflow."}"#
    private let idea = #"{"type":"response.output_text.delta","delta":"IDEA|Start with the motivation and explain the outcome."}"#
    private let followUp = #"{"type":"response.output_text.delta","delta":"ASK|Who owns the launch decision?"}"#
    private let silent = #"{"type":"response.output_text.delta","delta":"SKIP|"}"#
    private let technicalQuestion = MeetingFixture.technicalQuestion
    private let retrievalAnswer = "Measure Recall@K against labeled queries. Check answer grounding separately."
    private let request = "Great. Tell me about improving a release checklist."
    private let sample = "I spent time observing users at work."
    private let group = MeetingContext(.interview, "Acorn")

    private typealias Channel = MeetingSocketFixture

    @MainActor private func model(_ channel: Channel, _ feed: Feed, resume: Feed? = nil, catalog: Data? = nil, stream: MeetingOpenAI.Services.Stream? = nil) async throws -> MeetingModel {
        let files = try meetingFiles()
        let fixture = MeetingPlanFixture()
        fixture.testModels = catalog
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        var services = fixture.services
        services.socket = { request in
            XCTAssertEqual(request.url?.absoluteString, "wss://api.openai.com/v1/responses")
            return channel.socket
        }
        services.stream = stream ?? { _, _, _ in
            XCTFail("Unexpected HTTP retry")
            throw MeetingFailure("Unexpected request")
        }
        let launches = Locked(0)
        let model = MeetingModel(files: files, planServices: services) { _, _, _, _, _, output in
            launches.update { $0 += 1 }
            return MeetingFixture(launches.value > 1 ? resume ?? feed : feed, output: output)
        }
        await model.open(registerQuit: false)
        try await waitUntil("connected to test service") { model.login == nil }
        model.library.settings.system = true
        model.selectContext(group)
        model.sources.save(.init(topic: "Observation", fact: sample + " I listened to users and changed the workflow. I listened and made the change.", origin: "Reviewed"))
        model.references.save(.init(title: "Match", question: request, text: "A canned response.", source: "Private", company: group.name))
        model.references.save(.init(title: "Another", question: request, text: "Not for this call.", source: "Private", company: "Birch"))
        return model
    }

    @MainActor private func start(_ model: MeetingModel, _ feed: Feed) async throws {
        model.beginSetup()
        model.chooseAssistant(true)
        XCTAssertTrue(model.canConfirmAssistant)
        model.confirmAssistant()
        feed.continuation.yield(.ready(MeetingMetrics.now - 2_000))
        try await waitUntil("approved context loaded") { model.coach.live?.status == .ready }
    }

    @MainActor private func end(_ model: MeetingModel) async throws {
        model.stop()
        try await waitUntil("saved transcript") { model.finished && model.library.saved }
    }

    private func say(_ text: String, _ offset: Double, to feed: Feed, microphone: Bool = false) {
        feed.continuation.yield(.text(.init(track: microphone ? .microphone : .system, text: text, final: true,
                                            offset: offset, speaker: microphone ? nil : 1)))
    }

    private func decision(_ channel: Channel, number: Int) throws -> String {
        let input = try XCTUnwrap(channel.payload(number)["input"] as? [[String: String]])
        let text = try XCTUnwrap(input.last?["content"])
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        return try XCTUnwrap(fields["utterance"] as? String)
    }

    @MainActor func testExplicitSilentCompletionKeepsTheNextQuestionOnTheSameConnection() async throws {
        let startMessage = #"{"type":"response.output_item.added","output_index":0,"item":{"type":"message","phase":"final_answer"}}"#
        let blank = #"{"type":"response.completed","response":{"id":"quiet","status":"completed","output":[{"type":"message","phase":"final_answer","content":[{"type":"output_text","text":""}]}]}}"#
        let channel = Channel([ready, startMessage, blank, idea, completed])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed)
        try await start(model, feed)
        say("The next step is a small pilot.", 1, to: feed, microphone: true)
        try await waitUntil("silent update settled") { model.performance.stats[.completion]?.count == 1 || !model.assistantOn }
        XCTAssertNil(model.coach.online)
        XCTAssertNil(model.coach.cue)
        XCTAssertEqual(model.performance.liveAnswers.timed, 0)
        guard model.assistantOn else {
            XCTFail("A completed blank decision ended the session")
            try await end(model)
            return
        }
        let followUp = "How would you explain the pilot?"
        say(followUp, 4, to: feed)
        try await waitUntil("next question answered") { model.coach.online?.pending == false }
        XCTAssertEqual(channel.outgoing.value.count, 3)
        XCTAssertEqual(try decision(channel, number: 2), followUp)
        XCTAssertNil(try channel.payload(2)["previous_response_id"])
        XCTAssertNil(model.assistantIssue)
        try await end(model)
    }

    @MainActor func testSame69WordsOnSilenceBeforeLimitAndWithoutALaterFinal() async throws {
        let reply = #"{"type":"response.output_text.delta","delta":"IDEA|\#(retrievalAnswer)"}"#
        let channel = Channel([ready, reply, completed, reply, completed, reply, completed])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed)
        try await start(model, feed)
        for (index, duration) in [20.0, 23.98, 24.0].enumerated() {
            let offset = Double(1 + index * 30)
            let cut = duration == 24
            let quiet = cut ? 0 : 600
            let end = offset + duration - Double(quiet) / 1_000
            feed.continuation.yield(.text(.init(track: .system, text: technicalQuestion, final: true, offset: offset, speaker: 1,
                                                forced: cut, quietMS: quiet, endOffset: end)))
            try await waitUntil("one complete answer at \(duration) seconds") {
                model.coach.pin?.offset == offset && model.coach.online?.pending == false
            }
            XCTAssertEqual(channel.outgoing.value.count, index + 2)
            XCTAssertEqual(try decision(channel, number: index + 1), technicalQuestion)
            XCTAssertEqual(model.coach.online?.text, retrievalAnswer)
            XCTAssertEqual(model.coach.pin?.visible, true)
            XCTAssertEqual(model.performance.stats[.opening]?.count, index + 1)
        }
        XCTAssertEqual(model.library.record?.segments.map(\.text), Array(repeating: technicalQuestion, count: 3))
        XCTAssertEqual(model.library.record?.segments.map(\.speaker), [1, 1, 1])
        XCTAssertEqual(model.library.record?.segments.map(\.offset), [1, 31, 61])
        try await end(model)
    }

    @MainActor func testDirectedQuestionBypassesBusySocketAndTheNextTurnReusesIt() async throws {
        let release = Locked(false)
        let channel = Channel([ready, silent, completed, idea, completed]) { [silent] message in
            if message == silent { try await waitUntil("let superseded socket drain") { release.value } }
        }
        let sent = Locked([String]())
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed) { request, _, update in
            let body = try XCTUnwrap(request.httpBody)
            let json = try XCTUnwrap(String(data: body, encoding: .utf8))
            sent.update { $0.append(json) }
            await update("IDEA|Check labeled queries first.")
            return .init(deltas: 1)
        }
        try await start(model, feed)
        say("The agenda is open.", 1, to: feed, microphone: true)
        try await waitUntil("background socket occupied") { channel.outgoing.value.count == 2 }
        say("How would you evaluate retrieval?", 5, to: feed)
        try await waitUntil("independent HTTP opening") { model.coach.online?.text == "Check labeled queries first." }
        let body = try XCTUnwrap(sent.value.first)
        XCTAssertTrue(body.contains(sample))
        XCTAssertTrue(body.contains("The agenda is open."))
        XCTAssertFalse(body.contains("previous_response_id"))
        XCTAssertEqual(channel.closed.value, 0)
        release.set(true)
        try await waitUntil("superseded response drained") { channel.remaining == 2 }
        say("Why that approach?", 10, to: feed)
        try await waitUntil("next answer used the warm socket") { model.coach.pin?.offset == 10 }
        XCTAssertEqual(sent.value.count, 1)
        XCTAssertEqual(try decision(channel, number: 2), "Why that approach?")
        XCTAssertNil(try channel.payload(2)["previous_response_id"])
        XCTAssertFalse(try channel.outgoing.value.element(at: 2).contains("Check labeled queries first."))
        XCTAssertEqual(channel.closed.value, 0)
        try await end(model)
    }

    @MainActor func testForcedCutKeepsComplete69WordQuestionBeforeYeah() async throws {
        let question = technicalQuestion
        XCTAssertEqual(question.split(separator: " ").count, 69)
        let answer = retrievalAnswer
        let reply = #"{"type":"response.output_text.delta","delta":"IDEA|\#(answer)"}"#
        let channel = Channel([ready, reply, completed])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed)
        try await start(model, feed)
        feed.continuation.yield(.text(.init(track: .system, text: question, final: true, offset: 1, speaker: 1,
                                             forced: true, quietMS: 340, endOffset: 24.66)))
        say("Yeah.", 26, to: feed)
        try await waitUntil("both original segments") { model.library.record?.segments.count == 2 }
        try await pause(for: .milliseconds(800), because: "A missed cut or a second reply can only be ruled out after the quiet boundary.")
        XCTAssertEqual(model.library.record?.segments.map(\.text), [question, "Yeah."])
        XCTAssertEqual(model.library.record?.segments.map(\.speaker), [1, 1])
        XCTAssertEqual(channel.outgoing.value.count - 1, 1, "One guidance request after preparation")
        XCTAssertEqual(try decision(channel, number: 1), question)
        XCTAssertEqual(model.coach.pin?.question, question)
        XCTAssertEqual(model.coach.pin?.visible, true)
        XCTAssertEqual(model.coach.online?.text, answer)
        XCTAssertEqual(model.performance.stats[.opening]?.count ?? 0, 1)
        try await end(model)
    }

    @MainActor func testOneWarmupReusesTheSocketWithRecentSpeechAndNoGeneratedAnswer() async throws {
        let channel = Channel([ready, silent, completed, partial, completed, silent, completed, idea, completed, followUp, completed])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed)
        model.beginSetup()
        model.chooseAssistant(true)
        XCTAssertTrue(model.shareSources)
        XCTAssertEqual(model.review.count, 2)
        XCTAssertTrue(channel.outgoing.value.isEmpty)
        model.confirmAssistant()
        XCTAssertTrue(channel.outgoing.value.isEmpty)
        feed.continuation.yield(.ready(MeetingMetrics.now - 2_000))
        try await waitUntil("scope confirmed") { model.coach.live?.status == .ready }
        let warm = try channel.payload(0)
        XCTAssertEqual(warm["type"] as? String, "response.create")
        XCTAssertEqual(warm["generate"] as? Bool, false)
        XCTAssertNil(warm["previous_response_id"])
        XCTAssertNil(warm["stream_id"])
        XCTAssertNil(warm["stream"])
        XCTAssertNil(warm["reasoning"])
        let messagesAtStart = try XCTUnwrap(warm["input"] as? [[String: String]])
        XCTAssertEqual(messagesAtStart.compactMap { $0["role"] }, ["developer", "user"])
        XCTAssertEqual(messagesAtStart.first?["content"], MeetingLiveInput.directions)
        let prefix = try XCTUnwrap(channel.outgoing.value.first)
        XCTAssertTrue(prefix.contains(sample))
        XCTAssertTrue(prefix.contains("A canned response."))
        XCTAssertFalse(prefix.contains("Not for this call."))
        for (n, text) in ["Hey Riley. What's up?", "Doing well. How are you doing?", "Yeah.", "Uh-huh.", "Of course.",
                          "Ready for round two. Wanna jump back in as moderator?"].enumerated() {
            say(text, Double(n + 1), to: feed)
        }
        try await waitUntil("an ordinary statement can be skipped by the model") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertNil(model.coach.pin)
        XCTAssertTrue(try XCTUnwrap(channel.outgoing.value.last).contains("Of course."))
        say(request, 9, to: feed)
        try await waitUntil("live draft from the model") { model.coach.online?.pending == false }
        XCTAssertNil(model.coach.local)
        XCTAssertNil(model.coach.reference)
        XCTAssertTrue(model.coach.pin?.visible == true)
        XCTAssertEqual(model.coach.online?.text, "I listened to users and changed the workflow.")
        XCTAssertEqual(channel.outgoing.value.count, 3)
        say("I redesigned the screens.", 12, to: feed, microphone: true)
        try await waitUntil("microphone considered without overwriting the pin") { model.performance.stats[.completion]?.count == 3 }
        XCTAssertEqual(model.coach.online?.text, "I listened to users and changed the workflow.")
        say("What was the outcome?", 17, to: feed)
        try await waitUntil("unpracticed follow-up") { model.performance.stats[.completion]?.count == 4 && model.coach.online?.pending == false }
        let next = try channel.outgoing.value.element(at: 4)
        XCTAssertTrue(next.contains("redesigned the screens"))
        XCTAssertTrue(next.contains("release checklist"))
        let messages = try XCTUnwrap(channel.payload(4)["input"] as? [[String: String]])
        XCTAssertFalse(try XCTUnwrap(messages.last?["content"]).contains("listened to users"), "AI suggestions must never masquerade as speech")
        say("Any questions for us?", 21, to: feed)
        try await waitUntil("a question to ask") { model.coach.cue?.text == "Who owns the launch decision?" }
        XCTAssertEqual(model.performance.stats[.liveFirstDelta]?.count, 2)
        XCTAssertEqual(model.performance.stats[.liveAfterDelta]?.count, 2)
        for index in 1...5 {
            let frame = try channel.payload(index)
            let encoded = try channel.outgoing.value.element(at: index)
            XCTAssertEqual(frame["previous_response_id"] as? String, index == 1 ? "base" : nil)
            XCTAssertNil(frame["stream_id"])
            XCTAssertEqual(frame["store"] as? Bool, false)
            XCTAssertNil(frame["generate"])
            XCTAssertEqual(encoded.contains(sample), index != 1)
            XCTAssertFalse(encoded.contains("What's up"))
        }
        XCTAssertEqual(channel.outgoing.value.count, 6)
        try await end(model)
        XCTAssertGreaterThan(channel.closed.value, 0)
        XCTAssertTrue(model.library.record?.segments.contains { $0.text.contains("What's up") } == true)
        XCTAssertFalse(model.library.record?.segments.contains { $0.text.contains("launch decision") } == true)
    }

    @MainActor func testTranscriptOnlyAndTurningOffNeverSendBeforeFreshConsent() async throws {
        let channel = Channel([ready, ready])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed)
        model.beginSetup()
        model.chooseAssistant(false)
        XCTAssertEqual(model.sheet, .transcriptOnly)
        XCTAssertTrue(model.review.items.isEmpty)
        model.startTranscript()
        feed.continuation.yield(.ready(MeetingMetrics.now - 12_000))
        try await waitUntil("started on device") { model.phase == .live }
        say("Can you repeat the private detail?", 2, to: feed)
        try await waitUntil("captured on device") { model.library.record?.segments.isEmpty == false }
        XCTAssertFalse(model.assistantOn)
        model.setAssistant(true)
        XCTAssertEqual(model.sheet, .consent)
        XCTAssertTrue(channel.outgoing.value.isEmpty)
        model.offerSources(group)
        model.shareSources = false
        model.confirmAssistant()
        try await waitUntil("enabled without sources") { model.coach.live?.status == .ready }
        XCTAssertFalse(try XCTUnwrap(channel.outgoing.value.first).contains(sample))
        let session = try XCTUnwrap(model.coach.live)
        model.setAssistant(false)
        XCTAssertEqual(session.status, .closed)
        XCTAssertFalse(model.assistantOn)
        model.setAssistant(true)
        model.offerSources(group)
        XCTAssertEqual(channel.outgoing.value.count, 1)
        XCTAssertTrue(model.shareSources)
        model.confirmAssistant()
        try await waitUntil("fresh approval prepared") { model.coach.live?.status == .ready }
        XCTAssertTrue(try XCTUnwrap(channel.outgoing.value.last).contains(sample))
        XCTAssertFalse(try XCTUnwrap(channel.outgoing.value.last).contains("private detail"))
        try await end(model)
    }

    @MainActor func testApprovalLocksTheGroupAndUnsentSelectionIsDiscardedOnCancel() async throws {
        let channel = Channel([ready])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed)
        model.beginSetup()
        model.chooseAssistant(true)
        model.review.select(try XCTUnwrap(model.review.items.first), false)
        model.sheet = nil
        XCTAssertTrue(model.review.items.isEmpty)
        XCTAssertTrue(channel.outgoing.value.isEmpty)
        try await start(model, feed)
        XCTAssertTrue(model.groupLocked)
        model.setAssistant(false)
        model.setAssistant(true)
        model.offerSources(.init(.interview, "Birch"))
        XCTAssertEqual(model.review.group, group)
        model.sheet = nil
        try await end(model)
        XCTAssertEqual(channel.outgoing.value.count, 1)
    }

    @MainActor func testApprovedEffortFollowsWarmupSocketAndHTTPRecoveryAndStaysFixedDuringCapture() async throws {
        let channel = Channel([ready, expired])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        var bodies = [Data]()
        let model = try await model(channel, feed, catalog: MeetingPlanFixture.effortCatalog) { request, _, update in
            bodies.append(try XCTUnwrap(request.httpBody))
            await update("D1|I listened and made the change.")
            return .init(deltas: 1, processing: .standard)
        }
        model.beginSetup()
        model.chooseAssistant(true)
        XCTAssertTrue(model.canConfirmAssistant)
        model.selectLiveEffort(.xhigh)
        XCTAssertFalse(model.canConfirmAssistant)
        model.confirmAssistant()
        XCTAssertFalse(model.running)
        XCTAssertTrue(channel.outgoing.value.isEmpty)
        model.sheet = nil
        model.beginSetup()
        model.chooseAssistant(true)
        XCTAssertTrue(model.canConfirmAssistant)
        model.selectFastMode(true)
        XCTAssertFalse(model.canConfirmAssistant)
        model.sheet = nil
        try await start(model, feed)
        model.selectLiveEffort(.low)
        model.selectFastMode(false)
        XCTAssertEqual(model.plan.liveTier, .priority)
        model.selectChatModel("gpt-6-luna")
        XCTAssertEqual(model.plan.liveEffort, .xhigh)
        XCTAssertEqual(model.plan.selected, "gpt-6.3-astra")
        say(request, 2, to: feed)
        try await waitUntil("fallback reply") { model.coach.online?.pending == false }
        XCTAssertEqual(channel.outgoing.value.count, 2)
        XCTAssertEqual(bodies.count, 1)
        for data in channel.outgoing.value.map({ Data($0.utf8) }) + bodies {
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(body["model"] as? String, "gpt-6.3-astra")
            XCTAssertEqual(body["reasoning"] as? [String: String], ["effort": "xhigh"])
            if body["generate"] as? Bool == false { XCTAssertNil(body["service_tier"]) }
            else { XCTAssertEqual(body["service_tier"] as? String, "priority") }
        }
        XCTAssertEqual(model.performance.processing.requested, 1)
        XCTAssertEqual(model.performance.processing.standard, 1)
        XCTAssertEqual(model.performance.processing.fast, 0)
        try await end(model)
    }

    @MainActor func testNoHTTPRetryAfterARejectedSocketHandshake() async throws {
        for error: Error in [MeetingFailure("Plan unavailable", httpStatus: 429), URLError(.userAuthenticationRequired)] {
            let channel = Channel([ready]) { _ in throw error }
            let feed = MeetingFixture.Feed.makeStream()
            defer { feed.continuation.finish() }
            let model = try await model(channel, feed)
            model.beginSetup()
            model.chooseAssistant(true)
            model.confirmAssistant()
            feed.continuation.yield(.ready(MeetingMetrics.now - 2_000))
            try await waitUntil("sharing stopped after a rejected handshake") { model.assistantIssue != nil && !model.assistantOn }
            XCTAssertEqual(channel.outgoing.value.count, 1)
            XCTAssertEqual(model.phase, .live)
            try await end(model)
        }
    }

    @MainActor func testExpiredParentFallsBackOnceWithFullApprovedInput() async throws {
        let channel = Channel([ready, expired])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        var attempts = [URLRequest]()
        let model = try await model(channel, feed) { request, _, update in
            attempts.append(request)
            await update("D1|I listened and made the change.")
            return .init(deltas: 1)
        }
        try await start(model, feed)
        say(request, 2, to: feed)
        try await waitUntil("HTTP recovery") { model.coach.online?.pending == false }
        XCTAssertEqual(attempts.count, 1)
        let data = try XCTUnwrap(attempts.first?.httpBody)
        let input = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(input.contains(sample))
        XCTAssertTrue(input.contains("release checklist"))
        XCTAssertFalse(input.contains("Not for this call."))
        XCTAssertFalse(input.contains("previous_response_id"))
        XCTAssertTrue(model.assistantOn)
        try await end(model)
    }

    @MainActor func testUsageFailureAndPartialAnswersNeverRetryOrClaimReadiness() async throws {
        for messages in [[declined], [ready, declined], [ready, partial]] {
            let channel = Channel(messages)
            let feed = MeetingFixture.Feed.makeStream()
            defer { feed.continuation.finish() }
            let model = try await model(channel, feed)
            model.beginSetup()
            model.chooseAssistant(true)
            model.confirmAssistant()
            feed.continuation.yield(.ready(MeetingMetrics.now - 2_000))
            if messages.count == 2 {
                try await waitUntil("ready before failure") { model.coach.live?.status == .ready }
                say(request, 3, to: feed)
            }
            try await waitUntil("stopped sharing") { model.assistantIssue != nil && !model.assistantOn }
            XCTAssertFalse(model.coach.automatic)
            XCTAssertNil(model.coach.live)
            XCTAssertNil(model.coach.pin)
            XCTAssertEqual(model.phase, .live)
            XCTAssertEqual(channel.outgoing.value.count, messages.count)
            XCTAssertNil(model.performance.stats[.liveFirstDelta])
            XCTAssertNil(model.performance.stats[.liveAfterDelta])
            try await end(model)
        }
    }

    @MainActor func testSpecificOpenDecisionCanOfferAQuestionAndResolvedDecisionCanStayQuiet() async throws {
        let skip = #"{"type":"response.output_text.delta","delta":"SKIP|"}"#
        let channel = Channel([ready, skip, completed, skip, completed, followUp, completed])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed)
        try await start(model, feed)
        say("We still need an owner for the deployment.", 2, to: feed)
        try await waitUntil("no card needed") { model.performance.stats[.completion]?.count == 1 && model.coach.pin == nil }
        say("No one owns this either.", 12, to: feed)
        try await waitUntil("a second statement does not need a timer") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertNil(model.coach.cue)
        say("There is no decision yet on the launch.", 55, to: feed)
        try await waitUntil("follow up on the unresolved decision") { model.coach.cue?.text == "Who owns the launch decision?" }
        XCTAssertEqual(channel.outgoing.value.count, 4)
        XCTAssertNil(model.coach.reference)
        try await end(model)
    }

    @MainActor func testPanelDoesNotSilenceTheQuestionAndStillRespectsOtherGuestsAndNamePreference() async throws {
        let channel = Channel([ready, partial, completed, idea, completed])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed)
        model.library.settings.name = "Robin"
        model.invite = .init(id: "panel", title: "Acorn Interview", start: .now, end: .now.addingTimeInterval(600), guests: ["Kai Park", "Ana Fox"])
        try await start(model, feed)
        let prompt = MeetingTurn(text: "Morgan, can you handle that?", final: true, offset: 1, sequence: 3, track: .system)
        model.coach.autoSuggest(prompt, name: "Robin", invite: nil, profile: [], speechEnd: nil, started: model.coach.enabledAt,
                                speakerNames: ["speaker-1": "Morgan"])
        XCTAssertNil(model.coach.pin, "A corrected speaker name also counts on ad hoc calls")
        say("Kai, can you explain the plan?", 2, to: feed)
        say("How would you make that decision, Ana?", 4, to: feed)
        say("What would you decide on next Ana", 6, to: feed)
        say("What should the team do now, Kai Park?", 8, to: feed)
        say(request, 10, to: feed)
        try await waitUntil("panel question despite no name") { model.coach.online?.pending == false }
        XCTAssertEqual(channel.outgoing.value.count, 2)
        let first = try channel.outgoing.value.element(at: 1)
        XCTAssertTrue(first.contains("release checklist"))
        XCTAssertFalse(first.contains("Kai"))
        XCTAssertFalse(first.contains("Ana"))
        model.library.settings.requireName = true
        say("What's the next step?", 15, to: feed)
        say("What do you think of the tradeoff Robin", 24, to: feed)
        try await waitUntil("direct address") { channel.outgoing.value.count >= 3 && model.coach.online?.pending == false }
        let messages = try XCTUnwrap(channel.payload(2)["input"] as? [[String: String]])
        XCTAssertEqual(messages.first, ["role": "developer", "content": MeetingLiveInput.directions])
        let second = messages.dropFirst().compactMap { $0["content"] }.joined()
        XCTAssertTrue(second.contains("tradeoff"))
        XCTAssertFalse(second.contains("next step"))
        try await end(model)
    }

    @MainActor func testOnlyTheListenerQuestionTriggersGuidanceAcrossHandoffs() async throws {
        let channel = Channel([ready, idea, completed, partial, completed])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed)
        try await start(model, feed)
        say("Would anyone else like to answer?", 4, to: feed)
        say("Can you now let someone else please reply?", 6, to: feed)
        say("What do you think? If anyone else wants to answer?", 8, to: feed)
        let prompt = "Did you ever ask someone else for advice?"
        say(prompt, 12, to: feed)
        try await waitUntil("guidance for a question about someone else") { model.coach.online?.pending == false }
        XCTAssertEqual(channel.outgoing.value.count, 2, "One warm-up and one request")
        XCTAssertEqual(model.coach.pin?.question, prompt)
        XCTAssertEqual(model.coach.online?.text, "Start with the motivation and explain the outcome.")
        let continued = "Can you describe a disagreement? Where the other person turned out to be right?"
        say(continued, 18, to: feed)
        try await waitUntil("both parts of the next prompt") { model.coach.online?.text == "I listened to users and changed the workflow." }
        XCTAssertEqual(model.coach.pin?.question, continued)
        XCTAssertEqual(channel.outgoing.value.count, 3)
        let frame = try channel.payload(2)
        let input = try XCTUnwrap(frame["input"] as? [[String: String]])
        let content = try XCTUnwrap(input.last?["content"])
        let turn = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
        let question = try XCTUnwrap(turn["utterance"] as? String)
        XCTAssertTrue(question.contains("describe a disagreement? Where the other person turned out to be right?"))
        try await end(model)
        XCTAssertEqual(model.library.record?.segments.count, 5)
    }

    @MainActor func testSpeechDuringTheQuestionDoesNotReleaseTheAnswer() async throws {
        let channel = Channel([ready, silent, completed, idea, completed, silent, completed,
                               silent, completed, silent, completed, silent, completed])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed)
        model.beginSetup()
        model.chooseAssistant(true)
        model.confirmAssistant()
        let start = MeetingMetrics.now
        feed.continuation.yield(.ready(start))
        try await waitUntil("live test connection") { model.coach.live?.status == .ready }
        feed.continuation.yield(.text(.init(track: .microphone, text: "I see the screen now.", final: true, offset: 4, speechEnd: start + 6_000)))
        try await waitUntil("first microphone check") { model.performance.stats[.completion]?.count == 1 }
        feed.continuation.yield(.text(.init(track: .system, text: request, final: true, offset: 1, speechEnd: start + 13_000)))
        try await waitUntil("first answer") { model.coach.online?.pending == false }
        XCTAssertEqual(model.coach.pin?.replyWords, 0)
        feed.continuation.yield(.text(.init(track: .microphone, text: "I found my headphones now.", final: true, offset: 7, speechEnd: start + 11_000)))
        try await waitUntil("delayed microphone check") { model.performance.stats[.completion]?.count == 3 }
        say("Let me give you a moment to think.", 15, to: feed)
        try await waitUntil("the caller continued") { model.performance.stats[.completion]?.count == 4 }
        XCTAssertEqual(model.coach.pin?.visible, true)
        XCTAssertEqual(model.coach.pin?.replyWords, 0)
        say("I added a step to verify the release.", 17, to: feed, microphone: true)
        try await waitUntil("actual reply considered") { model.performance.stats[.completion]?.count == 5 }
        say("Thanks for sharing.", 21, to: feed)
        try await waitUntil("real handoff") { model.performance.stats[.completion]?.count == 6 }
        XCTAssertEqual(model.coach.pin?.visible, false)
        XCTAssertEqual(channel.outgoing.value.count, 7, "Preparation and six different turns")
        XCTAssertEqual(model.performance.stats[.opening]?.count, 1)
        XCTAssertNil(model.coach.cue)
        try await end(model)
    }

    @MainActor func testPauseClosesTheSessionAndResumeReusesOnlyTheConfirmedText() async throws {
        let channel = Channel([ready, silent, completed, ready, idea, completed])
        let first = MeetingFixture.Feed.makeStream()
        let second = MeetingFixture.Feed.makeStream()
        defer { first.continuation.finish(); second.continuation.finish() }
        let model = try await model(channel, first, resume: second)
        try await start(model, first)
        say("An observation before the break.", 1, to: first, microphone: true)
        try await waitUntil("mic words received") { model.performance.stats[.completion]?.count == 1 }
        let arriving = MeetingTurn(text: "What do you think?", final: true, offset: 5, sequence: 3, track: .system)
        model.coach.autoSuggest(arriving, name: "", invite: nil, profile: [], speechEnd: nil, started: model.coach.enabledAt)
        XCTAssertNil(model.coach.pin, "An undecided check must not flash a pin")
        XCTAssertNil(model.coach.online)
        model.pause()
        XCTAssertNil(model.coach.pin, "An interrupted request must not leave an invisible pin blocking the next suggestion")
        try await waitUntil("paused") { model.phase == .paused && model.library.saved }
        XCTAssertEqual(model.coach.live?.status, .paused)
        XCTAssertGreaterThan(channel.closed.value, 0)
        XCTAssertEqual(channel.outgoing.value.count, 2, "Only the preparation and the microphone turn before pausing")
        model.resume()
        second.continuation.yield(.ready(MeetingMetrics.now - 1_000))
        try await waitUntil("same approval prepared after resume") { model.coach.live?.status == .ready }
        XCTAssertEqual(channel.outgoing.value.count, 3)
        XCTAssertEqual(channel.outgoing.value.first, channel.outgoing.value.last)
        say("What alternatives would you consider?", 2, to: second)
        try await waitUntil("guide after resume") { model.coach.online?.pending == false }
        XCTAssertFalse(try XCTUnwrap(channel.outgoing.value.last).contains("before the break"))
        try await end(model)
        XCTAssertEqual(model.library.record?.segments.count, 2)
    }

    @MainActor func testUnapprovedChangeAndFailedPreparationCannotLeakToTheNextAttempt() async throws {
        let channel = Channel([])
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed) { _, _, update in
            await update("INVALID")
            return .init(deltas: 1)
        }
        model.beginSetup()
        model.chooseAssistant(true)
        XCTAssertTrue(model.canConfirmAssistant)
        model.references.save(.init(title: "Later", question: "Why?", text: "New private material", source: "Private"))
        XCTAssertFalse(model.canConfirmAssistant)
        model.confirmAssistant()
        XCTAssertFalse(model.running)
        XCTAssertTrue(channel.outgoing.value.isEmpty)
        model.sheet = nil
        model.beginSetup()
        model.chooseAssistant(true)
        model.shareSources = false
        model.confirmAssistant()
        feed.continuation.yield(.ready(MeetingMetrics.now - 2_000))
        try await waitUntil("invalid receipt revoked approval") { model.assistantIssue != nil }
        XCTAssertNil(model.coach.live)
        XCTAssertFalse(model.assistantOn)
        XCTAssertFalse(try XCTUnwrap(channel.outgoing.value.first).contains("private material"))
        try await end(model)
    }

}

// Live-only controls and provisional requests.
extension MeetingLiveAssistantTests {
    func testLiveEffortIsScopedAndClarificationCannotAssertFacts() throws {
        let warmup = MeetingLiveInput(model: "gpt-6.3-astra", prefix: "{}", parent: nil, turn: nil, effort: .low)
        for socket in [false, true] {
            let quick = MeetingLiveInput(model: "gpt-6-luna", prefix: "{}", parent: "base", turn: "question", effort: .off)
            XCTAssertTrue(try quick.payload(socket: socket).contains(#""reasoning":{"effort":"none"}"#))
            let payload = try warmup.payload(socket: socket)
            XCTAssertTrue(payload.contains(#""reasoning":{"effort":"low"}"#))
            XCTAssertFalse(payload.contains("service_tier"))
        }
        for invalid in ["ASK|This is already true.", "ASK|Who won? Who lost?", "ASK|Can we claim 50%?", "D1|Who owns this?", "SKIP|"] {
            XCTAssertNil(MeetingResponses.clarification(invalid))
        }
        XCTAssertNotNil(MeetingResponses.clarification("ASK|Who owns this?"))
    }
}

extension MeetingLiveAssistantTests {
    @MainActor func testRoughCallerPrefixLeavesThePreparedSocketForTheFullQuestion() async throws {
        let channel = Channel([ready, idea, completed])
        let sent = Locked([String]())
        let released = Locked(false)
        let feed = MeetingFixture.Feed.makeStream()
        defer {
            released.set(true)
            feed.continuation.finish()
        }
        let model = try await model(channel, feed) { request, _, update in
            let body = try XCTUnwrap(request.httpBody)
            let json = try XCTUnwrap(String(data: body, encoding: .utf8))
            sent.update { $0.append(json) }
            try await waitUntil("release superseded prefix") { released.value }
            await update("IDEA|Use a separate test.")
            return .init(deltas: 1)
        }
        try await start(model, feed)
        let prefix = "How would you explain the trial to a"
        let question = prefix + " new teammate?"
        func draft(_ text: String, preview: Bool = false) {
            feed.continuation.yield(.text(.init(track: .system, text: text, final: false, offset: 1, speaker: 1, preview: preview)))
        }
        draft(prefix)
        draft(prefix + " new")
        try await waitUntil("first stable prefix") { !sent.value.isEmpty || channel.outgoing.value.count > 1 }
        XCTAssertEqual(sent.value.count, 1)
        XCTAssertEqual(channel.outgoing.value.count, 1)
        XCTAssertNil(model.coach.online)
        let body = try XCTUnwrap(sent.value.first)
        XCTAssertTrue(body.contains(prefix))
        XCTAssertTrue(body.contains(sample))
        XCTAssertFalse(body.contains("previous_response_id"))
        draft(question, preview: true)
        try await waitUntil("complete preview over socket") { channel.outgoing.value.count == 2 }
        XCTAssertNil(model.coach.online)
        say(question, 1, to: feed)
        try await waitUntil("confirmed full answer") { model.coach.online?.text == "Start with the motivation and explain the outcome." }
        released.set(true)
        XCTAssertEqual(try decision(channel, number: 1), question)
        XCTAssertEqual(try channel.payload(1)["previous_response_id"] as? String, "base")
        XCTAssertEqual(channel.closed.value, 0)
        XCTAssertEqual(sent.value.count, 1)
        try await end(model)
    }

    @MainActor func testLostHTTPPrefixLeavesFullQuestionOnHealthySocket() async throws {
        let channel = Channel([ready, idea, completed])
        let sent = Locked(0)
        let feed = MeetingFixture.Feed.makeStream()
        defer { feed.continuation.finish() }
        let model = try await model(channel, feed) { _, _, _ in
            sent.update { $0 += 1 }
            throw URLError(.networkConnectionLost)
        }
        try await start(model, feed)
        let prefix = "How would you explain the trial to a"
        for draft in [prefix, prefix + " new"] {
            feed.continuation.yield(.text(.init(track: .system, text: draft, final: false, offset: 1, speaker: 1)))
        }
        try await waitUntil("rough prefix failed") { model.performance.lostPreviews == 1 || model.coach.live == nil }
        let live = try XCTUnwrap(model.coach.live)
        XCTAssertEqual(live.status, .ready)
        let question = prefix + " new teammate?"
        say(question, 1, to: feed)
        try await waitUntil("new wording reached the socket") { model.coach.online?.pending == false }
        XCTAssertEqual(try decision(channel, number: 1), question)
        XCTAssertEqual(channel.closed.value, 0)
        XCTAssertEqual(sent.value, 1)
        try await end(model)
    }

    @MainActor func testRateLimitOrPartialHTTPPrefixStillPausesSharingWithoutReplay() async throws {
        for status in [401, 429, 0] {
            let channel = Channel([ready])
            let sent = Locked(0)
            let feed = MeetingFixture.Feed.makeStream()
            defer { feed.continuation.finish() }
            let model = try await model(channel, feed) { _, _, update in
                sent.update { $0 += 1 }
                if status > 0 { throw MeetingFailure("Unavailable", httpStatus: status) }
                await update("IDEA|Try")
                throw URLError(.networkConnectionLost)
            }
            try await start(model, feed)
            let prefix = "How would you explain the trial to a"
            for draft in [prefix, prefix + " new"] {
                feed.continuation.yield(.text(.init(track: .system, text: draft, final: false, offset: 1, speaker: 1)))
            }
            try await waitUntil("stop before another request") { model.assistantIssue != nil && !model.assistantOn }
            XCTAssertNil(model.coach.live)
            XCTAssertNil(model.coach.pin)
            XCTAssertEqual(model.performance.lostPreviews, 0)
            XCTAssertEqual(channel.outgoing.value.count, 1)
            XCTAssertEqual(sent.value, 1)
            try await end(model)
        }
    }
}
