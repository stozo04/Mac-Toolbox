import XCTest
@testable import Toolbox

final class MeetingQuestionDetectionTests: XCTestCase {
    private func detect(_ text: String, group: Bool = false) -> MeetingQuestion.Route {
        MeetingQuestion.route(text, name: "Robin", others: ["Sam"], group: group, remote: true, overlap: false)
    }

    func testConversationalLeadInsAndUnpracticedWorkRequests() {
        for prompt in [
            "Great. Tell me about planning a library move.",
            "Thanks, could you describe a tricky migration?",
            "Perfect. Next question, how would you handle a rollback",
            "All right. What would you do differently?",
            "We need to ship by Friday. What's blocking the release?",
            "What changes if the queue fills up?", "Who owns our rollout?", "Any questions?",
            "And why?", "Why?", "How?", "Which database?", "Would a queue help?", "Ready for a retry plan?",
            "Walk us through the next milestone.", "How's your day going? Can you explain the tradeoff?",
            "I'm curious how you handled that.", "I’d love to hear about a difficult decision you made."
        ] {
            XCTAssertEqual(detect(prompt), .assistant, prompt)
        }
        XCTAssertEqual(detect("Robin, what did we agree on last week?", group: true), .assistant)
        XCTAssertEqual(detect("What did Sam decide?"), .assistant)
        XCTAssertEqual(detect("What have you heard from Sam?"), .assistant)
        XCTAssertEqual(detect("What do you suggest Robin", group: true), .assistant)
        XCTAssertEqual(detect("What do you suggest Sam"), .skip)
    }

    func testRequestsCanReferToAnotherPersonWithoutAddressingThem() {
        for text in [
            "Can you explain how you persuaded the other person to run the experiment?",
            "Tell me what happened. Did the other person agree?",
            "How did you decide what to pass to someone else?",
            "What would you do to help anyone else on the shift?",
            "Can you think of someone else who might take over?", "How would you ask someone else for a review?",
            "Robin, how did you handle the other person's request?"
        ] {
            XCTAssertEqual(detect(text), .assistant, text)
        }
        for text in [
            "Can the other person explain the rollout?", "Does anyone else want to explain the rollout?",
            "Did someone else offer to describe the process?",
            "Someone else, could you answer?", "Okay, anyone else, can you take this?",
            "The other person, tell me the plan.", "Anyone else want to explain what you saw?",
            "Sam, how did you convince the other person?",
            "Could someone else own the change?", "Would anyone else like to answer?",
            "This is for the other person. What did you hear?",
            "Can you pause? Let someone else explain the process."
        ] {
            XCTAssertEqual(detect(text), .skip, text)
        }
    }

    func testQuestionsAboutAnotherPersonAreNotInvitationsToSpeak() {
        for text in [
            "What did you do for someone else?",
            "Did you ever ask someone else for advice?",
            "How would you have the other person verify the change?",
            "What do you think is the other person’s main concern?",
            "What would you change if the decision is for someone else?",
            "How do you know whether this question is for someone else?",
            "In your view, why should anyone else care?",
            "Tell me about a time you let someone else lead.",
            "How did you decide who should ask the other person?",
            "Robin, what would you do for the other person?",
            "Would you give the same advice to someone else?",
            "Would you ask someone else for advice?",
            "Do you have someone else in mind?",
            "Tell me about a time you stepped back and let someone else lead.",
            "Can you describe a disagreement? Where the other person turned out to be right?",
            "How would you proceed? If someone else owns the release?",
            "what did you do for someone else on the team"
        ] {
            XCTAssertEqual(detect(text), .assistant, text)
        }
        for text in [
            "This one is for someone else. How did the migration go?",
            "Can you let someone else answer?",
            "Can you please ask someone else to respond?",
            "Can you pause and let someone else finish?",
            "can you pause let someone else answer",
            "Can you hear me? Could we ask someone else to respond?",
            "Can you pause? Could we ask someone else to respond?",
            "What do you think? Does anyone else have a comment?",
            "Could we ask the other person to respond?",
            "Let's have someone else walk us through it.",
            "Thank you. Would anyone else like to answer?",
            "Thank you does anyone else have a question",
            "Does anyone else have a question for you?",
            "Sam, what did you do for someone else?"
        ] {
            XCTAssertEqual(detect(text), .skip, text)
        }
    }

