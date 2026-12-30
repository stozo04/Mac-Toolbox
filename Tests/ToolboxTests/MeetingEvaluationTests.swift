import XCTest
@testable import Toolbox

final class MeetingEvaluationTests: XCTestCase {
    private typealias Study = MeetingEvaluation

    func testEverySettingUsesTheSameFivePairedCasesExactlyOnce() throws {
        let groups = Study.series
        XCTAssertEqual(groups.count, 11)
        XCTAssertEqual(Set(groups.map(\.id)).count, groups.count)
        XCTAssertEqual(Set(groups.filter { $0.model == .astra }.map(\.effort)), [.low, .medium, .high, .xhigh, .max])
        XCTAssertEqual(Set(groups.filter { $0.model == .luna }.map(\.effort)), [.off, .low, .medium, .high, .xhigh, .max])
        for group in groups {
            XCTAssertEqual(group.samples.map(\.id), Study.Question.allCases)
            for row in group.samples {
                XCTAssertGreaterThan(row.times.headers, 0)
                XCTAssertLessThanOrEqual(row.times.headers, row.times.first)
                XCTAssertLessThanOrEqual(row.times.first, row.times.opening)
                XCTAssertLessThanOrEqual(row.times.opening, row.times.complete)
                XCTAssertGreaterThanOrEqual(row.words, 6)
                XCTAssertGreaterThan(row.deltas, 0)
                XCTAssertGreaterThan(row.projected, 1_000)
            }
        }
        XCTAssertEqual(groups.flatMap(\.samples).map(\.run).sorted(), Array(1...55))
        XCTAssertEqual(groups.flatMap(\.samples).filter(\.checkName).count, 4)
        XCTAssertEqual(groups.flatMap(\.samples).filter(\.usesDigits).count, 16)
        XCTAssertEqual(groups.flatMap(\.samples).filter { $0.citations > 0 }.count, 54)
        XCTAssertTrue(groups.flatMap(\.samples).allSatisfy { (0...4).contains($0.citations) })
        XCTAssertEqual(groups.flatMap(\.samples).filter { $0.words < 70 }.count, 34)
        XCTAssertEqual(try Study.Question.allCases.map(\.baseline.speechToOpening).sorted().element(at: 2), 2_991)
    }

    func testOnlyTheFourFlaggedRepliesHaveEmployerDetails() throws {
        let files = try meetingFiles()
        let samples = Study.series.flatMap(\.samples)
        let reviews = samples.compactMap { Study.NameCheck(sample: $0, files: files) }
        XCTAssertEqual(reviews.map(\.id).sorted(), [1, 15, 16, 22])
        XCTAssertTrue(reviews.allSatisfy { $0.employer == nil })
        XCTAssertEqual(samples.filter(\.checkName).map(\.id), [.d, .c, .d, .d])
        XCTAssertTrue(samples.filter(\.checkName).allSatisfy { $0.citations == 1 })
        XCTAssertTrue(Study.Column.flags.help.contains("one reply"))
        XCTAssertTrue(Study.Column.flags.help.contains("two employer names"))
        XCTAssertTrue(Study.NameCheck.reason.contains("source 35"))
        XCTAssertTrue(Study.NameCheck.reason.contains("13 other approved sources"))
    }

    #if DEBUG
    func testPreviewLabelIsLocalToTheProfileAndNeverEntersExports() throws {
        let files = try meetingFiles()
        let other = try meetingFiles()
        let url = files.root.appendingPathComponent(Study.NameCheck.labelFile)
        let label = "Cedar Rail"
        let samples = Study.series.flatMap(\.samples)
        try MeetingFiles.write(Data(label.utf8), to: url)
        let reviews = samples.compactMap { Study.NameCheck(sample: $0, files: files) }
        XCTAssertEqual(reviews.compactMap(\.employer), Array(repeating: label, count: 4))
        XCTAssertTrue(samples.allSatisfy { Study.NameCheck(sample: $0, files: other)?.employer == nil })
        XCTAssertTrue(MeetingEvalsView.Page.allCases.allSatisfy { !$0.export().contains(label) })
        XCTAssertFalse(Study.Column.flags.help.contains(label))
        let flagged = try XCTUnwrap(samples.first(where: \.checkName))
        for invalid in ["", "Two\nLines", "invalid@label", String(repeating: "A", count: 257)] {
            try MeetingFiles.write(Data(invalid.utf8), to: url)
            let detail = try XCTUnwrap(Study.NameCheck(sample: flagged, files: files))
            XCTAssertNil(detail.employer)
        }
    }
    #endif

