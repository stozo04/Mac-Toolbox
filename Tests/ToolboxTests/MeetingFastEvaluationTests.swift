import XCTest
@testable import Toolbox

final class MeetingFastEvaluationTests: XCTestCase {
    private typealias Study = MeetingEvaluation

    func testQuestionDetailIncludesTheFictionalPromptAndItsGradingCriteria() {
        var prompts = Set<String>()
        for question in Study.InterviewQuestion.allCases {
            let parts = question.detail.components(separatedBy: "\n\n")
            XCTAssertEqual(parts.count, 2)
            XCTAssertEqual(parts.last, question.requirement)
            if let prompt = parts.first {
                XCTAssertTrue(prompt.hasPrefix("“") && prompt.hasSuffix("”"))
                XCTAssertTrue(prompts.insert(prompt).inserted)
            }
        }
        XCTAssertEqual(prompts.count, 20)
        XCTAssertTrue(Study.InterviewQuestion.i.detail.contains("Actually, forget the average."))
        XCTAssertTrue(Study.InterviewQuestion.l.detail.contains("doubling the batch size"))
    }

    func testAQuickButIncompleteReplyNeverWinsAPair() {
        let useful = Study.InterviewSample(.c, 75, 535, 790, 1_030, .useful, true, .standard)
        let incomplete = Study.InterviewSample(.c, 88, 390, 470, 620, .partial, false, .fast)
        let late = Study.InterviewSample(.c, 78, 710, 960, 1_130, .useful, false, .unreported)
        let missing = Study.InterviewSample(.c, nil, nil, nil, nil, .missed, nil)
        XCTAssertNil(Study.FastPair.Question(off: useful, on: incomplete).change)
        XCTAssertNil(Study.FastPair.Question(off: missing, on: useful).change)
        XCTAssertEqual(Study.FastPair.Question(off: useful, on: useful).change, 0)
        XCTAssertEqual(Study.FastPair.Question(off: late, on: useful).change, -170)
        XCTAssertEqual(Study.FastPair.Question(off: useful, on: late).change, 170)
        XCTAssertEqual(Study.FastPair.Question(off: useful, on: incomplete).comparison, "Only Off was useful")
        XCTAssertEqual(Study.FastPair.Question(off: missing, on: useful).comparison, "Only On was useful")
        XCTAssertEqual(Study.FastPair.Question(off: missing, on: incomplete).comparison, "Neither was useful")
        XCTAssertEqual(Study.FastPair.Question(off: useful, on: useful).comparison, "Same time")
        XCTAssertEqual(Study.FastPair.Question(off: late, on: useful).comparison, "On by 170 ms")
        XCTAssertEqual(Study.FastPair.Question(off: useful, on: late).comparison, "Off by 170 ms")
        XCTAssertFalse(incomplete.fast)
        XCTAssertTrue(useful.fast)
        XCTAssertEqual(useful.processing, .standard)
    }

    func testExplanationComparesOnlyUsefulOpeningsAndSeparatesTheThreeStages() {
        let first = Study.InterviewSample(.d, 130, 730, 890, 940, .useful, true)
        let early = Study.InterviewSample(.d, -130, 480, 660, 1_120, .useful, true)
        let shorterWait = Study.InterviewSample(.d, 170, 550, 730, 1_100, .useful, true)
        let laterDisplay = Study.InterviewSample(.d, 100, 660, 1_040, 1_100, .useful, true)
        let partial = Study.InterviewSample(.d, 74, 350, 400, 640, .partial, true, gap: "No regression check.")
        let absent = Study.InterviewSample(.d, nil, nil, nil, nil, .missed, nil)
        XCTAssertEqual(Study.FastPair.Question(off: first, on: early).explanation, "On started sending 260 ms earlier.")
        XCTAssertEqual(Study.FastPair.Question(off: shorterWait, on: first).explanation, "Off spent 220 ms less waiting for first text.")
        XCTAssertEqual(Study.FastPair.Question(off: laterDisplay, on: first).explanation, "On took 220 ms less from first text to display.")
        XCTAssertNil(Study.FastPair.Question(off: first, on: first).explanation)
        XCTAssertEqual(Study.FastPair.Question(off: first, on: partial).explanation, "On · No regression check.")
        XCTAssertEqual(Study.FastPair.Question(off: partial, on: partial).explanation, "Both · No regression check.")
        XCTAssertEqual(Study.FastPair.Question(off: absent, on: partial).explanation, "Off · No stable opening.\nOn · No regression check.")
    }

