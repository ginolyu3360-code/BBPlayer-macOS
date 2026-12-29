import XCTest
@testable import BBPlayerMac

final class MosaicTests: XCTestCase {
    func testReflowKeepsAllQueueOffsetsAndFeaturesCurrent() {
        for width in [460.0, 570, 772, 1200] {
            for dense in [true, false] {
                let layout = MosaicLayout(width: width, dense: dense, count: 1000)
                for focus in [0, 100, 998, 999] {
                    let rows = (0..<layout.rows).map { layout.items($0, focus: focus) }
                    XCTAssertEqual(rows.flatMap { $0 }.sorted(), Array(0..<1000))
                    XCTAssertEqual(rows[focus / layout.capacity].first, focus)
                    XCTAssertTrue(rows.allSatisfy { $0.count <= layout.capacity })
                }
                XCTAssertTrue(layout.items(layout.rows, focus: nil).isEmpty)
                XCTAssertEqual(layout.items(0, focus: nil), Array(0..<layout.capacity))
            }
        }
    }

    func testGlowAndBackdropLimits() {
        XCTAssertEqual(LyricGlow.radius(time: 1, strength: 1, moving: false), 0)
        XCTAssertEqual(LyricGlow.radius(time: 1, strength: 0, moving: true), 0)
        XCTAssertEqual(LyricGlow.radius(time: 0.75, strength: 2, moving: true), 7, accuracy: 0.001)
        XCTAssertEqual(LyricGlow.radius(time: .nan, strength: 1, moving: true), 0)
        XCTAssertEqual(BackdropQuality.low.layers(.orbit), 1)
        XCTAssertEqual(BackdropQuality.high.layers(.orbit), 3)
        XCTAssertEqual(BackdropQuality.normal.interval, 0.125)
    }
}
