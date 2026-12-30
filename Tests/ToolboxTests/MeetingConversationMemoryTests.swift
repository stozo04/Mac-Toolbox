import XCTest
@testable import Toolbox

final class MeetingConversationMemoryTests: XCTestCase {
    private func speech(_ text: String, at second: Int, user: Bool = false) -> MeetingSpokenTurn {
        let turn = MeetingTurn(id: "turn-\(second)", text: text, final: true, offset: Double(second), sequence: second,
                               track: user ? .microphone : .system, speaker: user ? nil : 2)
        return MeetingSpokenTurn(turn: turn, speechEnd: nil, end: nil, role: user ? .user : .caller)
    }

    func testMinuteFiveDecisionAndItsCorrectionStayOrderedAtMinuteForty() throws {
        var memory = MeetingConversationMemory()
        let choice = speech("Choose the west region for the Beacon migration.", at: 300)
        var correction = speech("Correction. Use east instead.", at: 310, user: true)
        correction.followingIDs = ["next-row"]
        memory.remember(correction)
        memory.remember(choice)
        for time in stride(from: 320, to: 2_400, by: 5) {
            memory.remember(speech("Review line item \(time) for the quarterly report.", at: time))
        }
        let question = speech("What did the team decide for the Beacon migration?", at: 2_400)
        let result = memory.context(for: question)
        XCTAssertEqual(result.prefix(2).map(\.text), [choice.turn.text, correction.turn.text])
        let update = try result.element(at: 1)
        XCTAssertEqual(update.speech?.segmentIDs, ["turn-310", "next-row"])
        XCTAssertEqual(update.speech?.speaker, "You")
        XCTAssertEqual(update.speech?.offset, 310)
        XCTAssertEqual(result.first?.speech?.speaker, "Speaker 2")
        XCTAssertLessThanOrEqual(result.count, 18)
        // Same row and words, but the revised speech time no longer covers the correction.
        var earlier = question
        earlier.turn.offset = 305
        XCTAssertEqual(memory.context(for: earlier).map(\.text), [choice.turn.text])
    }

    func testSelectedSpeechSurvivesEvictionWithBoundedContextAndNoGeneratedSummary() {
        var memory = MeetingConversationMemory()
        let early = speech("The release owner is Robin.", at: 300)
        memory.remember(early)
        memory.highlight(early.turn.id)
        for time in stride(from: 301, to: 2_400, by: 2) {
            memory.remember(speech("Routine item \(time)", at: time))
        }
        let question = speech("What else?", at: 2_400)
        let context = memory.context(for: question)
        XCTAssertEqual(context.first?.text, early.turn.text)
        XCTAssertLessThanOrEqual(context.count, 26)
        XCTAssertEqual(context.filter { $0.speech?.segmentIDs == [early.turn.id] }.count, 1)
        memory.remove(early.turn.id)
        XCTAssertFalse(memory.context(for: question).contains { $0.text == early.turn.text })
    }

    func testRecipientIndexMatchesFullRoutingAndLeavesTheListenersOwnWordsAlone() {
        var memory = MeetingConversationMemory()
        let turns = [
            speech("Al, how do you check releases?", at: 2),
            speech("Jo Lee, which region is live?", at: 4),
            speech("What would you ask about Al?", at: 6),
            speech("The release was on Tuesday.", at: 8),
            speech("What remains open?", at: 10),
            speech("Jo, could you clarify the plan?", at: 12, user: true),
            speech("What remains open, Éva?", at: 14),
            speech("Jo, is the new release ready?", at: 16)
        ]
        for turn in turns { memory.remember(turn) }
        for strict in [false, true] {
            for name in ["", "Al", "Jo Lee", "Éva"] {
                let names = ["speaker-1": "Al Park", "speaker-2": "Jo Kay", "speaker-3": "Éva"]
                let audience = MeetingAudience(name: name, invite: nil, names: names, requireName: strict)
                let excluded = turns.filter { $0.role != .user && !audience.keepsAsContext($0.turn.text) }
                XCTAssertEqual(memory.excluded(by: audience), Set(excluded.map(\.turn.id)))
            }
        }
    }

    func testVeryLongSpeechKeepsTheQualificationAndUncertainRowsAreExcluded() throws {
        var memory = MeetingConversationMemory()
        let text = "The scope includes " + String(repeating: "regional details ", count: 200) + "except financial records."
        var unknown = speech(text, at: 100)
        unknown.role = .unknown
        memory.remember(unknown)
        var overlap = speech("Do not use this merged statement.", at: 200)
        overlap.turn.overlap = true
        memory.remember(overlap)
        var partial = speech("A prediction", at: 250)
        partial.turn.final = false
        memory.remember(partial)
        let context = memory.context(for: speech("What’s in scope?", at: 305))
        let passage = try XCTUnwrap(context.first)
        XCTAssertEqual(context.count, 1)
        XCTAssertEqual(passage.speech?.speaker, "Unknown speaker 2")
        XCTAssertEqual(passage.speech?.user, false)
        XCTAssertTrue(passage.text.hasPrefix("The scope includes "))
        XCTAssertTrue(passage.text.contains(" … "))
        XCTAssertTrue(passage.text.hasSuffix("except financial records."))
        XCTAssertLessThanOrEqual(passage.text.count, 1_600)
    }
}
