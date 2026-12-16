import XCTest
@testable import Toolbox

final class WindowsManagerTests: XCTestCase {
    @MainActor func testToolOpensInsideMac() throws {
        let id = "Mac/Windows Manager"
        let tool = try XCTUnwrap(ToolCatalog.tool(id: id))
        XCTAssertEqual(tool.input, .mac(.windowsManager))
        XCTAssertTrue(tool.isImplemented)
        XCTAssertEqual(AppState(arguments: ["Toolbox", "--page", id]).page, .tool(tool))
    }

    @MainActor func testClosedAppIsClearedAndToolboxCannotTargetItself() {
        XCTAssertNil(WindowOwner(running: .current))
        let model = WindowsManagerModel()
        model.selectedApp = WindowOwner(pid: -1, bundle: "test.closed", name: "Closed")
        model.refreshControls()
        XCTAssertNil(model.selectedApp)
        XCTAssertEqual(model.guide, "That app closed. Choose another app.")
        XCTAssertFalse(model.apps.contains { $0.pid == ProcessInfo.processInfo.processIdentifier })
    }

    func testPickedAppDoesNotHaveToBecomeFrontmost() {
        let target = WindowOwner(pid: 11, bundle: "example", name: "Example")
        let screens = WindowScreens(primaryHeight: 900, frames: [])
        let selection = WindowSelection(owner: target, screens: screens, foregroundPID: 33)
        XCTAssertTrue(selection.stillTargets(target, frontmostPID: 33))
        XCTAssertFalse(selection.stillTargets(target, frontmostPID: 44))
        XCTAssertFalse(selection.stillTargets(target, frontmostPID: nil))
        let replacement = WindowOwner(pid: 22, bundle: target.bundle, name: target.name)
        XCTAssertFalse(selection.stillTargets(replacement, frontmostPID: 33))
    }

    func testMenuCommandRequiresTheSameForegroundApp() {
        let target = WindowOwner(pid: 11, bundle: "example", name: "Example")
        let screens = WindowScreens(primaryHeight: 900, frames: [])
        let menu = WindowSelection(owner: target, screens: screens, foregroundPID: target.pid)
        XCTAssertTrue(menu.stillTargets(target, frontmostPID: target.pid))
        XCTAssertFalse(menu.stillTargets(target, frontmostPID: 33))
        let unknown = WindowSelection(owner: target, screens: screens, foregroundPID: nil)
        XCTAssertFalse(unknown.stillTargets(target, frontmostPID: nil))
    }

    func testPageOffersEveryLayoutOnce() {
        let primary = WindowCommand.controls.compactMap { command -> WindowLayout? in
            if case let .place(layout, _) = command { return layout }
            return nil
        }
        let layouts = primary + WindowLayout.groups.flatMap { $0 }
        XCTAssertEqual(Set(layouts), Set(WindowLayout.allCases))
        XCTAssertEqual(layouts.count, WindowLayout.allCases.count)
        XCTAssertEqual(WindowCommand.preview.title, "Preview Target")
    }

    @MainActor func testSessionStartsWithEdgesOffAndPauseCanBeReversed() {
        let model = WindowsManagerModel()
        XCTAssertFalse(model.edgeSnapping)
        XCTAssertFalse(model.paused)
        model.togglePause()
        XCTAssertTrue(model.paused)
        model.togglePause()
        XCTAssertFalse(model.paused)
    }

    @MainActor func testChoosingAnAppGivesLayoutGuidanceBeforeAnyAction() {
        let model = WindowsManagerModel()
        let window = WindowOwner(pid: -1, bundle: "", name: "Example")
        model.choose(window)
        XCTAssertTrue(model.guide.contains("Preview Target"))
        model.choose(nil)
        XCTAssertTrue(model.guide.contains("Choose the app"))
    }

    func testBlockedActionDoesNotReferToFeaturePermissionControls() {
        let message = WindowActionFailure.permission.userMessage
        XCTAssertTrue(message.contains("Toolbox"))
        XCTAssertFalse(message.contains("Recheck"))
        XCTAssertFalse(message.contains("Settings"))
    }
}
