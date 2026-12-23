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
