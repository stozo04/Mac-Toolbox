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
