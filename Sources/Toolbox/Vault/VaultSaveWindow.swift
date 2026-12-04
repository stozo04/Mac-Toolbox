import AppKit
import UniformTypeIdentifiers

/// The Mac save window for one vault item. A window of its own, not a sheet or a modal one: macOS won't quit an app while
/// either is open, and quitting must lock the vault.
@MainActor
struct VaultSaveWindow {
    let item: VaultItem.ID
    let bringForward: () -> Void
    let close: () -> Void

    /// `chosen` gets nil when the window was cancelled.
    static func open(for item: VaultItem, chosen: @escaping (URL?) -> Void) -> VaultSaveWindow {
        let appWindow = NSApp?.windows.first { $0.isVisible && $0.canBecomeMain }
        let panel = NSSavePanel()
        panel.title = "Download"
        panel.message = "Saves a copy. The original stays in the vault."
        panel.nameFieldStringValue = item.name
        panel.allowedContentTypes = UTType(filenameExtension: item.url.pathExtension).map { [$0] } ?? []
        panel.isExtensionHidden = false
        panel.showsTagField = false
        panel.begin { response in chosen(response == .OK ? panel.url : nil) }
        if let appWindow { center(panel, over: appWindow) }
        return VaultSaveWindow(item: item.id, bringForward: { panel.makeKeyAndOrderFront(nil) }, close: { panel.cancel(nil) })
    }

    /// macOS opens it where it was last, which can be another display.
    private static func center(_ panel: NSSavePanel, over window: NSWindow) {
        panel.setFrameOrigin(NSPoint(x: window.frame.midX - panel.frame.width / 2, y: window.frame.midY - panel.frame.height / 2))
    }
}
