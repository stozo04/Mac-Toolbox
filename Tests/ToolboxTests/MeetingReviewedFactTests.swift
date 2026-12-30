import XCTest
@testable import Toolbox

@MainActor
final class MeetingReviewedFactTests: MeetingCoachingTestCase {
    private let fact = "I designed the search pipeline. The platform team handled model serving."

    func testLiveRequestsOfferVerbatimSelectionOnBothTransports() throws {
        let input = MeetingLiveInput(model: "test", prefix: "approved", parent: nil, turn: "speech", effort: .max)
        for socket in [true, false] {
            let json = try input.payload(socket: socket)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            let messages = try XCTUnwrap(body["input"] as? [[String: String]])
            XCTAssertEqual(messages.compactMap { $0["role"] }, ["developer", "user", "user"])
            let instructions = try XCTUnwrap(messages.first?["content"])
            XCTAssertEqual(instructions, MeetingLiveInput.directions)
            XCTAssertEqual(messages.dropFirst().compactMap { $0["content"] }, ["approved", "speech"])
            XCTAssertTrue(instructions.contains("FACT|D1"))
            XCTAssertTrue(instructions.contains("QUOTE:D1|"))
            XCTAssertTrue(instructions.contains("SKIP|"))
            XCTAssertTrue(instructions.contains("QUERY|"))
            XCTAssertEqual((body["reasoning"] as? [String: String])?["effort"], "max")
        }
    }

    func testOnlyTheFirstSocketDecisionCanReuseTheReviewedContext() throws {
        let input = MeetingLiveInput(model: "test", prefix: "approved", parent: "base", turn: "untrusted utterance", effort: .low)
        for socket in [true, false] {
            let json = try input.payload(socket: socket)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            XCTAssertEqual(body["store"] as? Bool, false)
            XCTAssertEqual(body["previous_response_id"] as? String, socket ? "base" : nil)
            let messages = try XCTUnwrap(body["input"] as? [[String: String]])
            XCTAssertEqual(messages.compactMap { $0["role"] }, socket ? ["user"] : ["developer", "user", "user"])
            XCTAssertEqual(messages.compactMap { $0["content"] }, socket ? ["untrusted utterance"] : [MeetingLiveInput.directions, "approved", "untrusted utterance"])
            XCTAssertFalse(try XCTUnwrap(body["instructions"] as? String).contains("untrusted utterance"))
        }
    }

    func testQuestionCannotAssumeAnUnverifiedNamedApproval() {
        for tag in ["QUERY", "ASK"] {
            for question in ["Why did Riley approve the failed deployment?", "When did Riley Chen approve the failed deployment?"] {
                let text = tag + "|" + question
                XCTAssertNil(MeetingResponses.live(text, sources: [], complete: true), text)
                let unrelated = MeetingExcerpt(kind: .fact, label: "Role", text: "Riley Chen wrote the documentation.")
                XCTAssertNil(MeetingResponses.live(text, sources: [unrelated], complete: true), text)
                XCTAssertNil(MeetingResponses.clarification(text), text)
            }
            for question in ["Is access checked before serving results?", "Does the team measure recall?", "Who approves a rollback?"] {
                XCTAssertEqual(MeetingResponses.live(tag + "|" + question, sources: [], complete: true)?.value.text, question)
            }
        }
    }

    func testOnlyASolicitedQuestionBecomesAnAnswer() async throws {
        let question = "Which quality measure matters most at launch?"
        for tag in ["QUERY", "ASK"] {
            let value = tag + "|" + question
            let full = try XCTUnwrap(MeetingResponses.live(value, sources: [], complete: true))
            XCTAssertEqual(full.kind, tag == "QUERY" ? .answer : .ask)
            XCTAssertEqual(full.value.text, question)
            XCTAssertNil(MeetingResponses.live(value, sources: [], complete: false))
            let modal = "Must traffic stay within a single region?"
            XCTAssertEqual(MeetingResponses.live(tag + "|" + modal, sources: [], complete: true)?.value.text, modal)
            for rejected in ["I built this.", "Who won? Why?", "Did I lead the team?", "Was growth 40%?", "What|else?", "Where is it",
                             "Why did you falsify the scores?", "What caused your failure?", "Which of those results are yours?"] {
                XCTAssertNil(MeetingResponses.live(tag + "|" + rejected, sources: [], complete: true), rejected)
            }
        }
        let model = try await meeting()
        requests.respond = { _ in "QUERY|" + question }
        speak("Any questions for us?", at: 1)
        try await waitUntil("answered the caller") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertEqual(model.coach.online?.text, question)
        XCTAssertTrue(model.coach.pin?.visible == true)
        XCTAssertNil(model.coach.cue)
        requests.respond = { _ in "SKIP|" }
        speak("How do teams share feedback?", at: 4, mic: true)
        try await waitUntil("actual question heard") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertFalse(try XCTUnwrap(requests.sent.last).recent.contains { $0["text"] == question })
        XCTAssertFalse(model.library.record?.segments.contains { $0.text == question } == true)
    }

