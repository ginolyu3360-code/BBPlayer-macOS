import XCTest
@testable import BBPlayerMac

final class PlaybackPolishTests: XCTestCase {
    func testTimelineHoverIsBoundedAndRequiresValidDuration() {
        XCTAssertEqual(PlaybackAdjustment.previewTime(at: -10, width: 150, duration: 300), 0)
        XCTAssertEqual(PlaybackAdjustment.previewTime(at: 75, width: 150, duration: 300), 150)
        XCTAssertEqual(PlaybackAdjustment.previewTime(at: 160, width: 150, duration: 300), 300)
        XCTAssertNil(PlaybackAdjustment.previewTime(at: 5, width: 0, duration: 300))
        XCTAssertNil(PlaybackAdjustment.previewTime(at: 5, width: 20, duration: .infinity))
        XCTAssertNil(PlaybackAdjustment.previewTime(at: .nan, width: 20, duration: 300))
    }

    func testTimelineHoverMatchesTheSlidersThumbTravel() {
        XCTAssertEqual(PlaybackAdjustment.previewTime(at: 6, width: 112, duration: 300, thumbInset: 6), 0)
        XCTAssertEqual(PlaybackAdjustment.previewTime(at: 31, width: 112, duration: 300, thumbInset: 6), 75)
        XCTAssertEqual(PlaybackAdjustment.previewTime(at: 106, width: 112, duration: 300, thumbInset: 6), 300)
        XCTAssertNil(PlaybackAdjustment.previewTime(at: 6, width: 12, duration: 300, thumbInset: 6))
    }

    func testDragUsesFinalDurationAndNeverSeeksANewSong() {
        var drag = PlaybackScrub(trackID: "a", position: 15)
        drag.update(109, for: "a")
        XCTAssertEqual(drag.target(for: "a", duration: 120), 109)
        XCTAssertEqual(drag.target(for: "a", duration: 100), 100)
        XCTAssertNil(drag.target(for: "a", duration: 0))
        XCTAssertNil(drag.target(for: "a", duration: .nan))
        XCTAssertNil(drag.target(for: "b", duration: 120))
        drag.update(19, for: "b")
        drag.update(20, for: "a")
        XCTAssertNil(drag.target(for: "a", duration: 120))
    }

    func testTrackChangeCancelsDragEvenWhenTheSameSongReturns() {
        var drag = PlaybackScrub(trackID: "a", position: 15)
        drag.invalidate()
        drag.update(60, for: "a")
        XCTAssertNil(drag.target(for: "a", duration: 120))
    }

    func testWheelVolumeIsBoundedAndScalesPreciseScrolling() {
        XCTAssertEqual(PlaybackAdjustment.volume(0.5, delta: 1, precise: false), 0.54, accuracy: 0.00001)
        XCTAssertEqual(PlaybackAdjustment.volume(0.5, delta: 1, precise: true), 0.502, accuracy: 0.00001)
        XCTAssertEqual(PlaybackAdjustment.volume(0.5, delta: -500, precise: true), 0.42, accuracy: 0.00001)
        XCTAssertEqual(PlaybackAdjustment.volume(0.98, delta: 2, precise: false), 1)
        XCTAssertEqual(PlaybackAdjustment.volume(0.02, delta: -2, precise: false), 0)
        XCTAssertEqual(PlaybackAdjustment.volume(0.5, delta: .nan, precise: true), 0.5)
        XCTAssertEqual(PlaybackAdjustment.volume(.infinity, delta: 1, precise: false), 0)
        XCTAssertEqual(PlaybackAdjustment.volume(1.1, delta: .nan, precise: false), 1)
    }
}
