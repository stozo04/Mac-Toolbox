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
                    XCTAssertNotNil(sample.transport)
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
        XCTAssertEqual(repeated.samples.filter { $0.transport == .http }.map(\.id), [.e])
    }

    func testMissesAndLateArrivalsRemainInTheDenominator() {
        let call = Study.CallSeries(model: .luna, effort: .low, checks: 6, samples: [
            .init(.a, -250, 999, 1_600, 10, .socket),
            .init(.b, 105, 1_000, 1_600, 10, .socket),
            .init(.c, 110, 1_240, 1_600, 10, .socket),
            .init(.d, 115, 5_340, 5_340, 4, .http),
            .init(.e, 120, nil, nil, nil, .socket)
        ])
        XCTAssertEqual(call.delivered, 4)
        XCTAssertEqual(call.samples.count, 5)
        XCTAssertEqual(call.underSecond, 1)
        XCTAssertEqual(call.beforeReply, 2)
        XCTAssertEqual(call.late, 1)
        XCTAssertEqual(call.median(\.opening), 1_120)
        XCTAssertEqual(call.p95, 5_340)
        XCTAssertEqual(call.samples.map(\.status), ["Before reply", "Before reply", "After reply began", "Next question", "Missed"])
        let empty = Study.CallSeries(model: .luna, effort: .low, checks: 1, samples: [.init(.a, 0, nil, nil, nil, .http)])
        XCTAssertNil(empty.median(\.opening))
        XCTAssertNil(empty.p95)
    }

    func testReplaysKeepTheOriginalCountsAndExposeTheHttpRetry() throws {
        let original = Study.ReplayVersion.before.liveCalls.flatMap(\.samples)
        let revised = Study.ReplayVersion.trial.liveCalls.flatMap(\.samples)
        XCTAssertEqual(original.filter(\.useful).count, 51)
        XCTAssertEqual(revised.filter(\.useful).count, 49)
        XCTAssertEqual(original.filter(\.beforeReply).count, 6)
        XCTAssertEqual(revised.filter(\.beforeReply).count, 9)
        XCTAssertFalse((original + revised).contains(where: \.onTime))
        let retried = revised.filter { $0.transport == .fallback }
        XCTAssertEqual(retried.map(\.id), [.e])
        XCTAssertEqual(try XCTUnwrap(retried.first).opening, 10_128)
        XCTAssertTrue(Study.callCSV(.trial).contains(",WS → HTTP,"))
        XCTAssertFalse(Study.callCSV(.before).contains(",WS → HTTP,"))
    }

    func testDeliveredButUnhelpfulTextCannotImproveSummaryTimings() {
        let call = Study.CallSeries(model: .luna, effort: .max, checks: 2, samples: [
            .init(.a, 110, 750, 900, 6, .socket, issue: "Repeats earlier guidance."),
            .init(.b, 120, 1_500, 2_000, 11, .socket)
        ])
        XCTAssertEqual(call.delivered, 2)
        XCTAssertEqual(call.useful, 1)
        XCTAssertEqual(call.underSecond, 0)
        XCTAssertEqual(call.onTime, 0)
        XCTAssertEqual(call.beforeReply, 0)
        XCTAssertEqual(call.median(\.opening), 1_500)
        XCTAssertEqual(call.median(\.complete), 2_000)
        XCTAssertEqual(call.samples.first?.status, "Incomplete")
    }

    func testFinalFiveQuestionReplayCountsLateMissesAndAnIncompleteQuestion() {
        let samples = Study.ReplayVersion.after.liveCalls.flatMap(\.samples)
        XCTAssertEqual(samples.filter(\.useful).count, 51)
        XCTAssertEqual(samples.filter(\.beforeReply).count, 8)
        XCTAssertEqual(samples.filter(\.fast).count, 1)
        XCTAssertFalse(samples.contains(where: \.onTime))
        XCTAssertEqual(samples.filter { !$0.useful && $0.opening != nil }.map(\.id), [.e])
        XCTAssertEqual(samples.filter { $0.opening == nil }.map(\.id), [.b, .b, .d])
        XCTAssertTrue(samples.allSatisfy { $0.transport == .socket })
    }

    func testOnlyUsefulOpeningsStrictlyUnder800MillisecondsCount() {
        let samples: [Study.CallSample] = [
            .init(.a, -25, 799, 1_001, 12, .socket),
            .init(.b, -10, 800, 880, 7, .socket),
            .init(.c, 10, 790, 810, 8, .http, issue: "Missed a condition."),
            .init(.d, 10, nil, nil, nil, .socket)
        ]
        let call = Study.CallSeries(model: .luna, effort: .off, checks: 4, samples: samples)
        XCTAssertEqual(call.onTime, 1)
        XCTAssertEqual(call.underSecond, 2)
        XCTAssertEqual(samples.map(\.onTime), [true, false, false, false])
    }

    func testLiveExportIncludesEveryCaseWithoutConversationText() throws {
        for version in Study.ReplayVersion.allCases {
            try checkLiveExport(version)
        }
    }

    private func checkLiveExport(_ version: Study.ReplayVersion) throws {
        let csv = MeetingEvalsView.Page.calls.export(calls: version).split(separator: "\n")
        XCTAssertTrue(try XCTUnwrap(csv.first).hasSuffix("useful_under_800_ms,version"))
        let rows = csv.dropFirst()
        XCTAssertEqual(rows.count, 55)
        XCTAssertEqual(version.liveCalls.map(\.id), Study.calls.map(\.id))
        for group in version.liveCalls {
            XCTAssertEqual(group.samples.map(\.id), Study.Question.allCases)
            for sample in group.samples where sample.opening != nil {
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(sample.opening), try XCTUnwrap(sample.sent))
                XCTAssertLessThanOrEqual(try XCTUnwrap(sample.opening), try XCTUnwrap(sample.complete))
                XCTAssertGreaterThan(try XCTUnwrap(sample.words), 0)
                XCTAssertNotNil(sample.transport)
            }
        }
        for (row, sample) in zip(rows, version.liveCalls.flatMap(\.samples)) {
            let fields = row.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            XCTAssertEqual(fields.count, 16)
            XCTAssertNotNil(Study.Model(rawValue: try fields.element(at: 0)))
            XCTAssertNotNil(MeetingEffort(rawValue: try fields.element(at: 1)))
            XCTAssertNotNil(Study.Question(rawValue: try fields.element(at: 2)))
            XCTAssertEqual(try fields.element(at: 7), sample.transport?.rawValue ?? "")
            XCTAssertTrue(fields.dropFirst(3).prefix(4).allSatisfy { $0.isEmpty || Int($0) != nil })
            XCTAssertTrue(fields.dropFirst(8).dropLast().allSatisfy { Int($0) != nil })
            XCTAssertEqual(try fields.element(at: 14), sample.onTime ? "1" : "0")
            XCTAssertEqual(fields.last, version.rawValue)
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
        let rows = MeetingEvalsView.Page.corrections.export().split(separator: "\n").dropFirst()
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
