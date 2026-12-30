import Sparkle
import XCTest
@testable import Toolbox

final class AppUpdatesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testSparkleComparesPublishedVersionsNumerically() {
        let comparator = SUStandardVersionComparator()
        XCTAssertEqual(comparator.compareVersion("0.9.9", toVersion: "0.10.0"), .orderedAscending)
        XCTAssertEqual(comparator.compareVersion("1.2.10", toVersion: "1.2.9"), .orderedDescending)
        XCTAssertEqual(comparator.compareVersion("2.0.0", toVersion: "1.99.99"), .orderedDescending)
        XCTAssertEqual(comparator.compareVersion(AppVersion.current, toVersion: AppVersion.current), .orderedSame)
    }

    func testLaunchIsOptInAndCanBeDisabledAgain() throws {
        let defaults = try makeScratchDefaults()
        let schedule = UpdateSchedule(defaults: defaults)
        XCTAssertFalse(schedule.begin(automatic: true, now: now))
        defaults.set(true, forKey: UpdateSchedule.enabledKey)
        XCTAssertTrue(schedule.begin(automatic: true, now: now))
        defaults.set(false, forKey: UpdateSchedule.enabledKey)
        XCTAssertFalse(schedule.begin(automatic: true, now: now.addingTimeInterval(90_000)))
    }

    func testAttemptCountsAcrossLaunchesEvenWhenTheRequestFails() throws {
        let defaults = try makeScratchDefaults()
        defaults.set(true, forKey: UpdateSchedule.enabledKey)
        XCTAssertTrue(UpdateSchedule(defaults: defaults).begin(automatic: true, now: now))
        let next = UpdateSchedule(defaults: defaults)
        XCTAssertFalse(next.begin(automatic: true, now: now.addingTimeInterval(-60)))
        XCTAssertFalse(next.begin(automatic: true, now: now.addingTimeInterval(86_399)))
        XCTAssertTrue(next.begin(automatic: true, now: now.addingTimeInterval(86_400)))
    }

    func testManualChecksAlwaysWorkAndAvoidRedundantLaunchCheck() throws {
        let defaults = try makeScratchDefaults()
        let schedule = UpdateSchedule(defaults: defaults)
        XCTAssertTrue(schedule.begin(automatic: false, now: now))
        defaults.set(true, forKey: UpdateSchedule.enabledKey)
        XCTAssertTrue(schedule.begin(automatic: false, now: now.addingTimeInterval(10)))
        XCTAssertFalse(schedule.begin(automatic: true, now: now.addingTimeInterval(86_400)))
    }

    @MainActor
    func testCheckAndInstallFailuresAreDistinguishedFromNormalOutcomes() {
        func level(_ code: SUError, foundUpdate: Bool = false) -> LogLevel {
            AppUpdates.failureLevel(NSError(domain: SUSparkleErrorDomain, code: Int(code.rawValue)), foundUpdate: foundUpdate)
        }
        XCTAssertEqual(level(.noUpdateError), .info)
        XCTAssertEqual(level(.installationCanceledError), .info)
        XCTAssertEqual(level(.appcastError), .warning)
        XCTAssertEqual(level(.appcastParseError), .warning)
        XCTAssertEqual(level(.downloadError), .warning)
        XCTAssertEqual(level(.downloadError, foundUpdate: true), .error)
        XCTAssertEqual(level(.signatureError), .error)
        XCTAssertEqual(level(.validationError), .error)
        XCTAssertEqual(level(.installationError), .error)
    }
}
