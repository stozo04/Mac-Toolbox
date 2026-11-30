import AppKit
import SwiftUI

/// Every way to quit goes through here: AppKit's `terminate` returns without asking the app delegate while any window
/// has a sheet attached, which left the vault unlocked behind an open Details or Change Password sheet.
@MainActor
enum AppQuit {
    static func quit(_ app: NSApplication = .shared) {
        let ended = endSheets(in: app.windows)
        if ended > 0 { Log.info("Closed open sheets to quit", category: "app", ["sheets": "\(ended)"]) }
        app.terminate(nil)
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
