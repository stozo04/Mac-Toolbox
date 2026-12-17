import AppKit
import XCTest
@testable import Toolbox

final class WindowGalleryTests: XCTestCase {
    func testRowsFitWithoutDroppingWindows() {
        let sizes = [CGSize(width: 600, height: 900), CGSize(width: 1440, height: 900),
                     CGSize(width: 810, height: 600), CGSize(width: 1200, height: 800)]
        for width: CGFloat in [180, 440, 910, 1500] {
            let layout = WindowGalleryLayout(sizes: sizes, available: CGSize(width: width, height: 900))
            XCTAssertEqual(layout.rows.flatMap { $0.map(\.id) }, Array(sizes.indices))
            for row in layout.rows {
                let gaps = CGFloat(row.count - 1) * WindowGalleryLayout.gap
                XCTAssertLessThanOrEqual(row.reduce(gaps) { $0 + $1.size.width }, width)
                for tile in row {
                    let original = sizes[tile.id]
                    XCTAssertEqual(tile.size.width / tile.size.height, original.width / original.height, accuracy: 0.001)
                }
            }
        }
    }

    func testFourMixedWindowsFitWithoutScrolling() {
        let sizes = [0.72, 1.46, 1.30, 1.68].map { CGSize(width: $0 * 500, height: 500) }
        let available = CGSize(width: 732, height: 810)
        let layout = WindowGalleryLayout(sizes: sizes, available: available)
        XCTAssertEqual(layout.rows.count, 2)
        let height = layout.rows.reduce(CGFloat.zero) { total, row in
            total + 30 + (row.map { $0.size.height }.max() ?? 0)
        }
        XCTAssertLessThanOrEqual(height + WindowGalleryLayout.gap, available.height)
    }

    func testOverlappingDocumentsNeedAnUnambiguousMatch() {
        let frame = CGRect(x: -650, y: 50, width: 630, height: 500)
        let owner = WindowOwner(pid: 12, bundle: "test", name: "Example")
        let target = WindowTarget(owner: owner, element: AXUIElementCreateApplication(owner.pid))
        let choice = WindowChoice(target: target, title: "One", frame: frame)
        func candidate(_ id: CGWindowID, _ title: String, pid: pid_t = 12, visible: Bool = true) -> WindowCandidate {
            WindowCandidate(id: id, pid: pid, app: "Example", title: title, layer: 0, isOnScreen: visible, frame: frame)
        }
        XCTAssertNil(choice.previewID(in: [candidate(1, "One", pid: 10), candidate(2, "One", visible: false)]))
        XCTAssertEqual(choice.previewID(in: [candidate(3, "Two"), candidate(4, "One")]), 4)
        XCTAssertNil(choice.previewID(in: [candidate(3, "One"), candidate(4, "One")]))
        XCTAssertNil(choice.previewID(in: [candidate(3, ""), candidate(4, "")]))
    }
}
