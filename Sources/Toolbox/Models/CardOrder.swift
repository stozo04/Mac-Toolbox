import Foundation

enum CatalogCard: Identifiable, Equatable {
    case category(ToolCategory)
    case favorites
    case tool(Tool)

    var id: String {
        switch self {
        case .category(let category): category.id
        case .favorites: "Favorites"
        case .tool(let tool): tool.id
        }
    }
}

enum CardSection: Hashable {
    case all
    case category(ToolCategory)

    var key: String {
        switch self {
        case .all: "All"
        case .category(let category): category.id
        }
    }

    var defaultCards: [CatalogCard] {
        switch self {
        case .all: ToolCategory.allCases.map(CatalogCard.category) + [.favorites]
        case .category(let category): ToolCatalog.tools(in: category).map(CatalogCard.tool)
        }
    }
}

/// Only completed moves change the saved order. The catalog still owns which cards belong on each page.
struct CardOrder {
    private static let key = "cardOrder"
    private let defaults: UserDefaults
    private var saved: [String: [String]]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.dictionary(forKey: Self.key)?.compactMapValues { $0 as? [String] } ?? [:]
    }

    func cards(in section: CardSection) -> [CatalogCard] {
        var remaining = section.defaultCards
        guard let ids = saved[section.key] else { return remaining }
        // Removed and duplicate IDs disappear. New cards follow the user's choices in catalog order.
        var ordered: [CatalogCard] = []
        for id in ids {
            if let index = remaining.firstIndex(where: { $0.id == id }) {
                ordered.append(remaining.remove(at: index))
            }
        }
        return ordered + remaining
    }

    @discardableResult
    mutating func move(_ id: String, to target: String, in section: CardSection) -> Bool {
        var ids = cards(in: section).map(\.id)
        guard id != target, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target) else { return false }
        ids.insert(ids.remove(at: from), at: to)
        saved[section.key] = ids == section.defaultCards.map(\.id) ? nil : ids
        defaults.set(saved, forKey: Self.key)
        return true
    }

    mutating func reset(_ section: CardSection) {
        saved[section.key] = nil
        defaults.set(saved, forKey: Self.key)
    }
}