    func testExplicitTransfersOverrideListenerAndContinuationWords() {
        for prefix in ["You can let", "Can you now let", "Can you pause and let", "Will you have"] {
            for ending in ["reply", "please answer", "just respond", "weigh in", "take over"] {
                let prompt = "\(prefix) someone else \(ending)?"
                XCTAssertEqual(detect(prompt), .skip, prompt)
            }
        }
        for invitation in [
            "What do you think? If anyone else wants to answer?",
            "Can you explain that? If someone else would like to speak?",
            "What did you find? If anyone else is willing to take this?",
            "Thank you for your answer. Can anyone else weigh in?",
            "You can ask someone else to reply.",
            "Can you now ask someone else to please weigh in?",
            "Could you please ask the other person to respond?",
            "Can you let the other person please go ahead?",
            "Can you please just let someone else respond?",
            "Could you ask someone else to answer that one?"
        ] {
            XCTAssertEqual(detect(invitation), .skip, invitation)
        }
        for question in [
            "How do you decide if someone else wants to answer?",
            "Why did you let someone else reply?",
            "Can you explain why you let someone else answer?",
            "Can you describe a time you asked someone else to speak?",
            "What would you do? If someone else was responsible?",
            "How would you ask someone else to respond?"
        ] {
            XCTAssertEqual(detect(question), .assistant, question)
        }
    }

    func testGivingWorkToAnotherPersonIsNotGivingThemTheFloor() {
        for prompt in [
            "Would you let someone else lead?", "Can you let someone else know?",
            "Could you invite someone else to the review?", "Should you have someone else lead the team?",
            "Can you ask someone else to finish the report?", "Can you let someone else take the project?",
            "Can you have someone else share their files?", "Can you have someone else take this assignment?",
            "Would you get someone else to go to the client?",
            "How would you proceed? If someone else wants the release?",
            "How would you proceed? If someone else can own the release?",
            "How would you proceed? If someone else would like to lead?",
            "What would you do? If someone else can't finish?",
            "What would you do? If someone else can’t answer?",
            "What would you do? If someone else couldn’t speak?",
            "What would you do? If someone else will not speak?",
            "Can you describe that day? When the other person was able to speak?"
        ] {
            XCTAssertEqual(detect(prompt), .assistant, prompt)
        }
        for offer in ["would speak", "will speak", "can reply", "would like to answer", "is ready to chime in", "wants to weigh in", "will take this question"] {
            let prompt = "What do you think? If someone else \(offer)?"
            XCTAssertEqual(detect(prompt), .skip, prompt)
        }
    }

    func testInvitationsCanNameTheTurnOrTheContribution() {
        for turn in ["the floor", "a turn", "the next turn", "the next question", "a chance to speak", "the mic"] {
            for invitation in ["wants", "would like", "is ready for"] {
                let prompt = "What do you think? If anyone else \(invitation) \(turn)?"
                XCTAssertEqual(detect(prompt), .skip, prompt)
            }
        }
        for action in [
            "take the next one", "field this one", "take that question", "have a turn", "go next",
            "add to that", "add a comment", "add their perspective", "finish their point", "finish the thought",
            "finish what they were saying", "share a view", "make a point", "get a word in", "ask a question"
        ] {
            let prompt = "Could you let someone else \(action)?"
            XCTAssertEqual(detect(prompt), .skip, prompt)
        }
        for request in ["give someone else the floor", "offer someone else a chance to answer", "pass the mic to someone else"] {
            let prompt = "Could you \(request)?"
            XCTAssertEqual(detect(prompt), .skip, prompt)
        }
        for prompt in ["Would you ask someone else for feedback?", "Would you ask someone else for their opinion?", "Can you let someone else finish what they started?"] {
            XCTAssertEqual(detect(prompt), .assistant, prompt)
        }
        for task in ["finish their report", "share the slides", "take the next shift", "add to that report", "take over the rollout"] {
            let prompt = "Would you let someone else \(task)?"
            XCTAssertEqual(detect(prompt), .assistant, prompt)
        }
        for condition in ["wants the next shift", "would like a chance to lead", "wants to take that assignment", "can't finish their point"] {
            let prompt = "How would you proceed? If someone else \(condition)?"
            XCTAssertEqual(detect(prompt), .assistant, prompt)
        }
    }

