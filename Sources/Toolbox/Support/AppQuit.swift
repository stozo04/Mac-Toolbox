import AppKit
import SwiftUI

/// Every way to quit goes through here: AppKit's `terminate` returns without asking the app delegate while any window
/// has a sheet attached, which left the vault unlocked behind an open Details or Change Password sheet.
@MainActor
enum AppQuit {
    static let willQuit = Notification.Name("ToolboxWillQuit")
    static let sheetsPatience: Duration = .seconds(1)
    static let attempts = 3
    private static let checkInterval: TimeInterval = 0.02
    private static var delegateAsked = false

    static func quit() { quit(NSApplication.shared) }

    static func quit(_ app: NSApplication) {
        NotificationCenter.default.post(name: willQuit, object: nil)
        terminateOnceSheetsClose(app, attempt: 1, deadline: .now + sheetsPatience)
    }

    static func delegateWasAsked() { delegateAsked = true }

    /// `terminate` runs from a run-loop timer, never from a Swift task: AppKit waits for the delegate's late answer in a
    /// nested event loop, and a main-actor task blocked there stops the vault lock that the answer waits for.
    private static func terminateOnceSheetsClose(_ app: NSApplication, attempt: Int, deadline: ContinuousClock.Instant) {
        let check = Timer(timeInterval: checkInterval, repeats: false) { _ in
            MainActor.assumeIsolated {
                if windowsWithSheets(app) > 0, ContinuousClock.now < deadline {
                    terminateOnceSheetsClose(app, attempt: attempt, deadline: deadline)
                } else {
                    terminate(app, attempt: attempt)
                }
            }
        }
        RunLoop.main.add(check, forMode: .common)
    }

    private static func terminate(_ app: NSApplication, attempt: Int) {
        let ended = endSheets(in: app.windows)
        delegateAsked = false
        app.terminate(nil)
        guard !delegateAsked else { return }
        Log.error("Quit did not reach the app delegate", category: "app",
                  ["attempt": "\(attempt)", "sheets_ended": "\(ended)", "windows_with_sheets": "\(windowsWithSheets(app))"])
        if attempt < attempts { terminateOnceSheetsClose(app, attempt: attempt + 1, deadline: .now + sheetsPatience) }
    }

    @discardableResult
    static func endSheets(in windows: [NSWindow]) -> Int {
        windows.filter { $0.sheetParent == nil }.reduce(0) { $0 + endSheets(of: $1) }
    }

    private static func endSheets(of window: NSWindow) -> Int {
        window.sheets.reversed().reduce(0) { ended, sheet in
            let inner = endSheets(of: sheet)
            window.endSheet(sheet)
            return ended + inner + 1
        }
    }

    private static func windowsWithSheets(_ app: NSApplication) -> Int {
        app.windows.filter { $0.attachedSheet != nil }.count
    }

    static func installQuitEventHandler(_ handler: QuitEventHandler) {
        NSAppleEventManager.shared().setEventHandler(handler, andSelector: #selector(QuitEventHandler.handleQuit(_:withReplyEvent:)),
                                                     forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEQuitApplication))
    }
}

/// The Dock's Quit, logging out and `tell application "Toolbox" to quit` arrive as this Apple Event, not as the menu item.
@MainActor
final class QuitEventHandler: NSObject {
    @objc func handleQuit(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        AppQuit.quit()
    }
}

struct QuitCommand: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appTermination) {
            Button("Quit Toolbox") { AppQuit.quit() }.keyboardShortcut("q")
        }
    }
}

/// A sheet SwiftUI still thinks is shown comes back while AppKit terminates and the quit is dropped again,
/// so every sheet closes through its own binding when a quit starts.
private struct ClosesOnQuit: ViewModifier {
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: AppQuit.willQuit)) { _ in isPresented = false }
    }
}

extension View {
    func quitClosableSheet<Sheet: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Sheet) -> some View {
        sheet(isPresented: isPresented, content: content).modifier(ClosesOnQuit(isPresented: isPresented))
    }
}
