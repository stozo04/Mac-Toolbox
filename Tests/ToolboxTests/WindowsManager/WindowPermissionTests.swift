import ApplicationServices
import XCTest
@testable import Toolbox

final class WindowPermissionTests: XCTestCase {
    func testEmptyTargetNeverAsksForControl() {
        XCTAssertFalse(AccessibilityAccess.canControl("") { _ in
            XCTFail("No target was chosen")
            return true
        })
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

    @available(macOS 27.3, *)
    func testNoActionRequestsBlanketControl() {
        XCTAssertFalse(AccessibilityAccess.canControl(kAXTrustedCheckTargetAllApplications as String) { _ in
            XCTFail("Only individual targets are valid")
            return true
        })
    }

    @available(macOS 27.3, *)
    func testOneGrantDoesNotAuthorizeAnotherApp() {
        func allowed(_ query: CFDictionary) -> Bool {
            let options = query as NSDictionary
            return options[kAXTrustedCheckOptionTargetBundleIdentifier as String] as? String == "one"
        }
        XCTAssertTrue(AccessibilityAccess.canControl("one", check: allowed))
        XCTAssertFalse(AccessibilityAccess.canControl("two", check: allowed))
    }
    #endif

    func testSwitchingAppsIsNotRevocation() {
        var history = WindowPermissionHistory()
        XCTAssertFalse(history.changed("browser", allowed: true))
        XCTAssertFalse(history.changed("file-manager", allowed: false))
        XCTAssertTrue(history.changed("browser", allowed: false))
        XCTAssertTrue(history.changed("browser", allowed: true))
    }
}
