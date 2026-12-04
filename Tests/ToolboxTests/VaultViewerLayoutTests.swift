import SwiftUI
import XCTest
@testable import Toolbox

final class VaultViewerLayoutTests: XCTestCase {
    private let portrait = VaultViewerLayout(picture: CGSize(width: 600, height: 800), area: CGSize(width: 1200, height: 700), smallestWidth: 120)

    func testOpensFittedAndKeepsProportionsAtEverySize() {
        let opening = portrait.size(chosenWidth: nil)
        XCTAssertEqual(opening.height, 700 - 2 * VaultViewerLayout.openingMargin.height, accuracy: 0.01)
        for width: CGFloat in [-50, 0, 200, 400, 5000] {
            let size = portrait.size(chosenWidth: width)
            XCTAssertEqual(size.width / size.height, 0.75, accuracy: 0.001)
        }
    }

    func testStaysBetweenTheSmallestWidthAndTheWindow() {
        XCTAssertEqual(portrait.size(chosenWidth: -50).width, 120)
        XCTAssertEqual(portrait.size(chosenWidth: 5000).height, 700 - 2 * VaultViewerLayout.edgeMargin.height, accuracy: 0.01)
    }

    func testEveryGripPulledOutwardsGrowsThePicture() {
        let size = CGSize(width: 300, height: 400)
        for handle in ResizeHandle.allCases {
            let pulled = CGSize(width: handle.dx == 0 ? 300 : 330, height: handle.dy == 0 ? 400 : 440)
            XCTAssertEqual(handle.factor(from: size, to: pulled), 1.1, accuracy: 0.001, "\(handle)")
        }
    }

    func testZoomKeepsTheSpotUnderTheFingers() {
        let anchor = UnitPoint(x: 0.75, y: 0.4)
        let zoom = VaultPhotoZoom().zoomed(to: 2, around: anchor)
        XCTAssertEqual(zoom.scale, 2)
        XCTAssertEqual(0.25 * zoom.scale + zoom.shift.width, 0.25, accuracy: 0.001)
        XCTAssertEqual(-0.1 * zoom.scale + zoom.shift.height, -0.1, accuracy: 0.001)
    }

    func testZoomStaysInRangeAndZoomingOutCentersThePhoto() {
        XCTAssertEqual(VaultPhotoZoom().zoomed(to: 99).scale, VaultPhotoZoom.range.upperBound)
        XCTAssertEqual(VaultPhotoZoom().zoomed(to: 4, around: .topLeading).zoomed(to: 0.2), VaultPhotoZoom())
    }

    func testAPhotoCannotBeDraggedOutOfItsFrame() {
        let frame = CGSize(width: 300, height: 400)
        let far = CGSize(width: 9000, height: -9000)
        XCTAssertEqual(VaultPhotoZoom().moved(by: far, in: frame), VaultPhotoZoom())
        XCTAssertEqual(VaultPhotoZoom().zoomed(to: 3).moved(by: far, in: frame).shift, CGSize(width: 1, height: -1))
    }

    @MainActor
    func testTheZoomKeysWork() throws {
        let zoom = Locked(VaultPhotoZoom())
        let controls = VaultZoomControls(zoom: Binding(get: { zoom.value }, set: { zoom.set($0) }))
        for (key, modifiers) in [("=", NSEvent.ModifierFlags.command), ("+", [.command, .shift])] {
            zoom.set(VaultPhotoZoom())
            XCTAssertTrue(try press(key, modifiers, in: controls), "⌘\(key)")
            XCTAssertEqual(zoom.value.scale, VaultPhotoZoom.step, "⌘\(key)")
        }
        zoom.set(VaultPhotoZoom().zoomed(to: VaultPhotoZoom.step))
        XCTAssertTrue(try press("-", .command, in: controls))
        XCTAssertEqual(zoom.value.scale, 1)
        zoom.set(VaultPhotoZoom().zoomed(to: 4))
        XCTAssertTrue(try press("0", .command, in: controls))
        XCTAssertEqual(zoom.value, VaultPhotoZoom())
    }

    @MainActor
    private func press(_ key: String, _ modifiers: NSEvent.ModifierFlags, in controls: VaultZoomControls) throws -> Bool {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: controls)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let keyCodes: [String: UInt16] = ["=": 24, "+": 24, "-": 27, "0": 29]
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                                   windowNumber: window.windowNumber, context: nil, characters: key,
                                                   charactersIgnoringModifiers: key, isARepeat: false, keyCode: try XCTUnwrap(keyCodes[key])))
        return window.performKeyEquivalent(with: event)
    }
}
