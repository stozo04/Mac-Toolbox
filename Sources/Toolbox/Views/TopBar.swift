import SwiftUI

struct TopBar: View {
    @Environment(AppState.self) private var state

    private var selectedCategory: ToolCategory? {
        switch state.page {
        case .home, .models, .meeting, .vault, .logs: nil
        case .category(let c): c
        case .tool(let t): t.category
        }
    }

    static var pages: [Page] {
        let pages: [Page] = [.models, .home] + ToolCategory.allCases.map(Page.category) + [.meeting, .vault]
        return pages.sorted { ($0 == .home ? "All" : $0.logName).caseInsensitiveCompare($1 == .home ? "All" : $1.logName) == .orderedAscending } + [.logs]
    }

    private var selectedPage: Page { selectedCategory.map(Page.category) ?? state.page }

    var body: some View {
        @Bindable var state = state
        HStack(spacing: 12) {
            if case .tool(let t) = state.page {
                Button { state.page = .category(t.category) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.plain)
                    .help("Back to \(t.category.rawValue)")
            }
            Spacer()
            ViewThatFits(in: .horizontal) {
                pills(padding: 14)
                pills(padding: 8)
                pills(padding: 5)
            }
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search tools", text: $state.search).textFieldStyle(.plain)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(minWidth: 110, maxWidth: 200)
            .layoutPriority(1)
            .background(Capsule().fill(Theme.tint.opacity(0.05)))
            .overlay(Capsule().strokeBorder(Theme.stroke))
            Button { state.isDark.toggle() } label: {
                Image(systemName: state.isDark ? "sun.max" : "moon")
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.tint.opacity(0.05)))
                    .overlay(Circle().strokeBorder(Theme.stroke))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(state.isDark ? "Switch to light mode" : "Switch to dark mode")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    /// Every page's pill; at the narrowest window they sit closer together instead of wrapping their names.
    private func pills(padding: CGFloat) -> some View {
        HStack(spacing: 2) {
            ForEach(Self.pages, id: \.logName) { page in
                pill(page == .home ? "All" : page.logName, padding: padding, active: page == selectedPage) { state.page = page }
            }
        }
        .padding(3)
        .background(Capsule().fill(Theme.tint.opacity(0.05)))
        .overlay(Capsule().strokeBorder(Theme.stroke))
    }

    private func pill(_ title: String, padding: CGFloat, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.callout).lineLimit(1).fixedSize()
                .padding(.horizontal, padding).padding(.vertical, 5)
                .tabSelection(active, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
