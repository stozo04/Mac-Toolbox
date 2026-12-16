import ApplicationServices
import XCTest
@testable import Toolbox

final class WindowPermissionTests: XCTestCase {
    func testExistingAppPermissionDoesNotRequireAnotherGrant() {
        let access = WindowAccess.current(for: "sample", canControl: { $0 == "sample" }, toolboxGranted: {
            XCTFail("An existing app permission is sufficient")
            return false
        })
        XCTAssertEqual(access, .allowed)
        for state in [access, .appUnavailable, .toolboxUnavailable, .noSelection] {
            XCTAssertFalse(state.explanation.contains("Request Access"))
        }
    }

    func testSharedGrantNeverExpandsToAnUnapprovedApp() {
        let allowed = WindowAccess.current(for: "one", canControl: { $0 == "one" }, toolboxGranted: { true })
        XCTAssertEqual(allowed, .allowed)
        let other = WindowAccess.current(for: "two", canControl: { $0 == "one" }, toolboxGranted: { true })
        XCTAssertEqual(other, .appUnavailable)
        let unavailable = WindowAccess.current(for: "one", canControl: { _ in false }, toolboxGranted: { false })
        XCTAssertEqual(unavailable, .toolboxUnavailable)
        XCTAssertFalse(unavailable.explanation.contains("Request Access"))
    }

    #if compiler(>=6.4)
    @available(macOS 27.3, *)
    func testControlCheckOnlyReadsAccessForSelectedApp() {
        var calls = 0
        for granted in [false, true] {
            let result = AccessibilityAccess.canControl("sample.app") { query in
                calls += 1
                let options = query as NSDictionary
                XCTAssertEqual(options[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String] as? Bool, false)
                XCTAssertEqual(options[kAXTrustedCheckOptionTargetBundleIdentifier as String] as? String, "sample.app")
                return granted
            }
            XCTAssertEqual(result, granted)
        }
        XCTAssertEqual(calls, 2)
    }
    #endif

    func testSwitchingAppsIsNotRevocation() {
        var history = WindowPermissionHistory()
        XCTAssertFalse(history.changed("browser", allowed: true))
        XCTAssertFalse(history.changed("file-manager", allowed: false))
        XCTAssertTrue(history.changed("browser", allowed: false))
        XCTAssertTrue(history.changed("browser", allowed: true))
    }
    func testPermissionGuidanceMatchesNewSystemPane() {
        if #available(macOS 27.3, *) {
            XCTAssertTrue(WindowAccess.instructions.contains("System & App Protection Override"))
            XCTAssertFalse(WindowAccess.instructions.contains("Choose Apps"))
            XCTAssertTrue(WindowAccess.instructions.contains("Toolbox"))
        }
    }
    @MainActor func testOpeningSettingsNeverRequestsAnotherGrant() async {
        let model = WindowsManagerModel()
        var destinations: [URL] = []
        for _ in 0..<2 {
            model.openSettings(open: { destinations.append($0); return true })
        }
        XCTAssertEqual(destinations.map(\.absoluteString), Array(repeating:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility", count: 2))
    }
}
