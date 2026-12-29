import BBPlayerCore
import XCTest
@testable import BBPlayerMac

final class QueueGalleryTests: XCTestCase {
    func testSelectionUsesOriginalPositionEvenWithSharedCoversAndRepeatedTracks() {
        let cover = URL(fileURLWithPath: "/album.png")
        let a = Track(bvid: "A", title: "Echo", artist: "River", coverURL: cover)
        let b = Track(bvid: "B", title: "Rain", artist: "River", coverURL: cover)
        let queue = [a, b, a]
        let search = QueueGallerySearch(queue: queue, query: "river ECHO")
        XCTAssertEqual(search.matches(), [0, 2])
        XCTAssertEqual(search.destination(1, in: search.matches(), live: queue), 2)
        XCTAssertNil(search.destination(1, in: search.matches(), live: [a, a, b]))
        XCTAssertNil(search.destination(1, in: search.matches(), live: [a]))
        XCTAssertNil(search.destination(0, in: [], live: queue))
        XCTAssertEqual(QueueGallerySearch(queue: queue, query: "  ").matches(), [0, 1, 2])
    }

    func testGallerySearchAgreesWithListForLargeQueue() {
        let queue = (0..<10000).map { Track(bvid: "BV\($0)", title: "Track \($0)", artist: "Set \($0 % 3)") }
        let request = QueueGallerySearch(queue: queue, query: "BV99 Set")
        XCTAssertEqual(request.matches(), QueueRow.rows(queue, matching: request.query).map(\.index))
        XCTAssertEqual(request.matches().last, 9999)
    }
}
