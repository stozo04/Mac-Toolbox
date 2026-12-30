import XCTest
@testable import Toolbox

final class MeetingInterviewEvaluationTests: XCTestCase {
    private typealias Study = MeetingEvaluation

    func testSpeedAndQualityUseEveryQuestionAndTheActualReplyTime() {
        let score = Study.InterviewScore(samples: [
            .init(.a, -140, 380, 799, 1_700, .useful, true),
            .init(.b, 120, 400, 780, 980, .useful, true),
            .init(.c, 105, 430, 800, 950, .useful, false),
            .init(.d, 10, 130, 450, 780, .partial, true),
            .init(.e, 140, 200, 350, 760, .wrong, true),
            .init(.f, 90, 150, 390, 520, .unsupported, false),
            .init(.g, 100, 400, nil, nil, .missed, true),
            .init(.h, nil, nil, nil, nil, .missed, nil)
        ])
        XCTAssertEqual(score.samples.count, 8)
        XCTAssertEqual(score.useful.map(\.id), [.a, .b, .c])
        XCTAssertEqual(score.samples.filter(\.fast).map(\.id), [.a, .b])
        XCTAssertEqual(score.samples.filter(\.beforeReply).map(\.id), [.a, .c])
        XCTAssertFalse(score.meetsGoal)
        XCTAssertEqual(score.openings.median, 799)
        XCTAssertEqual(score.openings.p95, 800)
        XCTAssertEqual(score.completions.median, 980)
        XCTAssertEqual(score.useful.compactMap(\.toFirstText), [520, 280, 325])
        XCTAssertEqual(score.useful.compactMap(\.toVisible), [419, 380, 370])
    }

    func testPairedChangesSeparateQuestionMixFromSpeed() {
        let before = Study.InterviewScore(samples: [
            .init(.a, 100, 300, 900, 1_100, .useful, true),
            .init(.b, 120, 400, 780, 980, .useful, true),
            .init(.c, 105, 430, 800, 950, .useful, false),
            .init(.d, nil, nil, nil, nil, .missed, nil)
        ])
        let after = Study.InterviewScore(samples: [
            .init(.b, 90, 400, 820, 990, .useful, true),
            .init(.c, 60, 120, 300, 600, .partial, true),
            .init(.d, 150, 1_100, 1_750, 2_100, .useful, false),
            .init(.a, 55, 390, 680, 900, .useful, true)
        ])
        let change = after.changes(from: before)
        XCTAssertEqual(change.gained, 1)
        XCTAssertEqual(change.lost, 1)
        XCTAssertEqual(change.paired, 2)
        XCTAssertEqual(change.bothFast, 0)
        XCTAssertEqual(change.bothEarly, 1)
        XCTAssertEqual(change.median, -90)
        XCTAssertNil(after.changes(from: .init(samples: [])).median)
    }

    func testRepeatSuccessNeedsTheSameQuestionAndTwoUsefulAnswers() {
        let first = Study.InterviewScore(samples: [
            .init(.a, 100, 310, 799, 1_010, .useful, true),
            .init(.d, 110, 380, 720, 900, .useful, true),
            .init(.c, 140, 600, 800, 900, .useful, true),
            .init(.e, 130, 490, 700, 950, .unsupported, true)
        ])
        let next = Study.InterviewScore(samples: [
            .init(.d, 120, 340, 740, 910, .useful, true),
            .init(.a, 170, 290, 710, 940, .useful, true),
            .init(.e, 105, 410, 715, 880, .useful, true),
            .init(.c, 180, 380, 790, 980, .useful, true)
        ])
        let comparison = next.changes(from: first)
        XCTAssertEqual(comparison.paired, 3)
        XCTAssertEqual(comparison.bothFast, 2) // A and D, which has a 660 ms reply gap.
        XCTAssertEqual(comparison.bothEarly, 2) // A and C. C reached the deadline exactly.
    }

    func testDeadlineDistinguishesWaitingForTextFromWaitingForAnOpening() {
        let samples: [Study.InterviewSample] = [
            .init(.a, -210, 90, 799, 1_500, .useful, true),
            .init(.b, 800, 901, 1_200, 1_500, .useful, true),
            .init(.c, 180, 800, 1_010, 1_350, .useful, false),
            .init(.d, 64, 799, 800, 1_000, .useful, true),
            .init(.e, 60, 500, 680, 690, .wrong, true),
            .init(.f, nil, nil, nil, nil, .missed, nil),
            .init(.g, 950, 1_010, 1_030, 1_060, .partial, true)
        ]
        XCTAssertEqual(samples.map(\.deadline), [.ready, .request, .text, .opening, .quality, .quality, .quality])
        XCTAssertEqual(samples.filter(\.fast).map(\.id), [.a])
    }

