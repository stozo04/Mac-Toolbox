import SwiftUI

struct VaultViewer: View {
    @Environment(VaultModel.self) private var vault
    @FocusState private var focused: Bool

    private var index: Int? { vault.displayedItems.firstIndex { $0.id == vault.viewing } }
    private var item: VaultItem? { index.map { vault.displayedItems[$0] } }

    var body: some View {
        ZStack {
            Color.black.opacity(0.94).ignoresSafeArea().onTapGesture { vault.viewing = nil }
            if let item {
                VaultViewerContent(item: item).id(item.id)
                VStack {
                    topBar(item)
                    Spacer()
                }
                HStack {
                    arrow("chevron.left", help: "Previous (←)", step: -1, shown: (index ?? 0) > 0)
                    Spacer()
                    arrow("chevron.right", help: "Next (→)", step: 1, shown: (index ?? 0) < vault.displayedItems.count - 1)
                }
                .padding(.horizontal, 16)
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.leftArrow) { vault.step(-1); return .handled }
        .onKeyPress(.rightArrow) { vault.step(1); return .handled }
        .onKeyPress(.escape) { vault.viewing = nil; return .handled }
    }

    private func topBar(_ item: VaultItem) -> some View {
        HStack {
            Text(item.name).font(.headline).foregroundStyle(.white).lineLimit(1)
            Text("\((index ?? 0) + 1) of \(vault.displayedItems.count)").font(.callout).foregroundStyle(.white.opacity(0.6)).monospacedDigit()
            Spacer()
            if let status = vault.exporter.status {
                VaultExportStatusView(status: status)
                    .padding(.horizontal, 12).frame(minHeight: 36).background(.regularMaterial, in: Capsule())
                    .environment(\.colorScheme, .dark)
            }
            Button { vault.download(item) } label: { circled("arrow.down.to.line", font: .title3, side: 36) }
                .buttonStyle(.plain)
                .disabled(vault.exporter.status == .saving)
                .help("Download a copy…")
                .accessibilityLabel("Download a copy")
            Button { vault.detailing = item.id } label: { circled("info", font: .title3, side: 36) }
                .buttonStyle(.plain)
                .keyboardShortcut("i", modifiers: .command)
                .help("Details (⌘I)")
            Button { vault.viewing = nil } label: { circled("xmark", font: .title3, side: 36) }
                .buttonStyle(.plain)
                .help("Close (Esc)")
        }
        .padding(16)
    }

    private func circled(_ symbol: String, font: Font, side: CGFloat) -> some View {
        Image(systemName: symbol).font(font.weight(.semibold)).foregroundStyle(.white)
            .frame(width: side, height: side).background(.regularMaterial, in: Circle())
            .environment(\.colorScheme, .dark)
    }

    private func arrow(_ symbol: String, help: String, step: Int, shown: Bool) -> some View {
        Button { vault.step(step) } label: { circled(symbol, font: .title, side: 52) }
            .buttonStyle(.plain)
            .help(help)
            .opacity(shown ? 1 : 0)
            .disabled(!shown)
    }
}
