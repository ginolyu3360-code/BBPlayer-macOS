import AppKit
import BBPlayerCore
import XCTest
@testable import BBPlayerMac

final class DesktopTests: XCTestCase {
    func testWallFiltersBeforeDeduplication() {
        let url = URL(fileURLWithPath: "/cover.png")
        let first = Track(bvid: "one", title: "A", artist: "First", coverURL: url)
        let second = Track(bvid: "two", title: "B", artist: "Second", coverURL: url)
        XCTAssertEqual(CoverWall.representatives([first, second], artist: ""), [first])
        XCTAssertEqual(CoverWall.representatives([first, second], artist: "Second"), [second])
    }

    func testPracticeMigrationAndFade() throws {
        var practice = try JSONDecoder().decode(TrackPractice.self, from: Data(#"{"bookmarks":[1.5],"volume":0.6}"#.utf8))
        XCTAssertNil(practice.names)
        practice.names = [1.5: "Intro"]
        practice.segments = [SavedSegment(name: "Verse", start: 2, end: 5)]
        XCTAssertEqual(try JSONDecoder().decode(TrackPractice.self, from: JSONEncoder().encode(practice)), practice)
        XCTAssertEqual([0, 1, 5, 9, 10].map { TrackPractice.fadeGain(time: $0, duration: 10, seconds: 2) }, [0, 0.5, 1, 0.5, 0])
        XCTAssertEqual(TrackPractice.fadeGain(time: 1, duration: 2, seconds: 8), 1)
        XCTAssertEqual(TrackPractice.fadeGain(time: 0, duration: 2, seconds: 0), 1)
    }

    func testBatchMatchingAndRollback() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        var track = Track(bvid: "fixture", title: "Unknown", source: "local")
        track.localFileURL = root.appendingPathComponent("Artist - Title.wav")
        try db.saveLocalTrack(track)
        let fixed = LocalMaintenance.correction(track)
        XCTAssertEqual(fixed.title, "Title")
        XCTAssertEqual(fixed.artist, "Artist")
        let files = ["a/Artist - Title.wav", "b/Artist - Title.wav"].map { root.appendingPathComponent($0) }
        XCTAssertTrue(LocalMaintenance.matches([track], files: files).isEmpty)
        XCTAssertEqual(LocalMaintenance.matches([track], files: [files[0]]).count, 1)
        XCTAssertThrowsError(try db.applyLocalChanges([(track, fixed), (track, fixed)]))
        XCTAssertEqual(try db.localTracks(), [track])
        try db.applyLocalChanges([(track, fixed)])
        XCTAssertEqual(try db.localTracks(), [fixed])
    }

    @MainActor func testLocalCoverRemainsReadableAfterOriginalMoves() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let input = root.appendingPathComponent("cover.png")
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: input)
        let stored = try db.localCover(input)
        try FileManager.default.moveItem(at: input, to: root.appendingPathComponent("moved.png"))
        XCTAssertNotNil(NSImage(contentsOf: stored))
    }

    @MainActor func testDockControlsUseActivePlayer() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        let delegate = AppDelegate()
        delegate.model = model
        let menu = try XCTUnwrap(delegate.applicationDockMenu(NSApp))
        XCTAssertEqual(menu.items.map(\.title), ["播放", "上一首", "下一首", "迷你播放器"])
        XCTAssertTrue(menu.items.allSatisfy { $0.target === delegate && $0.action != nil })
    }
}
