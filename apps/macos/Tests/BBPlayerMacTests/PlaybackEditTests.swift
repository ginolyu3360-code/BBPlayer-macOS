import BBPlayerCore
import XCTest
@testable import BBPlayerMac

final class PlaybackEditTests: XCTestCase {
    @MainActor func testMoveAndDeduplicateKeepActiveOccurrenceAndPosition() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let a = Track(bvid: "a", title: "A", duration: 120)
        let b = Track(bvid: "b", title: "B")
        let c = Track(bvid: "c", title: "C")
        var snapshot = PlaybackSnapshot()
        snapshot.queue = [a, b, a, c, b]
        snapshot.index = 2
        snapshot.position = 18
        try db.saveState(snapshot, key: "playback")
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        let player = model.player
        let duplicates = player.snapshot.duplicateIndices
        XCTAssertEqual(duplicates, IndexSet([0, 4]))
        player.removeDuplicates(expected: IndexSet([0]))
        XCTAssertEqual(player.snapshot.queue.count, 5)
        player.removeDuplicates(expected: duplicates)
        XCTAssertEqual(player.snapshot.queue, [b, a, c])
        XCTAssertEqual(player.snapshot.index, 1)
        player.moveQueue(fromOffsets: IndexSet([0, 2]), toOffset: 3)
        XCTAssertEqual(player.snapshot.queue, [a, b, c])
        XCTAssertEqual(player.snapshot.index, 0)
        XCTAssertEqual(player.position, 18)
        XCTAssertFalse(player.isPlaying)
    }

    func testLyricTiming() throws {
        let word = LyricWord(text: "A", start: 3, end: 4)
        let document = LyricDocument(lines: [LyricLine(start: 3, end: 5, text: "A", words: [word]),
                                              LyricLine(start: 5, text: "B")], offset: 0.5)
        XCTAssertEqual(document.loopRange(at: 0, globalOffset: 0.5, duration: 8), 2..<4)
        XCTAssertEqual(document.loopRange(at: 1, globalOffset: 0.5, duration: 8), 4..<8)
        XCTAssertNil(document.loopRange(at: 1, globalOffset: 0.5, duration: 4.1))
        XCTAssertNil(document.shiftingLine(0, by: 2))
        let shifted = try XCTUnwrap(document.shiftingLine(0, by: -0.05))
        XCTAssertEqual(shifted.lines[0].words.first?.start, 2.95)
        XCTAssertEqual(shifted.lines[0].words.first?.end, 3.95)
        XCTAssertEqual(shifted.lines[1], document.lines[1])
    }

    func testParametersRejectInvalidValues() {
        XCTAssertEqual(PlaybackParameter.parse("音量 60%", duration: 0), .volume(60))
        XCTAssertEqual(PlaybackParameter.parse("speed 1.25x", duration: 0), .rate(1.25))
        XCTAssertEqual(PlaybackParameter.parse("定时 0", duration: 0), .sleep(0))
        XCTAssertEqual(PlaybackParameter.parse("跳转 1:20", duration: 100), .seek(80))
        for query in ["定时 -1", "vol 101", "倍速 nan", "倍速 4", "seek 0:60", "跳转 100", "seek 1::1"] {
            XCTAssertNil(PlaybackParameter.parse(query, duration: 100))
        }
    }

    func testAdditionalGridOrders() {
        let lists = [Playlist(title: "A", count: 4), Playlist(title: "B", count: 2)]
        XCTAssertEqual(PlaylistGridOrder.smallest.results(lists, matching: ""), [lists[1], lists[0]])
        XCTAssertEqual(PlaylistGridOrder.reverseName.results(lists, matching: ""), [lists[1], lists[0]])
    }
}
