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
}
