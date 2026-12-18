import SwiftUI
import UniformTypeIdentifiers

private struct CardDrag: Codable, Transferable {
    let id: String

    static var transferRepresentation: some TransferRepresentation {
        // Private to this running app, so dragging a card never exports a tool name as text.
        CodableRepresentation(contentType: UTType(mimeType: "application/x-toolbox-card") ?? .json)
            .visibility(.ownProcess)
    }
}

struct CardGrid: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let section: CardSection
    @State private var hovered: String?
    @State private var targeted: String?

    var body: some View {
        let cards = state.cardOrder.cards(in: section)
        let columns = [GridItem(.adaptive(minimum: section == .all ? 260 : 200), spacing: 16)]
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(cards) { card in
                content(card)
                    .contentShape(Rectangle())
                    .overlay(alignment: section == .all ? .topTrailing : .topLeading) {
                        if cards.count > 1 && hovered == card.id {
                            Image(systemName: "square.grid.3x2.fill").rotationEffect(.degrees(90))
                                .font(.caption)
                                .foregroundStyle(.secondary).padding(20)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .overlay {
                        if cards.count > 1 && targeted == card.id {
                            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                                .strokeBorder(Theme.accent, lineWidth: 3).allowsHitTesting(false)
                        }
                    }
                    .onHover { inside in
                        if inside { hovered = card.id } else if hovered == card.id { hovered = nil }
                    }
                    .dropDestination(for: CardDrag.self) { items, _ in
                        guard items.count == 1, let source = items.first else { return false }
                        return state.cardOrder.move(source.id, to: card.id, in: section)
                    } isTargeted: { inside in
                        if inside { targeted = card.id } else if targeted == card.id { targeted = nil }
                    }
                    .contextMenu { menu(for: card, in: cards) }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: cards.map(\.id))
    }

    @ViewBuilder private func content(_ card: CatalogCard) -> some View {
        switch card {
        case .category(let category): CategoryCard(category: category)
        case .favorites: FavoritesCard().catalogDrag(card.id)
        case .tool(let tool): ToolCard(tool: tool, reorderable: true)
        }
    }

    @ViewBuilder private func menu(for card: CatalogCard, in cards: [CatalogCard]) -> some View {
        if case .tool(let tool) = card { FavoriteMenuButton(tool: tool) }
        if cards.count > 1, let index = cards.firstIndex(of: card) {
            if case .tool = card { Divider() }
            if index > 0 {
                Button("Move Earlier") { state.cardOrder.move(card.id, to: cards[index - 1].id, in: section) }
            }
            if index + 1 < cards.count {
                Button("Move Later") { state.cardOrder.move(card.id, to: cards[index + 1].id, in: section) }
            }
            Button("Reset Card Order") { state.cardOrder.reset(section) }
                .disabled(cards == section.defaultCards)
        }
    }
}

extension View {
    /// A button handles the mouse press before an outer drag source sees it. Attach the drag to its label.
    @ViewBuilder func catalogDrag(_ id: String?) -> some View {
        if let id { draggable(CardDrag(id: id)) } else { self }
    }
}