    func testWhoWouldAskTheQuestionAndWhoWouldReceiveTheFloor() {
        for prompt in [
            "Would you ask someone else a question?", "Can you ask the other person the next question?",
            "Will you ask anyone else for a question?", "Would you ask someone else for feedback?",
            "Can you ask someone else to check the figures?", "Can you pass the report to someone else?",
            "Can you give the next shift to someone else?", "What would you do? If anyone else is still ready for the release?",
            "What would you do? If someone else isn't ready for the floor?"
        ] {
            XCTAssertEqual(detect(prompt), .assistant, prompt)
        }
        for prompt in [
            "Could you yield to someone else?", "Can you yield the floor to the other person?",
            "Can you hand over to someone else?", "Could you pass the floor to someone else?",
            "Could you ask someone else to ask a question?", "Can you ask someone else to take the next question?"
        ] {
            XCTAssertEqual(detect(prompt), .skip, prompt)
        }
        for introduction in ["is still ready", "would be ready", "would still be available", "is available", "is ready"] {
            let prompt = "What do you think? If anyone else \(introduction) for the floor?"
            XCTAssertEqual(detect(prompt), .skip, prompt)
        }
    }

    func testAskDistinguishesTheListenerAskingFromAnotherPersonSpeaking() {
        // Speech recognition can drop "to" or insert a modifier before it.
        for action in ["still to answer", "ready to answer", "weigh in", "please reply", "to take the floor", "take the next question"] {
            let phrase = "Could you ask someone else \(action)?"
            XCTAssertEqual(detect(phrase), .skip, phrase)
        }
        for object in ["a question", "the next question", "for a question", "a quick follow-up question", "for an answer", "their opinion"] {
            let phrase = "Would you ask someone else \(object)?"
            XCTAssertEqual(detect(phrase), .assistant, phrase)
        }
    }

    func testInvitationToOtherPeopleWinsOverEarlierThanks() {
        XCTAssertEqual(detect("Thanks, Robin. Does anyone else want to explain the rollout?", group: true), .skip)
    }

    func testGreetingAfterAStatementDoesNotOverrideAnActualRequest() {
        XCTAssertEqual(detect("I was in the wrong room. How have you been?"), .skip)
        XCTAssertEqual(detect("Thanks for joining. Can you hear me?"), .skip)
        XCTAssertEqual(detect("We met yesterday. How are you? What would you do differently today?"), .assistant)
        XCTAssertEqual(detect("Please walk me through the deployment. Can you hear me?"), .assistant)
        XCTAssertEqual(detect("How was your weekend? Why did you choose this approach?"), .assistant)
    }

    func testGreetingsAndAmbiguousOrWithdrawnSpeechDoNotStartAnAnswer() {
        for text in [
            "Hey Robin. What's up?", "How are you?", "How are you doing today?", "How's your day?",
            "Doing well. How are you doing?", "How was your weekend?", "Can you hear me?",
            "Ready for round two. Wanna jump back in as moderator?", "Okay, pausing here.", "Right.", "Got it.",
            "How are you? We are still waiting for approval.", "You did well.", "They asked, how did you do that?", "She said, tell me about the incident.",
            "Don't ask how you got there.", "Never mind, what is your example?", "Great. Sam, what happened?",
            "How are you today, Robin?", "Is anyone else able to help?", "Good morning!"
        ] {
            XCTAssertEqual(detect(text), .skip, text)
        }
        XCTAssertEqual(detect("What is our budget?", group: true), .skip)
        XCTAssertEqual(detect("Sam, can you take the next one?", group: true), .skip)
    }

