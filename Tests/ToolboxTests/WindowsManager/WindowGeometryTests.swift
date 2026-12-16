import XCTest
@testable import Toolbox

final class WindowGeometryTests: XCTestCase {
    let left = CGRect(x: -1200, y: 70, width: 1200, height: 850)
    let main = CGRect(x: 0, y: 30, width: 1600, height: 970)
    func testFlip() {
        let screens = WindowScreens(primaryHeight: 1000, frames: [main, left])
        XCTAssertEqual(screens.flip(main).minY, 0)
        XCTAssertEqual(screens.flip(screens.flip(left)), left)
    }
    func testLargestOverlap() {
        let screens = WindowScreens(primaryHeight: 1000, frames: [main, left])
        XCTAssertEqual(screens.usable(for: CGRect(x: -400, y: 80, width: 500, height: 400)), left)
        XCTAssertNil(screens.usable(for: main.offsetBy(dx: 5000, dy: 0)))
    }
    func testFitAndReadback() {
        let fit = WindowScreens.fit(main, in: left)
        XCTAssertEqual(fit, left)
        XCTAssertTrue(WindowScreens.same(left.offsetBy(dx: 1, dy: -1), left))
        XCTAssertFalse(WindowScreens.same(left.offsetBy(dx: 2, dy: 0), left))
    }
}
