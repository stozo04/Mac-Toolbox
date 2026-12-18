import XCTest
@testable import Toolbox

final class CardOrderTests: XCTestCase {
    func testFreshOrderMatchesTheCatalogAndIncludesFavorites() throws {
        let order = CardOrder(defaults: try makeScratchDefaults())
        XCTAssertEqual(order.cards(in: .all), ToolCategory.allCases.map(CatalogCard.category) + [.favorites])
        for category in ToolCategory.allCases {
            XCTAssertEqual(order.cards(in: .category(category)), ToolCatalog.tools(in: category).map(CatalogCard.tool))
        }
    }

    func testFavoritesAndToolsMoveToTheDroppedPositionAndSurviveRelaunch() throws {
        let defaults = try makeScratchDefaults()
        var order = CardOrder(defaults: defaults)
        var expected: [CardSection: [CatalogCard]] = [:]
        for section in [CardSection.all] + ToolCategory.allCases.map(CardSection.category) {
            var cards = section.defaultCards
            if cards.count > 1 {
                let first = try XCTUnwrap(cards.first)
                let last = try XCTUnwrap(cards.last)
                XCTAssertTrue(order.move(last.id, to: first.id, in: section))
                cards.insert(cards.removeLast(), at: 0)
            }
            expected[section] = cards
        }

        let relaunched = CardOrder(defaults: defaults)
        for (section, cards) in expected {
            XCTAssertEqual(relaunched.cards(in: section), cards, section.key)
        }
        XCTAssertEqual(relaunched.cards(in: .all).first, .favorites)
    }

    func testMovingForwardShiftsNeighborsAndResetIsLocalToThePage() throws {
        let defaults = try makeScratchDefaults()
        var order = CardOrder(defaults: defaults)
        let audio = CardSection.category(.audio)
        let original = audio.defaultCards
        let first = try XCTUnwrap(original.first)
        let target = try original.element(at: 2)
        order.move(first.id, to: target.id, in: audio)
        var expected = original
        expected.insert(expected.removeFirst(), at: 2)
        XCTAssertEqual(order.cards(in: audio), expected)
        XCTAssertEqual(ToolCatalog.audio.map(CatalogCard.tool), original)

        order.move("Favorites", to: "Video", in: .all)
        order.reset(audio)
        let relaunched = CardOrder(defaults: defaults)
        XCTAssertEqual(relaunched.cards(in: audio), original)
        XCTAssertEqual(relaunched.cards(in: .all).first, .favorites)
    }

    func testAnotherMoveAfterRelaunchKeepsTheFirstMove() throws {
        let defaults = try makeScratchDefaults()
        var order = CardOrder(defaults: defaults)
        order.move("Favorites", to: "Video", in: .all)

        var reopened = CardOrder(defaults: defaults)
        reopened.move("Mac", to: "Audio", in: .all)
        let saved = CardOrder(defaults: defaults).cards(in: .all)
        XCTAssertEqual(saved.prefix(4), [.favorites, .category(.video), .category(.mac), .category(.audio)])
        XCTAssertEqual(saved.count, ToolCategory.allCases.count + 1)
    }

    func testUnknownCrossPageAndSameCardDropsDoNothing() throws {
        let defaults = try makeScratchDefaults()
        var order = CardOrder(defaults: defaults)
        let docs = CardSection.category(.docs)
        let folio = try XCTUnwrap(docs.defaultCards.first)
        XCTAssertFalse(order.move(folio.id, to: folio.id, in: docs))
        XCTAssertFalse(order.move(folio.id, to: "Docs", in: .all))
        XCTAssertFalse(order.move("Audio", to: "Missing", in: .all))
        XCTAssertFalse(order.move("Missing", to: "Video", in: .all))
        XCTAssertNil(defaults.object(forKey: "cardOrder"))
        XCTAssertEqual(order.cards(in: docs), [folio])
    }

    func testOldPreferencesKeepValidCardsOnceAndAppendNewCardsInCatalogOrder() throws {
        let defaults = try makeScratchDefaults()
        defaults.set(["All": ["Favorites", "Missing", "Audio", "Favorites", "Docs/Folio"], "Video": 42], forKey: "cardOrder")
        let order = CardOrder(defaults: defaults)
        let rest = ToolCategory.allCases.filter { $0 != .audio }.map(CatalogCard.category)
        XCTAssertEqual(order.cards(in: .all), [.favorites, .category(.audio)] + rest)
        XCTAssertEqual(order.cards(in: .category(.video)), ToolCatalog.video.map(CatalogCard.tool))
    }
}
