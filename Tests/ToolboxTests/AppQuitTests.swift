import AppKit
import SwiftUI
import XCTest
@testable import Toolbox

@MainActor
final class AppQuitTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        windows.forEach { $0.close() }
        windows = []
        try await super.tearDown()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        return window
    }

    func testASheetIsEndedSoTheQuitCanReachTheAppDelegate() async throws {
        let window = makeWindow()
        window.beginSheet(makeWindow(), completionHandler: nil)
        try await waitUntil("the sheet is attached") { window.attachedSheet != nil }

        XCTAssertEqual(AppQuit.endSheets(in: [window]), 1)
        try await waitUntil("the sheet is gone") { window.attachedSheet == nil }
    }

    func testASheetOnASheetIsEndedToo() async throws {
        let window = makeWindow()
        let sheet = makeWindow()
        window.beginSheet(sheet, completionHandler: nil)
        try await waitUntil("the sheet is attached") { window.attachedSheet != nil }
        sheet.beginSheet(makeWindow(), completionHandler: nil)
        try await waitUntil("the inner sheet is attached") { sheet.attachedSheet != nil }

        XCTAssertEqual(AppQuit.endSheets(in: windows), 2)
        try await waitUntil("both sheets are gone") { window.attachedSheet == nil && sheet.attachedSheet == nil }
    }

    private func hostingWindow(_ view: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view.frame(width: 300, height: 200)))
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.orderFront(nil)
        return window
    }

    func testASwiftUISheetIsEnded() async throws {
        let window = hostingWindow(Text("Vault").sheet(isPresented: .constant(true)) { Text("Details") })
        try await waitUntil("the sheet is attached") { window.attachedSheet != nil }

        XCTAssertEqual(AppQuit.endSheets(in: [window]), 1)
        XCTAssertNil(window.attachedSheet)
    }

    func testEndingAConfirmationDialogDoesNotRunItsDestructiveButton() async throws {
        let deleted = Locked(false)
        let window = hostingWindow(Text("Vault").confirmationDialog("Delete?", isPresented: .constant(true)) {
            Button("Delete", role: .destructive) { deleted.set(true) }
        })
        try await waitUntil("the dialog is attached") { window.attachedSheet != nil }

        XCTAssertEqual(AppQuit.endSheets(in: [window]), 1)
        XCTAssertNil(window.attachedSheet)
        XCTAssertFalse(deleted.value)
    }

    func testQuitWithASheetOpenClosesItAndAsksTheAppDelegate() async throws {
        let shown = SheetFlag()
        let window = hostingWindow(QuitClosableSheetHost(flag: shown))
        try await waitUntil("the sheet is attached") { window.attachedSheet != nil }
        let recorder = TerminationRecorder()
        let appDelegate = NSApplication.shared.delegate
        NSApplication.shared.delegate = recorder
        defer { NSApplication.shared.delegate = appDelegate }

        quitFromTheRunLoop()

        try await waitUntil("the app delegate's late answer reaches AppKit") { recorder.answered }
        XCTAssertFalse(shown.isShown)
        XCTAssertNil(window.attachedSheet)
    }

    func testClosingSheetsClearsTheirBindingBeforeAppKitEndsThem() async throws {
        let shown = SheetFlag()
        let window = hostingWindow(QuitClosableSheetHost(flag: shown))
        try await waitUntil("the sheet is attached") { window.attachedSheet != nil }

        XCTAssertGreaterThanOrEqual(AppQuit.closeSheets(in: .shared), 1)
        XCTAssertFalse(shown.isShown)
        XCTAssertNil(window.attachedSheet)
    }

    /// AppKit calls `terminate` from an event, not from a Swift task, and waits there for the app delegate's late answer.
    private func quitFromTheRunLoop() {
        let quit = Timer(timeInterval: 0, repeats: false) { _ in
            MainActor.assumeIsolated {
                AppQuit.terminate(.shared) { NSApplication.shared.terminate(nil) }
            }
        }
        RunLoop.main.add(quit, forMode: .common)
    }

    func testAConfirmationDialogEndedForQuitStaysClosed() async throws {
        let shown = SheetFlag()
        let window = hostingWindow(ConfirmationDialogHost(flag: shown))
        try await waitUntil("the dialog is attached") { window.attachedSheet != nil }

        AppQuit.closeSheets(in: .shared)

        try await waitUntil("SwiftUI clears the dialog's binding") { !shown.isShown }
        try await pause(for: .milliseconds(500), because: "SwiftUI would put a dialog it still thinks is shown back")
        XCTAssertNil(window.attachedSheet)
    }

    func testWindowsWithoutSheetsAreLeftAlone() {
        let window = makeWindow()
        XCTAssertEqual(AppQuit.endSheets(in: [window]), 0)
        XCTAssertNil(window.attachedSheet)
    }
}

private final class SheetFlag: ObservableObject {
    @Published var isShown = true
}

private struct QuitClosableSheetHost: View {
    @ObservedObject var flag: SheetFlag

    var body: some View {
        Text("Vault").quitClosableSheet(isPresented: $flag.isShown) { Text("Details") }
    }
}

private struct ConfirmationDialogHost: View {
    @ObservedObject var flag: SheetFlag

    var body: some View {
        Text("Vault").confirmationDialog("Delete?", isPresented: $flag.isShown) { Button("Delete", role: .destructive) {} }
    }
}

@MainActor
private final class TerminationRecorder: NSObject, NSApplicationDelegate {
    private(set) var answered = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppQuit.delegateWasAsked()
        Task { @MainActor in
            AppQuit.delegateAnswered()
            sender.reply(toApplicationShouldTerminate: false)
            self.answered = true
        }
        return .terminateLater
    }
}
