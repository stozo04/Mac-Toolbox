import SwiftUI

@main
enum ToolboxLauncher {
    static func main() {
        _ = ToolboxApplication.shared
        ToolboxApp.main()
    }
}

struct ToolboxApp: App {
    @NSApplicationDelegateAdaptor(MainWindowReopener.self) private var reopener
    @State private var state = AppState()
    @State private var meeting: MeetingModel
    @State private var vault = VaultModel(location: .launch())

    init() {
        var sinks: [LogSink] = [ConsoleLogSink()]
        var storeProblem: Error?
        var meetingLogs: LogStore?
        do {
            let store = try LogStore(at: LogStoreLocation.launch())
            sinks.append(LogStoreSink(store: store))
            meetingLogs = store
        } catch {
            storeProblem = error
        }
        _meeting = State(initialValue: MeetingModel(logStore: meetingLogs))
        Log.configure(sinks: sinks)
        Log.info("App launched", category: "app")
        if let storeProblem { Log.error("The log store could not be opened", category: "app", Log.details(storeProblem)) }
    }

    var body: some Scene {
        WindowGroup(id: MainWindowReopener.windowID) {
            RootView()
                .environment(state)
                .environment(vault)
                .environment(meeting)
                .frame(minWidth: 900, minHeight: 600)
                .preferredColorScheme(state.isDark ? .dark : .light)
                .registersMainWindowOpener(reopener)
                .onAppear {
                    MacLaunchHooks.run()
                    vault.quitGuard.showRefusal(on: state)
                    NSApplication.shared.setActivationPolicy(.regular)
                    NSApplication.shared.activate(ignoringOtherApps: true)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { reopener.updates.check() }
                    .disabled(!reopener.updates.canCheck)
            }
        }
        Settings {
            UpdateSettings()
                .preferredColorScheme(state.isDark ? .dark : .light)
        }
    }
}
