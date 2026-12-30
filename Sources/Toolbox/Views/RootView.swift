import SwiftUI

struct RootView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(AppState.self) private var state
    @Environment(MeetingModel.self) private var meeting
    @Environment(VaultModel.self) private var vault
    @State private var annotation = AnnotateWindowSession()

    private var focusedWorkspace: Bool {
        guard state.search.isEmpty else { return false }
        if case .tool(let tool) = state.page, tool.input == .annotateScreenshot { return annotation.model.focusMode.isActive }
        return state.page == .meeting && meeting.tab == .current && meeting.focused
    }

    var body: some View {
        VStack(spacing: 0) {
            if !focusedWorkspace { TopBar() }
            Group {
                if !state.search.isEmpty {
                    SearchResultsView()
                } else {
                    switch state.page {
                    case .home: HomeView()
                    case .category(let c): CategoryView(category: c)
                    case .models: ModelsView()
                    case .meeting: MeetingView()
                    case .vault: VaultView()
                    case .logs: LogsView()
                    case .tool(let t): ToolView(tool: t, showHeader: !focusedWorkspace).id(t.id)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Own row so it never covers a tool's buttons in the bottom-right corner.
            if !focusedWorkspace {
                HStack {
                    MeetingIndicator()
                    Spacer()
                    VersionBadge()
                }
                .padding(.horizontal, 12).padding(.bottom, 6)
            }
        }
        .environment(annotation.model)
        // A window can inherit a closed drawing even if it never visits Annotate Screenshot.
        .background(AnnotateWindow(focus: annotation.model.focusMode))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification), perform: annotation.model.focusMode.windowEntered)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification), perform: annotation.model.focusMode.windowExited)
        .tint(Theme.selection)
        .background(Theme.background)
        .onAppear {
            WindowsManagerModel.shared.start { [weak state = state, openWindow] in
                guard let tool = ToolCatalog.tool(id: "Mac/Windows Manager") else { return }
                state?.open(tool)
                NSApp.activate()
                if let main = NSApp.windows.first(where: { $0.isToolboxWorkspace && ($0.isVisible || $0.isMiniaturized) }) {
                    if main.isMiniaturized { main.deminiaturize(nil) }
                    main.makeKeyAndOrderFront(nil)
                } else {
                    openWindow(id: MainWindowReopener.windowID)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let window = note.object as? NSWindow {
                annotation.closing(window)
                meeting.closing(window)
            }
        }
        .onChange(of: state.page) { old, _ in
            if old == .vault { Task { await vault.lock() } }
        }
    }
}
