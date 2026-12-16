import ApplicationServices
import Foundation

struct WindowPermissionHistory {
    private var observations: [String: Bool] = [:]

    mutating func changed(_ bundle: String, allowed: Bool) -> Bool {
        guard let previous = observations.updateValue(allowed, forKey: bundle) else { return false }
        return previous != allowed
    }
}

// Window controls run as Toolbox. A general grant can be limited to specific apps.
// Only macOS's check for the chosen app can authorize a move on a scoped system.
extension AccessibilityAccess {
    static func canControl(_ bundle: String, check: (CFDictionary) -> Bool = { AXIsProcessTrustedWithOptions($0) }) -> Bool {
        guard !bundle.isEmpty else { return false }
        #if compiler(>=6.4)
        if #available(macOS 27.3, *) {
            let target = kAXTrustedCheckOptionTargetBundleIdentifier as String
            guard bundle != kAXTrustedCheckTargetAllApplications as String else { return false }
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            return check([target: bundle, prompt: false] as CFDictionary)
        }
        #endif
        return isGranted
    }
}

enum WindowAccess: Equatable {
    case noSelection, allowed, toolboxUnavailable, appUnavailable

    static func current(for bundle: String, canControl: (String) -> Bool = { AccessibilityAccess.canControl($0) },
                        toolboxGranted: () -> Bool = { AccessibilityAccess.isGranted }) -> Self {
        if canControl(bundle) { return .allowed }
        return toolboxGranted() ? .appUnavailable : .toolboxUnavailable
    }

    static var instructions: String {
        if #available(macOS 27.3, *) {
            return "Windows Manager uses Toolbox’s existing access. View it in Privacy & Security → System & App Protection Override."
        }
        return "Windows Manager uses Toolbox’s existing access. View it in Privacy & Security → Accessibility."
    }

    var explanation: String {
        switch self {
        case .noSelection: return "Choose an app to check its window controls."
        case .allowed: return "Preview Target outlines the app’s front window."
        case .toolboxUnavailable: return "macOS isn’t confirming Toolbox’s access. Click Recheck to try again."
        case .appUnavailable: return "macOS isn’t allowing Toolbox to control this app. Try another app or click Recheck."
        }
    }
}
