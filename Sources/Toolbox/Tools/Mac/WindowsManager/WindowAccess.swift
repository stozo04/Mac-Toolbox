import ApplicationServices
import Foundation

struct WindowPermissionHistory {
    private var observations: [String: Bool] = [:]

    mutating func changed(_ bundle: String, allowed: Bool) -> Bool {
        guard let previous = observations.updateValue(allowed, forKey: bundle) else { return false }
        return previous != allowed
    }
}

enum WindowAccess {
    static var instructions: String {
        if #available(macOS 27.3, *) {
            return "Under Privacy & Security, open System & App Protection Override. Select Toolbox or add it with +. Select Choose Apps. "
                + "Choose only the apps you need. Leave Bypass System Protections off."
        }
        return "In Privacy & Security, turn on Toolbox in the access list for controlling other apps. On older systems this is called Accessibility."
    }

    static func permitted(_ bundle: String?, prompt: Bool = false) -> Bool {
        var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt]
        #if compiler(>=6.4)
        if #available(macOS 27.3, *), let bundle {
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = bundle
        }
        #endif
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}
