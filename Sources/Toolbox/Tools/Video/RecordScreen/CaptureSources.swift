import AppKit
import ScreenCaptureKit

struct DisplaySource: Identifiable {
    let display: SCDisplay
    let name: String
    var thumbnail: NSImage?
    var id: CGDirectDisplayID { display.displayID }
    var sizeText: String { "\(display.width) × \(display.height)" }
    var screen: NSScreen? { NSScreen.screen(for: display.displayID) }
}

struct WindowSource: Identifiable {
    let window: SCWindow
    let app: String
    let title: String
    var thumbnail: NSImage?
    var id: CGWindowID { window.windowID }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    static func screen(for id: CGDirectDisplayID) -> NSScreen? { screens.first { $0.displayID == id } }
}

struct ScreenCaptureAccess {
    let preflight: @MainActor () -> Bool
    let request: @MainActor () -> Void
    let loadSources: @MainActor () async throws -> CaptureSources.Listing

    static let live = ScreenCaptureAccess(
        preflight: { CGPreflightScreenCaptureAccess() },
        request: { _ = CGRequestScreenCaptureAccess() },
        loadSources: { try await CaptureSources.load() }
    )
}

struct WindowCandidate: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let app: String
    let title: String
    let layer: Int
    let isOnScreen: Bool
    let frame: CGRect
}

enum CaptureSources {
    struct Listing {
        var displays: [DisplaySource]
        var windows: [WindowSource]
    }

    /// Throws when Screen Recording is not allowed.
    static func load() async throws -> Listing {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let displays = content.displays.map { d in
            DisplaySource(display: d, name: NSScreen.screen(for: d.displayID)?.localizedName ?? "Display \(d.displayID)")
        }
        let byID = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
        let candidates = content.windows.map { w in
            WindowCandidate(id: w.windowID, pid: w.owningApplication?.processID ?? 0,
                            app: w.owningApplication?.applicationName ?? "", title: w.title ?? "",
                            layer: w.windowLayer, isOnScreen: w.isOnScreen, frame: w.frame)
        }
        let windows = selectWindows(from: candidates, ownPID: ownPID).compactMap { c in
            byID[c.id].map { WindowSource(window: $0, app: c.app, title: c.title) }
        }
        return Listing(displays: displays, windows: windows)
    }

    /// Keeps real user windows and drops untitled helper/overlay windows (such as Chrome's
    /// immersive fullscreen toolbar strips or omnibox popups).
    static func selectWindows(from candidates: [WindowCandidate], ownPID: pid_t) -> [WindowCandidate] {
        let eligible = candidates.filter { c in
            c.layer == 0 && c.isOnScreen && c.frame.width >= 100 && c.frame.height >= 60
                && c.pid != ownPID
                && !c.app.isEmpty
        }
        let titledPIDs = Set(eligible.filter { !trimmedTitle($0.title).isEmpty }.map(\.pid))
        return eligible
            .filter { c in
                if !trimmedTitle(c.title).isEmpty { return true }
                // Apps with a titled window on screen (e.g. Chrome in fullscreen) also spawn untitled
                // layer-0 toolbar/overlay/popup windows; drop those.
                if titledPIDs.contains(c.pid) { return false }
                // Even without a titled sibling, reject small or strip-like untitled overlays.
                guard c.frame.width >= 200, c.frame.height >= 200 else { return false }
                let aspect = max(c.frame.width, c.frame.height) / min(c.frame.width, c.frame.height)
                return aspect <= 6
            }
            .sorted { a, b in
                let appOrder = a.app.localizedCaseInsensitiveCompare(b.app)
                if appOrder != .orderedSame { return appOrder == .orderedAscending }
                let aUntitled = trimmedTitle(a.title).isEmpty, bUntitled = trimmedTitle(b.title).isEmpty
                if aUntitled != bUntitled { return !aUntitled }
                let titleOrder = a.title.localizedCaseInsensitiveCompare(b.title)
                if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
                return a.id < b.id
            }
    }

    /// Uses ScreenCaptureKit's reported content rect when non-empty (e.g. a fullscreen Chrome window whose
    /// `SCWindow.frame` omits the split toolbar even though the filter captures the whole window).
    static func windowCaptureSize(contentRect: CGRect, fallback: CGRect) -> CGSize {
        if contentRect.width > 0, contentRect.height > 0 { return contentRect.size }
        return fallback.size
    }

    /// Expands a window's AppKit bottom-left screen bounds by any extra chrome (e.g. a full-screen toolbar strip
    /// above the content window) that ScreenCaptureKit includes in `contentRect` beyond `SCWindow.frame`.
    static func adjustedWindowRect(_ bounds: CGRect, extraSize: CGSize) -> CGRect {
        CGRect(x: bounds.minX, y: bounds.minY,
               width: bounds.width + max(0, extraSize.width),
               height: bounds.height + max(0, extraSize.height))
    }

    private static func trimmedTitle(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func thumbnail(display: SCDisplay) async -> NSImage? {
        let filter = SCContentFilter(display: display, excludingWindows: [])
        return await thumbnail(filter: filter, aspect: CGFloat(display.width) / CGFloat(max(display.height, 1)), singleWindow: false)
    }

    static func thumbnail(window: SCWindow) async -> NSImage? {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let size = windowCaptureSize(contentRect: filter.contentRect, fallback: window.frame)
        return await thumbnail(filter: filter, aspect: size.width / max(size.height, 1), singleWindow: true)
    }

    private static func thumbnail(filter: SCContentFilter, aspect: CGFloat, singleWindow: Bool) async -> NSImage? {
        let config = SCStreamConfiguration()
        config.width = 480
        config.height = max(1, Int(480 / max(aspect, 0.1)))
        config.showsCursor = false
        if singleWindow { config.ignoreShadowsSingleWindow = true }
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// Where the recording sits on screen in global points (origin bottom left), for placing click rings.
    static func captureRect(for target: RecordingTarget) -> CGRect? {
        switch target {
        case .display(let d):
            return NSScreen.screen(for: d.displayID)?.frame
        case .area(let d, let rect):
            guard let frame = NSScreen.screen(for: d.displayID)?.frame else { return nil }
            return CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        case .window(let w):
            // The window may have moved since the list was made, so ask the window server.
            guard let primary = NSScreen.screens.first,
                  let info = (CGWindowListCreateDescriptionFromArray([w.windowID] as CFArray) as? [[CFString: Any]])?.first,
                  let boundsDict = info[kCGWindowBounds] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { return nil }
            return CGRect(x: bounds.minX, y: primary.frame.height - bounds.maxY, width: bounds.width, height: bounds.height)
        }
    }
}