    func testContinuousDecisionsUseRoutingForPriorityAndKeepRecipientBoundaries() throws {
        func speech(_ text: String, _ role: MeetingSpokenTurn.Role = .caller) -> MeetingSpokenTurn {
            let turn = MeetingTurn(text: text, final: true, offset: 30, sequence: 1, track: role == .user ? .microphone : .system)
            return MeetingSpokenTurn(turn: turn, role: role)
        }
        let people = ["speaker-1": "Kai Park", "mic": "Robin"]
        let normal = MeetingAudience(name: "", invite: nil, names: people, requireName: false)
        let risk = speech("We can ship Friday.")
        XCTAssertFalse(normal.directed(risk))
        XCTAssertEqual(normal.eligible(risk)?.turn.text, risk.turn.text, "Statements get a decision too")
        XCTAssertNotNil(normal.eligible(speech("I need a concrete example of a handoff.")))
        XCTAssertNotNil(normal.eligible(speech("No.")))
        XCTAssertNotNil(normal.eligible(speech("Yes.", .user)))
        XCTAssertFalse(normal.directed(speech("What do the numbers mean?", .user)))
        for text in ["Yeah.", "Kai, can you handle that?", "Can you answer, Kai Park?", "Would anyone else like to take that?", "Good morning!"] {
            XCTAssertNil(normal.eligible(speech(text)), text)
        }
        let panel = MeetingAudience(name: "", invite: nil, names: people, requireName: true)
        XCTAssertNil(panel.eligible(speech("What about the cost?")))
        XCTAssertNotNil(panel.eligible(speech("What about the cost, Robin?")))
        XCTAssertNotNil(panel.eligible(speech("The project is over budget.", .user)))
        let request = "Can you describe a solution for C++ without external dependencies?"
        XCTAssertEqual(normal.eligible(speech(request))?.turn.text, request)
    }

    func testSharedMicCorrectionsAreLocalLabelsAndKnownGuestsRemainProtected() {
        let addressed = MeetingTurn(text: "Taylor, how would you handle a rollback?", final: true, offset: 4, sequence: 1, track: .microphone)
        let speech = MeetingSpokenTurn(turn: addressed, role: .unknown)
        let names = ["speaker-2": "Taylor", "turn-1": "TAYLOR", "turn-2": "Alex", "turn-3": "Alex"]
        let invite = MeetingInvite(id: "panel", title: "Review", start: .now, end: .now, guests: ["Taylor"])
        for strict in [false, true] {
            func audience(_ labels: [String: String], _ event: MeetingInvite? = nil, shared: Bool = true) -> MeetingAudience {
                MeetingAudience(name: "Taylor", invite: event, names: labels, requireName: strict, sharedMicrophone: shared)
            }
            let room = audience(names)
            XCTAssertEqual(room.guests, ["Alex"])
            XCTAssertNotNil(room.eligible(speech))
            XCTAssertNil(audience(names, invite).eligible(speech))
            XCTAssertNil(audience(["speaker-2": "Taylor Smith"]).eligible(speech))
            XCTAssertNil(audience(names, shared: false).eligible(speech))
            var redirected = addressed
            redirected.text = "Alex, can you roll it back?"
            XCTAssertNil(room.eligible(MeetingSpokenTurn(turn: redirected, role: .unknown)))
        }
        let old = MeetingAudience(name: "", invite: nil, names: ["mic": "Taylor"], requireName: true, sharedMicrophone: true)
        XCTAssertTrue(old.name.isEmpty)
        XCTAssertNil(old.eligible(speech))
    }

    func testFullNamesDisambiguateGuestsWhoShareTheListenersFirstName() {
        let guests = ["speaker1": "Robin Park", "speaker2": "Alex Stone"]
        func eligible(_ text: String, strict: Bool = true) -> MeetingSpokenTurn? {
            let audience = MeetingAudience(name: "Robin Example", invite: nil, names: guests, requireName: strict)
            let row = MeetingTurn(text: text, final: true, offset: 8, sequence: 1, track: .system)
            return audience.eligible(MeetingSpokenTurn(turn: row, role: .caller))
        }
        XCTAssertNil(eligible("Robin Park, could you explain the release?"))
        XCTAssertNil(eligible("Could you explain the release Robin Park?", strict: false))
        XCTAssertNil(eligible("Robin, could you explain the release?"))
        XCTAssertNil(eligible("Could you explain the release, Robin?", strict: false))
        XCTAssertEqual(eligible("Robin Example, could you explain the release?")?.recipient, .listener)
        XCTAssertEqual(eligible("Could you explain the release Robin Example?")?.recipient, .listener)
        XCTAssertNotNil(eligible("What did we hear from Robin Park?", strict: false))
        XCTAssertNotNil(eligible("How will we test the deployment?", strict: false))
    }
}
