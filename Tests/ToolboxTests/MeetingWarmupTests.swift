import Foundation
import XCTest
@testable import Toolbox

final class MeetingWarmupTests: XCTestCase {
    private let time = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ seconds: Double, milliseconds: String, level: LogLevel = .info, category: String = "meeting",
                       message: String = "Prepared NVIDIA speech before capture") -> LogEvent {
        LogEvent(timestamp: time.addingTimeInterval(seconds), level: level, category: category, message: message,
                 metadata: ["elapsed_ms": milliseconds], appVersion: "dev", osVersion: "macOS", installID: "i", sessionID: "s")
    }

    @MainActor func testRestoresLastManualSuccessWithoutWarmingOrRewritingSettings() async throws {
        let files = try meetingFiles()
        let logs = try LogStore(at: files.root.appendingPathComponent("logs.sqlite"))
        try files.store(MeetingSettings(nvidia: true), in: "settings.json")
        let settings = files.root.appendingPathComponent("settings.json")
        let before = try Data(contentsOf: settings)
        try logs.append(event(0, milliseconds: "724"))
        try logs.append(event(0, milliseconds: "740"))
        try logs.append(event(-60, milliseconds: "800"))
        try logs.append(event(30, milliseconds: "84", level: .error))
        try logs.append(event(60, milliseconds: "8", category: "other"))
        try logs.append(event(90, milliseconds: "669", message: "Loaded transcription engine"))
        let model = MeetingModel(files: files, logStore: logs)
        await model.open(registerQuit: false)
        let last = try XCTUnwrap(model.library.settings.lastWarmup)
        XCTAssertEqual(last.date, time)
        XCTAssertEqual(last.milliseconds, 740)
        XCTAssertTrue(last.summary.contains("740 ms"))
        XCTAssertTrue(last.summary.contains(time.formatted(date: .abbreviated, time: .shortened)))
        XCTAssertFalse(model.warm)
        XCTAssertFalse(model.warming)
        XCTAssertEqual(model.warmupStatus, .missing)
        XCTAssertEqual(try Data(contentsOf: settings), before)
    }

    @MainActor func testRememberedSuccessSurvivesSettingsChangesAndCancelledWarmup() async throws {
        let files = try meetingFiles()
        let logs = try LogStore(at: files.root.appendingPathComponent("logs.sqlite"))
        let first = MeetingModel(files: files, logStore: logs)
        await first.open(registerQuit: false)
        XCTAssertNil(first.library.settings.lastWarmup)
        first.library.settings.nvidia = true
        let stamp = MeetingWarmupRecord(date: time, milliseconds: 627)
        first.library.settings.lastWarmup = stamp
        first.library.settings.labelSpeakers.toggle()
        first.prepareSpeech()
        XCTAssertEqual(first.warmupStatus, .warming)
        await first.clearWarmup().value
        XCTAssertFalse(first.warm)
        XCTAssertEqual(first.library.settings.lastWarmup, stamp)
        try logs.append(event(-120, milliseconds: "730"))
        let second = MeetingModel(files: files, logStore: logs)
        await second.open(registerQuit: false)
        XCTAssertEqual(second.library.settings.lastWarmup, stamp)
        XCTAssertFalse(second.warm)
        XCTAssertFalse(second.warming)
    }

    @MainActor func testNoLogAndUnusableTimingMetadata() async throws {
        let files = try meetingFiles()
        let logs = try LogStore(at: files.root.appendingPathComponent("logs.sqlite"))
        let empty = await MeetingWarmupRecord.previous(in: logs, metrics: .init())
        XCTAssertNil(empty)
        try logs.append(event(0, milliseconds: "n/a"))
        let previous = await MeetingWarmupRecord.previous(in: logs, metrics: .init())
        XCTAssertEqual(previous?.date, time)
        XCTAssertNil(previous?.milliseconds)
        XCTAssertFalse(try XCTUnwrap(previous).summary.contains(" ms"))
    }
}