    func testEveryEffortHasOneMatchedPairAndValidatedTierCounts() throws {
        let pairs = Study.fastPairs
        XCTAssertEqual(pairs.map(\.id), Study.calls.map(\.id))
        XCTAssertEqual(pairs.count, Study.fastRequested.count)
        XCTAssertEqual(pairs.filter { $0.on.effort == .max }.count, 2)
        for pair in pairs {
            XCTAssertEqual(pair.off.id, pair.on.id)
            for run in [pair.off, pair.on] {
                let counts = try XCTUnwrap(run.receipts)
                XCTAssertGreaterThan(counts.total, 0)
                XCTAssertLessThanOrEqual(counts.total, run.checks)
                XCTAssertEqual(run.samples.map(\.id), Study.InterviewQuestion.allCases)
                for item in run.samples {
                    XCTAssertEqual(item.shortfall == nil, item.useful)
                    XCTAssertFalse(item.shortfall?.isEmpty == true)
                    XCTAssertEqual(item.grade == .missed, item.opening == nil)
                    XCTAssertEqual(item.opening == nil, item.complete == nil)
                    XCTAssertEqual(item.opening == nil, item.firstBullet == nil)
                    if let opening = item.opening {
                        XCTAssertNotNil(item.processing)
                        let first = try XCTUnwrap(item.firstText)
                        XCTAssertLessThanOrEqual(try XCTUnwrap(item.sent), first)
                        XCTAssertLessThanOrEqual(first, opening)
                        XCTAssertLessThanOrEqual(opening, try XCTUnwrap(item.complete))
                        let bullet = try XCTUnwrap(item.firstBullet)
                        XCTAssertLessThanOrEqual(first, bullet)
                        XCTAssertLessThanOrEqual(bullet, try XCTUnwrap(item.complete))
                    }
                }
                XCTAssertGreaterThanOrEqual(counts.fast, run.samples.filter { $0.processing == .fast }.count)
                XCTAssertGreaterThanOrEqual(counts.standard, run.samples.filter { $0.processing == .standard }.count)
                XCTAssertGreaterThanOrEqual(counts.unreported, run.samples.filter { $0.processing == .unreported }.count)
            }
            for topic in Study.InterviewTopic.allCases {
                let questions = pair.questions(topic)
                let before = pair.off.score(topic)
                let change = pair.on.score(topic).changes(from: before)
                XCTAssertEqual(questions.map(\.id), before.samples.map(\.id))
                XCTAssertTrue(questions.allSatisfy { $0.off.id == $0.on.id })
                XCTAssertEqual(questions.compactMap(\.change).count, change.paired)
                XCTAssertEqual(Study.Waits(questions.compactMap(\.change)).median, change.median)
            }
        }
    }

    func testFastExportSeparatesRequestedModeFromActualProcessingForEveryCase() throws {
        let lines = Study.Page.fast.export().split(separator: "\n")
        XCTAssertEqual(lines.count, 441)
        let headers = try XCTUnwrap(lines.first).split(separator: ",")
        XCTAssertEqual(headers.count, 25)
        var index = lines.dropFirst().makeIterator()
        for pair in Study.fastPairs {
            for (requested, run) in [("0", pair.off), ("1", pair.on)] {
                for item in run.samples {
                    let values = try XCTUnwrap(index.next()).split(separator: ",", omittingEmptySubsequences: false)
                    XCTAssertEqual(values.count, headers.count)
                    let fields = Dictionary(uniqueKeysWithValues: zip(headers, values))
                    XCTAssertEqual(fields["fast_requested"], Substring(requested))
                    XCTAssertEqual(fields["reported_tier"], Substring(item.processing?.rawValue ?? ""))
                    XCTAssertEqual(fields["run_fast"].flatMap { Int($0) }, run.receipts?.fast)
                    XCTAssertEqual(fields["run_standard"].flatMap { Int($0) }, run.receipts?.standard)
                    XCTAssertEqual(fields["run_unreported"].flatMap { Int($0) }, run.receipts?.unreported)
                    XCTAssertEqual(fields["model"], Substring(run.model.rawValue))
                    XCTAssertEqual(fields["effort"], Substring(run.effort.rawValue))
                    XCTAssertEqual(fields["case"], Substring(item.id.rawValue))
                    XCTAssertEqual(fields["grade"], Substring(item.grade.rawValue))
                    XCTAssertEqual(fields["grading_note"], Substring(item.shortfall ?? ""))
                    XCTAssertEqual(fields["opening_ms"].flatMap { Int($0) }, item.opening)
                    XCTAssertEqual(fields["first_bullet_ms"].flatMap { Int($0) }, item.firstBullet)
                    XCTAssertEqual(fields["useful_under_800_ms"], item.fast ? "1" : "0")
                    XCTAssertEqual(fields["useful_before_reply"], item.beforeReply ? "1" : "0")
                }
            }
        }
        XCTAssertNil(index.next())
    }
}
