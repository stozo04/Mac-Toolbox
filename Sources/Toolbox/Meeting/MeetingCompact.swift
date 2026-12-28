import SwiftUI

@MainActor
final class MeetingCompact: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private weak var parent: NSWindow?
    private weak var state: AppState?

    func show(_ model: MeetingModel, state: AppState) {
        if let panel { panel.makeKeyAndOrderFront(nil); return }
        parent = NSApp.windows.first { $0.isToolboxWorkspace && $0.isKeyWindow } ?? NSApp.windows.first { $0.isToolboxWorkspace }
        self.state = state
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 425, height: 470),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Meeting"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.minSize = NSSize(width: 370, height: 385)
        panel.contentView = NSHostingView(rootView: MeetingCompactBody().environment(model).environment(state))
        panel.delegate = self
        if !panel.setFrameUsingName("MeetingCompactPanel") { panel.center() }
        panel.setFrameAutosaveName("MeetingCompactPanel")
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    func close() { panel?.close() }

    func expand() {
        state?.page = .meeting
        state?.search = ""
        if parent?.isMiniaturized == true { parent?.deminiaturize(nil) }
        parent?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        close()
    }

    func windowWillClose(_ notification: Notification) {
        panel?.contentView = nil
        panel = nil
    }
}

struct MeetingCompactBody: View {
    @Environment(MeetingModel.self) private var model
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var library = model.library
        let together = !library.settings.hideCompact && model.coach.cue != nil && model.coach.pin?.visible == true
        VStack(spacing: together ? 6 : 10) {
            HStack {
                if model.running { MeetingTimer() } else { Text("Meeting").font(.headline) }
                Spacer()
                Toggle("Hide answers", isOn: $library.settings.hideCompact).toggleStyle(.button)
                Button { model.compact?.expand() } label: { Label("Expand", systemImage: "arrow.up.left.and.arrow.down.right") }
            }
            MeetingNotes(padding: together ? 8 : 12)
                .frame(minHeight: 75, maxHeight: library.settings.hideCompact ? .infinity : together ? 75 : 125)
            if !library.settings.hideCompact {
                MeetingCoachView(small: true, compact: true)
            }
            HStack {
                Text(library.critical ? "Save failed. Expand to retry." : "May appear in screen shares.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if model.running {
                    if model.checking {
                        Button("Stop check") { model.stop() }.disabled(model.phase == .stopping)
                    } else {
                        MeetingPauseButton()
                        MeetingEndButton()
                    }
                } else {
                    Button("Expand to start") { model.compact?.expand() }
                }
            }
        }
        .padding(together ? 8 : 12)
        .frame(idealWidth: 370, idealHeight: 365)
        .background(Theme.background).preferredColorScheme(state.isDark ? .dark : .light)
    }
}
