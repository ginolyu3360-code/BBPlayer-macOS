import AppKit
import BBPlayerCore
import XCTest
@testable import BBPlayerMac

final class PolishTests: XCTestCase {
    func testWallIndexPreservesFirstCoverPerArtist() {
        let songs = (0..<10000).map { i in
            Track(bvid: String(i), title: "Track", artist: "Artist \(i % 3)",
                  coverURL: URL(fileURLWithPath: "/\(i % 100).png"))
        }
        let index = WallIndex(songs)
        XCTAssertEqual(index.all, Array(songs.prefix(100)))
        XCTAssertEqual(index.artists.count, 3)
        XCTAssertEqual(index.songs(for: "Artist 1").count, 100)
        XCTAssertEqual(index.songs(for: "Artist 1").first, songs[1])
        XCTAssertTrue(index.songs(for: "Unknown").isEmpty)
        XCTAssertEqual(WallIndex.destination(0, delta: -4, count: 10), 0)
        XCTAssertEqual(WallIndex.destination(6, delta: 4, count: 10), 9)
        XCTAssertEqual(WallIndex.destination(6, delta: -4, count: 10), 2)
    }

    func testLyricFollowOnlyAnimatesNormalAdvance() {
        func duration(_ from: Int?, reduced: Bool = false) -> Double {
            LyricMotion.glide.followDuration(from: from, to: 7, interval: 0.4, rate: 2, reduced: reduced)
        }
        XCTAssertEqual(duration(6), 0.1)
        XCTAssertEqual(duration(6, reduced: true), 0)
        XCTAssertEqual(duration(nil), 0)
        XCTAssertEqual(duration(7), 0)
        XCTAssertEqual(duration(1), 0)
        XCTAssertEqual(duration(8), 0)
    }

    func testThumbnailCannotSubstituteForFullArtwork() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: file)
        let loader = ArtworkLoader()
        _ = try await loader.image(file, thumbnail: true)
        XCTAssertNil(loader.cachedImage(file, thumbnail: false))
        _ = try await loader.image(file)
        XCTAssertEqual(loader.cachedImage(file, thumbnail: false)?.size.width, 256)
        XCTAssertEqual(loader.cachedImage(file, thumbnail: true)?.size.width, 128)
    }
}