    func testEveryTableHasDistinctColumnHelpAndKeepsTheRightClock() {
        let summary: [Study.Column] = [.model, .median(.request), .slowest(.request), .within(.request), .short, .flags]
        let tables = [summary, Study.Column.samples, Study.Column.speech, Study.Column.live]
        XCTAssertEqual(tables.map(\.count), [6, 9, 7, 6])
        for columns in tables {
            XCTAssertEqual(Set(columns.map(\.id)).count, columns.count)
            XCTAssertTrue(columns.allSatisfy { !$0.help.isEmpty && !$0.example.isEmpty })
        }
        for clock in Study.Clock.allCases {
            let timed: [Study.Column] = [.median(clock), .slowest(clock), .within(clock)]
            XCTAssertTrue(timed.allSatisfy { $0.help.contains(clock.start) })
        }
        XCTAssertNotEqual(Study.Clock.request.start, Study.Clock.speech.start)
    }

    func testShortCountsWholeRepliesBelowSeventyAndTimingCountsExactlyOneSecond() throws {
        let all = Study.series.flatMap(\.samples)
        XCTAssertTrue(try XCTUnwrap(all.first(where: { $0.words == 69 })).isShort)
        XCTAssertFalse(try XCTUnwrap(all.first(where: { $0.words == 70 })).isShort)
        XCTAssertTrue(Study.Column.short.help.contains("fewer than 70 words"))
        let sample = Study.Sample(id: .a, run: 0, times: .init(headers: 350, first: 565, opening: 1_000, complete: 2_500),
                                  words: 10, deltas: 5, citations: 1, usesDigits: false, checkName: false)
        XCTAssertTrue(sample.withinSecond(Study.Clock.request.timing))
        XCTAssertFalse(sample.withinSecond(Study.Clock.speech.timing))
        XCTAssertEqual(all.filter(\.isShort).count, 34)
    }

    func testMediansUsePairedDelaysAndShowTheDifferenceBetweenTiedSettings() throws {
        let fast = try XCTUnwrap(Study.series.first { $0.model == .luna && $0.effort == .off })
        let light = try XCTUnwrap(Study.series.first { $0.model == .luna && $0.effort == .low })
        let original = try XCTUnwrap(Study.series.first { $0.model == .astra && $0.effort == .low })
        XCTAssertEqual(fast.median(\.times.opening), 1_058)
        XCTAssertEqual(light.median(\.times.opening), fast.median(\.times.opening))
        XCTAssertEqual(fast.worst(\.times.opening), 1_419)
        XCTAssertEqual(light.worst(\.times.opening), 3_045)
        XCTAssertEqual(fast.withinSecond(\.times.opening), 1)
        XCTAssertEqual(fast.withinSecond(\.projected), 0)
        XCTAssertEqual(fast.median(\.projected), 1_819)
        XCTAssertEqual(fast.concise, 1)
        XCTAssertEqual(original.median(\.times.opening), 2_020)
        XCTAssertEqual(original.median(\.projected), 2_781)
        XCTAssertEqual(original.concise, 5)
    }