    func testGoalRequiresNineteenOfTwentyWithNoRoundingOrEmptyPass() {
        let fast = Study.InterviewSample(.a, 17, 250, 760, 810, .useful, true)
        let wrong = Study.InterviewSample(.b, 56, 240, 720, 720, .wrong, true)
        let missing = Study.InterviewSample(.c, nil, nil, nil, nil, .missed, nil)
        let eighteen = Array(repeating: fast, count: 18)
        XCTAssertFalse(Study.InterviewScore(samples: []).meetsGoal)
        XCTAssertFalse(Study.InterviewScore(samples: eighteen + [missing]).meetsGoal)
        XCTAssertFalse(Study.InterviewScore(samples: eighteen + [wrong, missing]).meetsGoal)
        XCTAssertTrue(Study.InterviewScore(samples: eighteen + [fast, missing]).meetsGoal)
        XCTAssertNil(Study.InterviewScore(samples: [wrong, missing]).openings.median)
    }

    func testTopicFiltersKeepOriginalFollowUpsAndReplyGaps() {
        let cases = Study.InterviewQuestion.allCases
        XCTAssertEqual(cases.count, 20)
        XCTAssertEqual(Set(cases.map(\.requirement)).count, cases.count)
        XCTAssertTrue(cases.allSatisfy { !$0.requirement.isEmpty })
        XCTAssertEqual(cases.filter { $0.context.topic == .golden }, [.c, .d, .e, .o])
        XCTAssertEqual(cases.filter { $0.context.topic == .privacy }, [.g, .h, .k])
        XCTAssertEqual(cases.filter { $0.context.topic == .batch }, [.j, .l, .m])
        XCTAssertEqual(cases.map(\.context.reply).min(), 660)
        XCTAssertEqual(cases.map(\.context.reply).max(), 1_420)
    }

    func testEveryVersionIncludesEverySettingAndEveryQuestionOnce() throws {
        XCTAssertEqual(Study.ReplayVersion.allCases, [.before, .trial, .after])
        for version in Study.ReplayVersion.allCases {
            let runs = Study.interviews.filter { $0.version == version }
            XCTAssertEqual(runs.map(\.id), Study.calls.map(\.id))
            XCTAssertEqual(runs.filter { $0.effort == .max }.count, 2)
            for run in runs {
                XCTAssertEqual(run.samples.map(\.id), Study.InterviewQuestion.allCases)
                XCTAssertEqual(run.score(.all).samples.count, 20)
                XCTAssertEqual(run.score(.golden).samples.count, 4)
                XCTAssertEqual(run.score(.privacy).samples.count, 3)
                XCTAssertEqual(run.score(.batch).samples.count, 3)
                if version == .before {
                    XCTAssertNil(run.baseline(.all))
                } else {
                    let before = try XCTUnwrap(Study.interviews.first { $0.version == .before && $0.model == run.model && $0.effort == run.effort })
                    for topic in Study.InterviewTopic.allCases {
                        let prior = try XCTUnwrap(run.baseline(topic))
                        XCTAssertEqual(prior.samples.map(\.id), before.score(topic).samples.map(\.id))
                        XCTAssertEqual(prior.samples.map(\.opening), before.score(topic).samples.map(\.opening))
                    }
                }
                XCTAssertLessThan(run.repeats, run.checks)
                for sample in run.samples {
                    XCTAssertEqual(sample.opening == nil, sample.grade == .missed)
                    XCTAssertEqual(sample.complete == nil, sample.grade == .missed)
                    XCTAssertEqual(sample.sent == nil, sample.socket == nil)
                    if let first = sample.firstText {
                        XCTAssertGreaterThanOrEqual(first, try XCTUnwrap(sample.sent))
                    }
                    if let opening = sample.opening {
                        XCTAssertGreaterThanOrEqual(opening, try XCTUnwrap(sample.firstText))
                        XCTAssertLessThanOrEqual(opening, try XCTUnwrap(sample.complete))
                    }
                }
            }
        }
    }