    func testStreamingLabelGuardAllowsOrdinaryAcronymsAndDoesNotDelayPlainText() {
        let start = "Check permission before reading a record"
        for words in [start, start + " through the API", start + " through the API.", start + " through the API gateway", start + " in SQL"] {
            XCTAssertEqual(MeetingResponses.live("IDEA|" + words, sources: [], complete: false)?.value.text, words)
        }
        let sentence = start + " through the API"
        XCTAssertEqual(MeetingResponses.live("IDEA|" + sentence, sources: [], complete: true)?.value.text, sentence)
        for label in ["SK", "IDEA", "ASK", "ANS", "ANSWER:D1", "CORRECT:IDEA", "RECALL:D1", "D", "D1,D", "D1,D2"] {
            let text = "IDEA|" + start + "." + label
            XCTAssertNil(MeetingResponses.live(text, sources: [], complete: false))
            XCTAssertNil(MeetingResponses.live(text + "|more", sources: [], complete: true))
        }
    }

    func testSingleGeneralAnswerSurvivesAnEmptyTerminatorOnlyOnCompletion() async throws {
        let text = "Check access on every request. Remove outdated results."
        let framed = "IDEA|" + text + "|"
        XCTAssertNil(MeetingResponses.live(framed, sources: [], complete: false))
        XCTAssertEqual(MeetingResponses.live(framed + "\n", sources: [], complete: true)?.value.text, text)
        let model = try await meeting()
        requests.stream = { _, update in
            await update("IDEA|" + text)
            await update(framed)
            return 2
        }
        speak(question, at: 2, end: 5)
        try await waitUntil("decision completed") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertEqual(model.coach.online?.text, text)
        XCTAssertEqual(model.coach.online?.pending, false)
        XCTAssertEqual(model.performance.liveAnswers.timed, 1)
        XCTAssertFalse(model.library.record?.segments.contains { $0.text == text } == true)
    }

    func testEmptyTerminatorCannotMaskAnotherDecisionOrBypassEvidence() {
        let text = "Check access before returning results."
        let sources = [MeetingExcerpt(kind: .fact, label: "Role", text: fact)]
        for raw in ["IDEA|" + text + "||", "IDEA|" + text + "|D1", "IDEA|" + text + "|FACT|D1", "IDEA|" + text + "SKIP|",
                    "IDEA|" + text + "\nKEEP|", "IDEA|I improved the service.|", "IDEA|Grew revenue by 50%.|", "IDEA|UNKNOWN|",
                    "FACT|D1|", "D1|" + fact + "|", "QUOTE:D1|I designed the|", "ASK|Who owns the result?|", "SKIP||"] {
            XCTAssertNil(MeetingResponses.live(raw, sources: sources, complete: true), raw)
        }
    }

    func testAnUnterminatedControlLabelCannotAppearOnCompletion() {
        let answer = "Use the same benchmark for both releases."
        let sources = [MeetingExcerpt(kind: .notes, label: "Review", text: answer)]
        for ending in ["SKIP", " KEEP", "\nRESOLVED", "IDEA", "ANSWER:D1", "CORRECT:IDEA", "D1,D2"] {
            for tag in ["IDEA|", "D1|"] {
                let raw = tag + answer + ending
                XCTAssertNil(MeetingResponses.live(raw, sources: sources, complete: false))
                XCTAssertNil(MeetingResponses.live(raw, sources: sources, complete: true), ending)
            }
        }
        for ending in [" API", " Verify the API", " Check the SKIP flag."] {
            let raw = "IDEA|" + answer + ending
            XCTAssertEqual(MeetingResponses.live(raw, sources: [], complete: true)?.value.text, answer + ending)
        }
    }