    func testOfflineExportsIncludeOnlyPublicLabelsAndNumbers() throws {
        let rows = MeetingEvalsView.Page.models.export().split(separator: "\n").dropFirst()
        XCTAssertEqual(rows.count, 55)
        for line in rows {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            XCTAssertEqual(fields.count, 18)
            XCTAssertNotNil(Study.Model(rawValue: try fields.element(at: 0)))
            XCTAssertNotNil(MeetingEffort(rawValue: try fields.element(at: 1)))
            XCTAssertNotNil(Study.Question(rawValue: try fields.element(at: 2)))
            XCTAssertTrue(fields.dropFirst(3).allSatisfy { Int($0) != nil })
        }
        let speech = MeetingEvalsView.Page.speech.export().split(separator: "\n").dropFirst()
        XCTAssertEqual(speech.count, 7)
        XCTAssertTrue(speech.allSatisfy { $0.split(separator: ",").compactMap { Int($0) }.count == 8 })
        XCTAssertEqual(Study.speech.filter { $0.cut == 0 && $0.split == 0 && $0.early == 0 }.map(\.id), [600, 720])
        XCTAssertEqual(Study.speech.first { $0.id == 440 }?.cut, 7)
        let guide = MeetingEvalsView.Page.method.export()
        XCTAssertEqual(Study.questions.count, 5)
        XCTAssertTrue(Study.questions.allSatisfy { guide.contains($0) })
        XCTAssertTrue(guide.contains("hill climbing"))
    }
}

extension MeetingPlanFixture {
    static var effortCatalog: Data {
        Data("""
        {"models":[
          {"slug":"gpt-6-luna","display_name":"GPT-6 Luna","visibility":"list","default_reasoning_level":"medium",
           "service_tiers":[{"id":"priority","name":"Fast"}],"additional_speed_tiers":["fast"],
           "supported_reasoning_levels":[{"effort":"max"},{"effort":"xhigh"},{"effort":"high"},{"effort":"medium"},{"effort":"low"}]},
          {"slug":"gpt-6.3-astra","display_name":"GPT-6.3 Astra","visibility":"list","default_reasoning_level":"high",
           "service_tiers":[{"id":"priority","name":"Fast"}],"additional_speed_tiers":["fast"],
           "supported_reasoning_levels":[{"effort":"medium"},{"effort":"low"},{"effort":"high"},{"effort":"xhigh"},{"effort":"max"},{"effort":"low"},{"effort":"future"}]},
          {"slug":"demo","visibility":"list","supported_reasoning_levels":[{"effort":"minimal"},{"effort":"high"}],"default_reasoning_level":"high"},
          {"slug":"legacy","visibility":"list"}
        ]}
        """.utf8)
    }
}

final class MeetingEffortTests: XCTestCase {
    @MainActor func testFastConsentCannotFollowSettingsToAnotherAccount() async throws {
        let fixture = MeetingPlanFixture()
        fixture.testModels = MeetingPlanFixture.effortCatalog
        let files = try meetingFiles()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        try await waitUntil("first test account ready") { model.login == nil }
        model.selectFastMode(true)
        XCTAssertEqual(model.plan.liveTier, .priority)

        // A disconnect can succeed while settings are read-only. Restore
        // the stale file with a different registered account on next open.
        try files.store([fixture.second], in: "accounts.json")
        try fixture.save(fixture.second)
        let next = MeetingModel(files: files, planServices: fixture.services)
        await next.open(registerQuit: false)
        try await waitUntil("second test account ready") { next.login == nil }
        XCTAssertEqual(next.plan.account, fixture.second)
        XCTAssertEqual(next.plan.selected, model.plan.selected)
        XCTAssertNil(next.plan.liveTier)
        XCTAssertTrue(next.plan.fastLiveModels.isEmpty)
    }

    func testFastRequiresAnExplicitRecognizedTierFromTheModelCatalog() throws {
        for tier in [#"{"name":"Fast"}"#, #"[{"id":null}]"#, #"[{"name":"Fast","id":"unknown"}]"#, #"[{"id":"ultrafast"}]"#, #"[{"id":4}]"#] {
            let json = #"{"slug":"demo","visibility":"list","service_tiers":\#(tier),"additional_speed_tiers":["fast"]}"#
            let model = try JSONDecoder().decode(MeetingModelChoice.self, from: Data(json.utf8))
            XCTAssertNil(model.fastTier)
        }
    }

