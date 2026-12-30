import Sparkle
import SwiftUI

struct UpdateSettings: View {
    @AppStorage(UpdateSchedule.enabledKey) private var enabled = false

    var body: some View {
        Form {
            Section {
                Toggle("Check for updates when Toolbox opens", isOn: $enabled)
                    .toggleStyle(ToolboxSwitchStyle())
                    .disabled(!AppUpdates.available)
            } header: {
                Text("Software Updates")
            } footer: {
                if AppUpdates.available {
                    Text("Toolbox checks GitHub at most once every 24 hours. You choose whether to download and install an update.")
                } else {
                    Text("Open the release version of Toolbox.app to check for updates.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 160)
    }
}

struct UpdateSchedule {
    static let enabledKey = "checkForUpdatesAtLaunch"
    private let lastCheckKey = "lastToolboxUpdateCheck"
    let defaults: UserDefaults

    func begin(automatic: Bool, now: Date = Date()) -> Bool {
        if automatic {
            guard defaults.bool(forKey: Self.enabledKey) else { return false }
            if let last = defaults.object(forKey: lastCheckKey) as? Date, now.timeIntervalSince(last) < 86_400 { return false }
        }
        defaults.set(now, forKey: lastCheckKey)
        return true
    }
}

@MainActor
@Observable
final class AppUpdates: NSObject, SPUUpdaterDelegate {
    nonisolated static var available: Bool { Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil }
    private(set) var canCheck = AppUpdates.available
    private var observation: NSKeyValueObservation?
    private var targetVersion: String?
    private let schedule = UpdateSchedule(defaults: .standard)
    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)

    func checkAtLaunch() {
        check(automatic: true)
    }

    func check(automatic: Bool = false) {
        guard canCheck else { return }
        if !automatic, observation != nil, controller.updater.sessionInProgress {
            controller.updater.checkForUpdates()
            return
        }
        guard schedule.begin(automatic: automatic) else { return }
        let updater = controller.updater
        do {
            try updater.start()
        } catch {
            Log.error("The updater could not start", category: "updates", Log.details(error))
            if !automatic { NSAlert(error: error).runModal() }
            return
        }
        if observation == nil {
            observation = updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                MainActor.assumeIsolated { self?.canCheck = updater.canCheckForUpdates }
            }
        }
        targetVersion = nil
        Log.info("Checking for Toolbox updates", category: "updates", ["automatic": String(automatic)])
        if automatic {
            updater.checkForUpdatesInBackground()
        } else {
            updater.checkForUpdates()
        }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        targetVersion = item.versionString
        Log.info("A Toolbox update is available", category: "updates", ["version": item.versionString])
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        Log.info("Installing a verified Toolbox update", category: "updates", ["version": item.versionString])
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let issue = error as NSError
        let context = targetVersion.map { ["version": $0] } ?? [:]
        switch Self.failureLevel(issue, foundUpdate: targetVersion != nil) {
        case .info:
            if issue.code == SUError.noUpdateError.rawValue {
                Log.info("Toolbox is up to date", category: "updates")
            }
        case .warning:
            Log.warning("Could not check for Toolbox updates", category: "updates", Log.details(error))
        default:
            Log.error("Could not download, verify or install the Toolbox update", category: "updates", Log.details(error, context))
        }
    }

    static func failureLevel(_ error: NSError, foundUpdate: Bool) -> LogLevel {
        guard error.domain == SUSparkleErrorDomain else {
            return error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled ? .info : .warning
        }
        switch SUError(rawValue: Int32(clamping: error.code)) {
        case .noUpdateError, .installationCanceledError, .installationAuthorizeLaterError: return .info
        case .downloadError: return foundUpdate ? .error : .warning
        case .appcastError, .appcastParseError, .releaseNotesError: return .warning
        default: return .error
        }
    }
}
