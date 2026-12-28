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
        XCTAssertEqual(max.samples.compactMap(\.opening), [2_429, 5_736, 5_830, 3_166, 3_655])
        XCTAssertEqual(max.median(\.opening), 3_655)
        XCTAssertEqual(max.p95, 5_830)
        XCTAssertEqual(max.late, 1)
        XCTAssertEqual(max.beforeReply, 0)
        let light = try XCTUnwrap(calls.first { $0.model == .luna && $0.effort == .low })
        XCTAssertEqual(light.median(\.opening), 1_093.5)
        XCTAssertEqual(light.underSecond, 2)
        XCTAssertEqual(light.beforeReply, 2)
        XCTAssertEqual(light.delivered, 4)
        XCTAssertEqual(light.samples.filter { $0.opening == nil }.map(\.id), [.d])
        let repeated = try XCTUnwrap(calls.first { $0.model == .luna && $0.effort == .max })
        XCTAssertEqual(repeated.delivered, 5)
        XCTAssertEqual(repeated.useful, 4)
        XCTAssertEqual(repeated.median(\.opening), 3_193.5)
        XCTAssertEqual(repeated.samples.filter { $0.issue != nil }.map(\.id), [.b])
        XCTAssertEqual(repeated.samples.filter { $0.socket == false }.map(\.id), [.e])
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

    func testDeliveredButUnhelpfulTextCannotImproveSummaryTimings() {
        let call = Study.CallSeries(model: .luna, effort: .max, checks: 2, samples: [
            .init(.a, 110, 750, 900, 6, true, issue: "Repeats earlier guidance."),
            .init(.b, 120, 1_500, 2_000, 11, true)
        ])
        XCTAssertEqual(call.delivered, 2)
        XCTAssertEqual(call.useful, 1)
        XCTAssertEqual(call.underSecond, 0)
        XCTAssertEqual(call.beforeReply, 0)
        XCTAssertEqual(call.median(\.opening), 1_500)
        XCTAssertEqual(call.median(\.complete), 2_000)
        XCTAssertEqual(call.samples.first?.status, "Incomplete")
    }

    func testLiveExportIncludesEveryCaseWithoutConversationText() throws {
        let rows = MeetingEvalsView.Page.calls.export.split(separator: "\n").dropFirst()
        XCTAssertEqual(rows.count, 55)
        for row in rows {
            let fields = row.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            XCTAssertEqual(fields.count, 14)
            XCTAssertNotNil(Study.Model(rawValue: try fields.element(at: 0)))
            XCTAssertNotNil(MeetingEffort(rawValue: try fields.element(at: 1)))
            XCTAssertNotNil(Study.Question(rawValue: try fields.element(at: 2)))
            XCTAssertTrue(["", "WebSocket", "HTTP"].contains(try fields.element(at: 7)))
            XCTAssertTrue(fields.dropFirst(3).prefix(4).allSatisfy { $0.isEmpty || Int($0) != nil })
            XCTAssertTrue(fields.suffix(6).allSatisfy { Int($0) != nil })
        }
        XCTAssertTrue(Study.guide.contains(Study.liveMethod))
    }

    func testCorrectionReplayCoversEveryEffortAndIncludesUnverifiedAndMissingCues() throws {
        let samples = Study.corrections
        XCTAssertEqual(samples.map(\.id), Study.calls.map(\.id))
        XCTAssertEqual(samples.map(\.label), Study.calls.map(\.label))
        XCTAssertEqual(samples.filter(\.reviewed).count, 9)
        XCTAssertEqual(samples.filter(\.duringSpeech).count, 10)
        XCTAssertEqual(samples.filter { $0.effort == .max }.compactMap(\.cue), [7_561, 3_854])
        for sample in samples {
            XCTAssertGreaterThan(sample.checks, 0)
            XCTAssertGreaterThan(try XCTUnwrap(sample.answer), 0)
            if let cue = sample.cue {
                XCTAssertEqual(try XCTUnwrap(sample.remaining), 8_860 - cue)
                XCTAssertEqual(sample.result, sample.reviewed ? "During reply" : "Timing only")
            } else {
                XCTAssertFalse(sample.reviewed)
                XCTAssertFalse(sample.duringSpeech)
                XCTAssertNil(sample.remaining)
                XCTAssertEqual(sample.result, "Missed")
            }
        }
        let rows = MeetingEvalsView.Page.corrections.export.split(separator: "\n").dropFirst()
        XCTAssertEqual(rows.count, samples.count)
        for (row, sample) in zip(rows, samples) {
            let fields = row.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            XCTAssertEqual(fields.count, 8)
            XCTAssertEqual(try fields.element(at: 0), sample.model.rawValue)
            XCTAssertEqual(try fields.element(at: 1), sample.effort.rawValue)
            XCTAssertEqual(try Int(fields.element(at: 3)), sample.cue)
            XCTAssertEqual(try Int(fields.element(at: 4)), sample.remaining)
            XCTAssertEqual(try fields.element(at: 5), sample.reviewed ? "1" : "0")
            XCTAssertTrue(fields.dropFirst(2).allSatisfy { $0.isEmpty || Int($0) != nil })
        }
    }
}
