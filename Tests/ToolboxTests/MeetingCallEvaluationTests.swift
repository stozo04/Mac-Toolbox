import XCTest
@testable import Toolbox

final class MeetingCallEvaluationTests: XCTestCase {
    private typealias Study = MeetingEvaluation

    func testLiveCallsPairEveryEffortWithTheFiveFictionalQuestions() throws {
        let calls = Study.calls
        XCTAssertEqual(calls.count, 11)
        XCTAssertEqual(Set(calls.map(\.id)), Set(Study.series.map(\.id)))
        for call in calls {
            XCTAssertEqual(call.samples.map(\.id), Study.Question.allCases)
            XCTAssertGreaterThanOrEqual(call.checks, call.delivered)
            for sample in call.samples {
                if let opening = sample.opening {
                    XCTAssertGreaterThanOrEqual(opening, try XCTUnwrap(sample.sent))
                    XCTAssertLessThanOrEqual(opening, try XCTUnwrap(sample.complete))
                    XCTAssertGreaterThan(try XCTUnwrap(sample.words), 0)
                    XCTAssertNotNil(sample.socket)
                } else {
                    XCTAssertEqual(sample.status, "Missed")
                    XCTAssertNil(sample.complete)
                }
            }
        }
        let max = try XCTUnwrap(calls.first { $0.model == .astra && $0.effort == .max })
        XCTAssertEqual(max.median(\.opening), 6_550)
        XCTAssertEqual(max.p95, 7_208)
        XCTAssertEqual(max.late, 2)
        XCTAssertEqual(max.beforeReply, 0)
        let fastest = try XCTUnwrap(calls.first { $0.model == .luna && $0.effort == .off })
        XCTAssertEqual(fastest.median(\.opening), 917)
        XCTAssertEqual(fastest.underSecond, 4)
        XCTAssertEqual(fastest.beforeReply, 4)
        XCTAssertEqual(fastest.delivered, 5)
        XCTAssertEqual(fastest.samples.filter { $0.socket == false }.map(\.id), [.b])
    }

    func testMissesAndLateArrivalsRemainInTheDenominator() {
        let call = Study.CallSeries(model: .luna, effort: .low, checks: 6, samples: [
            .init(.a, -250, 999, 1_600, 10, true),
            .init(.b, 105, 1_000, 1_600, 10, true),
            .init(.c, 110, 1_240, 1_600, 10, true),
            .init(.d, 115, 5_340, 5_340, 4, false),
            .init(.e, 120, nil, nil, nil, true)
        ])
        XCTAssertEqual(call.delivered, 4)
        XCTAssertEqual(call.samples.count, 5)
        XCTAssertEqual(call.underSecond, 1)
        XCTAssertEqual(call.beforeReply, 2)
        XCTAssertEqual(call.late, 1)
        XCTAssertEqual(call.median(\.opening), 1_120)
        XCTAssertEqual(call.p95, 5_340)
        XCTAssertEqual(call.samples.map(\.status), ["Before reply", "Before reply", "After reply began", "Next question", "Missed"])
        let empty = Study.CallSeries(model: .luna, effort: .low, checks: 1, samples: [.init(.a, 0, nil, nil, nil, false)])
        XCTAssertNil(empty.median(\.opening))
        XCTAssertNil(empty.p95)
    }

    func testLiveExportIncludesEveryCaseWithoutConversationText() throws {
        let rows = MeetingEvalsView.Page.calls.export.split(separator: "\n").dropFirst()
        XCTAssertEqual(rows.count, 55)
        for row in rows {
            let fields = row.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            XCTAssertEqual(fields.count, 13)
            XCTAssertNotNil(Study.Model(rawValue: try fields.element(at: 0)))
            XCTAssertNotNil(MeetingEffort(rawValue: try fields.element(at: 1)))
            XCTAssertNotNil(Study.Question(rawValue: try fields.element(at: 2)))
            XCTAssertTrue(["", "WebSocket", "HTTP"].contains(try fields.element(at: 7)))
            XCTAssertTrue(fields.dropFirst(3).prefix(4).allSatisfy { $0.isEmpty || Int($0) != nil })
            XCTAssertTrue(fields.suffix(5).allSatisfy { Int($0) != nil })
        }
        XCTAssertTrue(Study.guide.contains(Study.liveMethod))
    }
}
