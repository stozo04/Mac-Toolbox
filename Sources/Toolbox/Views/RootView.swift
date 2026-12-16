import SwiftUI

struct RootView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(AppState.self) private var state
    @Environment(VaultModel.self) private var vault

    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            Group {
                if !state.search.isEmpty {
                    SearchResultsView()
                } else {
                    switch state.page {
                    case .home: HomeView()
                    case .category(let c): CategoryView(category: c)
                    case .models: ModelsView()
                    case .vault: VaultView()
                    case .logs: LogsView()
                    case .tool(let t): ToolView(tool: t).id(t.id)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Own row so it never covers a tool's buttons in the bottom-right corner.
            HStack {
                Spacer()
                VersionBadge()
            }
            .padding(.horizontal, 12).padding(.bottom, 6)
        }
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
        .onChange(of: state.page) { old, _ in
            if old == .vault { Task { await vault.lock() } }
        }
    }
}
