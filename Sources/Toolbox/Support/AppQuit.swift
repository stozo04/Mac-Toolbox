import AppKit
import SwiftUI

/// AppKit drops a quit without asking the app delegate while any window has a sheet attached, which left the vault
/// unlocked behind an open Details or Change Password sheet. The menu and ⌘Q end in `terminate`; the Dock, AppleScript
/// and logging out send the quit Apple Event, which AppKit handles in `_handleAEQuit` without calling `terminate`.
final class ToolboxApplication: NSApplication {
    override func terminate(_ sender: Any?) {
        MainActor.assumeIsolated { AppQuit.terminate(self) { super.terminate(sender) } }
    }
}

/// Closes the sheets, then hands the same event to AppKit's own handler, which answers it, waits for the app delegate
/// and handles logging out exactly as it would without this.
@MainActor
final class QuitEventForwarder: NSObject {
    static let appKitHandler = Selector(("_handleAEQuit"))

    func install() {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleQuit(_:withReplyEvent:)),
                                                     forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEQuitApplication))
    }

    @objc func handleQuit(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        let app = NSApplication.shared
        guard app.responds(to: Self.appKitHandler) else { return app.terminate(nil) }
        AppQuit.terminate(app) { app.perform(Self.appKitHandler) }
    }
}

@MainActor
enum AppQuit {
    static let willQuit = Notification.Name("ToolboxWillQuit")
    private static var delegateAsked = false
    private static var answerPending = false

    static func delegateWasAsked() {
        delegateAsked = true
        answerPending = true
    }

    static func delegateAnswered() { answerPending = false }

    /// A second quit while the delegate is still deciding is ignored by AppKit on purpose, so it is not reported.
    static func terminate(_ app: NSApplication, appKitQuit: () -> Void) {
        guard !answerPending else { return appKitQuit() }
        delegateAsked = false
        closeSheets(in: app)
        appKitQuit()
        guard !delegateAsked else { return }
        Log.error("Quit did not reach the app delegate", category: "app", ["windows_with_sheets": "\(windowsWithSheets(app))"])
    }

    /// SwiftUI puts back a sheet whose binding still says it is shown, so the bindings are cleared before AppKit ends it.
    @discardableResult
    static func closeSheets(in app: NSApplication) -> Int {
        guard windowsWithSheets(app) > 0 else { return 0 }
        NotificationCenter.default.post(name: willQuit, object: nil)
        let ended = endSheets(in: app.windows)
        Log.info("Closed open sheets to quit", category: "app", ["sheets": "\(ended)"])
        return ended
    }

    static func checkInstalled(_ app: NSApplication) {
        if !(app is ToolboxApplication) {
            Log.error("Quit cannot close open sheets", category: "app", ["application_class": "\(type(of: app))"])
        }
        if !app.responds(to: QuitEventForwarder.appKitHandler) {
            Log.error("Quit from the Dock cannot be handed to AppKit", category: "app", ["selector": "\(QuitEventForwarder.appKitHandler)"])
        }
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
}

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