    @MainActor func testValidatedModelControlsEffortAndRemembersSeparateChoices() async throws {
        let fixture = MeetingPlanFixture()
        fixture.testModels = MeetingPlanFixture.effortCatalog
        let files = try meetingFiles()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        let model = MeetingModel(files: files, planServices: fixture.services)
        model.selectLiveEffort(.high)
        XCTAssertNil(model.plan.liveEffort)
        XCTAssertNil(model.library.settings.preferredLiveEfforts)
        await model.open(registerQuit: false)
        try await waitUntil("catalog verified") { model.login == nil }
        XCTAssertEqual(model.plan.selected, "gpt-6.3-astra")
        XCTAssertEqual(model.plan.selectedModel?.efforts, [.low, .medium, .high, .xhigh, .max])
        XCTAssertEqual(model.plan.liveEffort, .low)
        XCTAssertNil(model.plan.liveTier)
        model.selectFastMode(true)
        XCTAssertEqual(model.plan.liveTier, .priority)
        model.selectLiveEffort(.off)
        XCTAssertEqual(model.plan.liveEffort, .low)
        model.selectLiveEffort(.high)
        model.selectChatModel("gpt-6-luna")
        XCTAssertNil(model.plan.liveTier)
        model.selectFastMode(true)
        XCTAssertEqual(model.plan.liveTier, .priority)
        model.selectFastMode(false)
        XCTAssertNil(model.plan.liveTier)
        XCTAssertEqual(model.plan.selectedModel?.efforts, [.off, .low, .medium, .high, .xhigh, .max])
        XCTAssertEqual(model.plan.liveEffort, .off)
        model.selectLiveEffort(.medium)
        model.selectChatModel("demo")
        XCTAssertEqual(model.plan.liveEffort, .high)
        XCTAssertEqual(model.plan.selectedModel?.efforts, [.minimal, .high])
        model.selectChatModel("legacy")
        model.selectFastMode(true)
        XCTAssertNil(model.plan.liveTier)
        XCTAssertNil(model.plan.liveEffort)
        model.selectLiveEffort(.low)
        XCTAssertNil(model.plan.livePreferences["legacy"])
        model.selectChatModel("gpt-6-luna")
        await model.library.flush()
        let next = MeetingModel(files: files, planServices: fixture.services)
        await next.open(registerQuit: false)
        try await waitUntil("choices restored") { next.login == nil }
        XCTAssertEqual(next.plan.selected, "gpt-6-luna")
        XCTAssertEqual(next.plan.liveEffort, .medium)
        XCTAssertNil(next.plan.liveTier)
        next.selectChatModel("gpt-6.3-astra")
        XCTAssertEqual(next.plan.liveTier, .priority)
        XCTAssertEqual(next.plan.liveEffort, .high)
        XCTAssertNil(next.coach.live)
        XCTAssertFalse(next.coach.automatic)
        XCTAssertTrue(next.coach.shared.isEmpty)
        next.performance.recordProcessing(.fast, fastRequested: true, request: 1)
        next.performance.recordProcessing(.standard, fastRequested: true, request: 2)
        XCTAssertEqual(next.performance.processing.requested, 2)
        next.connect(fixture.first, disconnect: true)
        try await waitUntil("choices cleared") { next.login == nil }
        XCTAssertEqual(next.performance.processing, MeetingProcessingCounts())
        XCTAssertTrue(next.plan.livePreferences.isEmpty)
        XCTAssertNil(next.library.settings.preferredLiveEfforts)
        XCTAssertNil(next.library.settings.fastOptIn)
        XCTAssertTrue(next.plan.fastLiveModels.isEmpty)
        XCTAssertNil(next.plan.liveTier)
        XCTAssertNil(next.plan.liveEffort)
    }

    func testChangedCatalogCannotResendAnUnsupportedEffort() throws {
        let json = #"{"slug":"gpt-6.3-astra","visibility":"list","default_reasoning_level":"medium","supported_reasoning_levels":[{"effort":"medium"},{"effort":"unknown"}]}"#
        let choice = try JSONDecoder().decode(MeetingModelChoice.self, from: Data(json.utf8))
        XCTAssertEqual(choice.efforts, [.medium])
        XCTAssertEqual(choice.liveEffort(preference: "max"), .medium)
        XCTAssertEqual(choice.liveEffort(preference: "future"), .medium)
        let noChoice = MeetingLiveInput(model: "legacy", prefix: "{}", parent: nil, turn: nil, effort: nil)
        XCTAssertFalse(try noChoice.payload(socket: true).contains("reasoning"))
        XCTAssertFalse(try noChoice.payload(socket: false).contains("reasoning"))
    }
}