    func testOverlapAndHistoryCompareOneSettingAndQuestionAcrossVersions() throws {
        let runs = Study.interviews.filter { $0.version == .after }
        for topic in Study.InterviewTopic.allCases {
            var useful = 0
            var fast = 0
            var early = 0
            for run in runs {
                let settings = Study.interviews.filter { $0.model == run.model && $0.effort == run.effort }
                let trial = try XCTUnwrap(settings.first { $0.version == .trial })
                for sample in run.score(topic).samples {
                    let earlier = try XCTUnwrap(trial.samples.first { $0.id == sample.id })
                    if earlier.useful && sample.useful { useful += 1 }
                    if earlier.fast && sample.fast { fast += 1 }
                    if earlier.beforeReply && sample.beforeReply { early += 1 }
                    let lines = run.history(sample.id).components(separatedBy: "\n")
                    XCTAssertEqual(lines.count, Study.ReplayVersion.allCases.count)
                    for (line, setting) in zip(lines, settings) {
                        let answer = try XCTUnwrap(setting.samples.first { $0.id == sample.id })
                        XCTAssertTrue(line.hasPrefix(setting.version.rawValue))
                        XCTAssertTrue(line.contains(answer.grade.rawValue))
                        if let opening = answer.opening { XCTAssertTrue(line.hasSuffix("\(opening) ms")) }
                        else { XCTAssertFalse(line.contains(" ms")) }
                    }
                }
            }
            let both = Study.interviewOverlap(topic)
            XCTAssertEqual(both.useful, useful)
            XCTAssertEqual(both.fast, fast)
            XCTAssertEqual(both.early, early)
        }
    }

    func testPublishedBreakdownAccountsForAllOpportunitiesExactlyOnce() {
        for version in Study.ReplayVersion.allCases {
            let runs = Study.interviews.filter { $0.version == version }
            let samples = runs.flatMap(\.samples)
            let result = Study.InterviewScore(samples: samples)
            let counts = Dictionary(grouping: samples, by: \.deadline).mapValues(\.count)
            XCTAssertEqual(samples.count, 220)
            let totals: [Int] = switch version {
            case .before: [124, 12, 1, 16, 91, 16, 96, 1]
            case .trial: [183, 12, 4, 0, 168, 11, 37, 1]
            case .after: [162, 9, 3, 0, 155, 4, 58, 0]
            }
            XCTAssertEqual([result.useful.count, result.early, counts[.ready, default: 0], counts[.request, default: 0],
                            counts[.text, default: 0], counts[.opening, default: 0], counts[.quality, default: 0],
                            samples.filter { $0.grade == .unsupported }.count], totals)
            XCTAssertFalse(runs.contains { $0.score(.all).meetsGoal })
        }
    }

    func testInterviewExportRetainsGradesMissesAndAllPerRunControls() throws {
        let lines = Study.interviewCSV.split(separator: "\n")
        XCTAssertEqual(lines.count, 661)
        let header = try XCTUnwrap(lines.first).split(separator: ",")
        XCTAssertEqual(header.count, 19)
        let questions = Study.interviews.flatMap { run in run.samples.map { (run, $0) } }
        for (line, pair) in zip(lines.dropFirst(), questions) {
            let (run, sample) = pair
            let values = line.split(separator: ",", omittingEmptySubsequences: false)
            XCTAssertEqual(values.count, header.count)
            let fields = Dictionary(uniqueKeysWithValues: zip(header, values))
            XCTAssertEqual(fields["version"], Substring(run.version.rawValue))
            XCTAssertEqual(fields["effort"], Substring(run.effort.rawValue))
            XCTAssertEqual(fields["case"], Substring(sample.id.rawValue))
            XCTAssertEqual(fields["grade"], Substring(sample.grade.rawValue))
            XCTAssertEqual(fields["stage_at_800_ms"], Substring(sample.deadline.rawValue))
            XCTAssertEqual(fields["opening_ms"].flatMap { Int($0) }, sample.opening)
            XCTAssertEqual(fields["useful_under_800_ms"], sample.fast ? "1" : "0")
            XCTAssertEqual(fields["useful_before_reply"], sample.beforeReply ? "1" : "0")
            XCTAssertEqual(fields["run_checks"].flatMap { Int($0) }, run.checks)
            XCTAssertEqual(fields["run_correction_ms"].flatMap { Int($0) }, run.correctionMS)
            XCTAssertEqual(fields["run_unwanted"].flatMap { Int($0) }, run.unwanted)
        }
    }
}
