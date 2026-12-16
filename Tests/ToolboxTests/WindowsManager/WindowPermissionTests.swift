import XCTest
@testable import Toolbox

final class WindowPermissionTests: XCTestCase {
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
            XCTAssertTrue(WindowAccess.instructions.contains("Choose Apps"))
        }
    }
    @MainActor func testRepeatedAccessClicksOpenTheRightPaneEvenWithoutAnotherPrompt() async {
        let model = WindowsManagerModel()
        var destinations: [URL] = []
        for _ in 0..<2 {
            model.requestAccess(prompt: {}, open: { destinations.append($0); return true })
        }
        XCTAssertEqual(destinations.map(\.absoluteString), Array(repeating:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility", count: 2))
    }
}