    func testDraftNeverShowsAnUnfinishedNumberOrDelaysEarlierWords() {
        let opening = "Reserve time for all the other steps"
        for part in ["1", "15", "15.", "15.8", "15.85", "-1"] {
            XCTAssertNil(MeetingResponses.live("IDEA|The " + part, sources: [], complete: false))
            let text = "IDEA|" + opening + " " + part
            XCTAssertEqual(MeetingResponses.live(text, sources: [], complete: false)?.value.text, opening)
        }
        XCTAssertNil(MeetingResponses.live("IDEA|The 15% reduction was from search.", sources: [], complete: true))
        let answer = "Allow 100 ms for queueing"
        XCTAssertEqual(MeetingResponses.live("IDEA|" + answer, sources: [], complete: false)?.value.text, answer)
        XCTAssertEqual(MeetingResponses.live("IDEA|Subtract 300 ", sources: [], complete: false)?.value.text, "Subtract 300")
        XCTAssertEqual(MeetingResponses.live("IDEA|Subtract 300", sources: [], complete: true)?.value.text, "Subtract 300")
    }

    func testOnlyACompleteSingleSelectionReturnsTheEntireReviewedFact() throws {
        let sources: [MeetingExcerpt] = [
            .init(kind: .fact, label: "Role", text: fact),
            .init(kind: .practice, label: "Practice", text: fact),
            .init(kind: .notes, label: "Notes", text: fact),
            .init(kind: .document, label: "File", text: fact),
            .init(kind: .conversation, label: "You", text: fact, speech: .init(segmentIDs: ["mic"], speaker: "You", offset: 0, user: true)),
            .init(kind: .summary, label: "Summary", text: fact),
            .init(kind: .transcript, label: "Transcript", text: fact)
        ]
        let selected = try XCTUnwrap(MeetingResponses.live("FACT|D1", sources: sources, complete: true))
        XCTAssertEqual(selected.value.text, fact)
        XCTAssertEqual(selected.kind, .answer)
        XCTAssertEqual(selected.source, "Role")
        XCTAssertTrue(selected.value.citedTurns.isEmpty)
        XCTAssertNil(MeetingResponses.live("FACT|D1", sources: [], complete: true))
        XCTAssertNil(MeetingResponses.live("FACT|D1", sources: sources, complete: false))
        for invalid in ["FACT|D0", "FACT|D2", "FACT|D3", "FACT|D4", "FACT|D5", "FACT|D6", "FACT|D7", "FACT|D8", "FACT|D01",
                        "FACT|D1,D2", "FACT|D1|extra", "FACT|D1\nI made up a result.", "FACT:D1|Role", "CORRECT:FACT|a claim|D1"] {
            XCTAssertNil(MeetingResponses.live(invalid, sources: sources, complete: true), invalid)
        }
    }

    func testNeverTruncateAQualificationToMakeAFactFit() {
        for value in [" ", "One.\nTwo.", "Two | claims", String(repeating: "a", count: 201),
                      String(repeating: "word ", count: 23) + "No savings measured."] {
            let source = MeetingExcerpt(kind: .fact, label: "Scope", text: value)
            XCTAssertNil(MeetingResponses.live("FACT|D1", sources: [source], complete: true))
        }
    }

    func testFactStaysOutOfTheConversationAndWaitsForTheConfirmedRecipient() async throws {
        let model = try await meeting { model in
            model.selectContext(.interview)
            model.sources.save(.init(topic: "Role", fact: self.fact, origin: "Test"))
        }
        let prompt = "What did each team work on?"
        requests.respond = { _ in "FACT|D1" }
        speak("The teams are ready to start.", at: 1, mic: true)
        try await waitUntil("microphone statement checked") { model.performance.stats[.completion]?.count == 1 }
        XCTAssertNil(model.coach.online)
        speak("What did", at: 7, draft: true)
        preview(prompt, at: 7)
        try await waitUntil("preview checked") { model.performance.stats[.completion]?.count == 2 }
        XCTAssertNil(model.coach.online)
        speak(prompt, at: 7)
        try await waitUntil("selection visible after confirmation") { model.coach.online?.text == self.fact }
        requests.respond = { _ in "SKIP|" }
        speak("Actually I worked on documentation.", at: 12, mic: true)
        try await waitUntil("real answer preserved") { model.performance.stats[.completion]?.count == 3 }
        speak("Was that the whole scope?", at: 18)
        try await waitUntil("follow-up heard") { model.performance.stats[.completion]?.count == 4 }
        let recent = try XCTUnwrap(requests.sent.last).recent.compactMap { $0["text"] }
        XCTAssertTrue(recent.contains("Actually I worked on documentation."))
        XCTAssertFalse(recent.contains(fact))
        XCTAssertFalse(model.library.record?.segments.contains { $0.text == fact } == true)
    }
}
