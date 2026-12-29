import BBPlayerCore
import XCTest
@testable import BBPlayerMac

final class LibrarySearchTests: XCTestCase {
    func testHomeSourceMigration() throws {
        let old = Data(#"{"order":["likes","playlists"],"hidden":["current"]}"#.utf8)
        var layout = HomeLayout(data: old)
        XCTAssertEqual(layout.order.first, .likes)
        XCTAssertNil(layout.playlistSource)
        layout.playlistSource = .pinned
        let saved = HomeLayout(data: layout.data)
        XCTAssertEqual(saved.playlistSource, .pinned)
        XCTAssertEqual(saved.hidden, [.current])
    }

    func testGridOrderingAndFilter() {
        let lists = [Playlist(title: "Mix 12", count: 2, summary: "通勤"),
                     Playlist(title: "Mix 2", count: 8), Playlist(title: "Jazz", count: 8)]
        XCTAssertEqual(PlaylistGridOrder.original.results(lists, matching: "mix 通勤"), [lists[0]])
        XCTAssertEqual(PlaylistGridOrder.name.results(lists, matching: "Mix"), [lists[1], lists[0]])
        XCTAssertEqual(PlaylistGridOrder.largest.results(lists, matching: ""), [lists[1], lists[2], lists[0]])
    }

    @MainActor func testLyricMatchesIncludeRepeatedLinesAndTranslations() {
        let lines = [LyricLine(start: 1, text: "光", translation: "Light", romanization: "hikari"),
                     LyricLine(start: 3, text: "光")]
        XCTAssertEqual(LyricFinder.matches(lines, query: "光"), [0, 1])
        XCTAssertEqual(LyricFinder.matches(lines, query: "light hikari"), [0])
        XCTAssertTrue(LyricFinder.matches(lines, query: "空").isEmpty)
    }

    func testQueueQueryKeepsOriginalIndicesAndDoesNotPinTracks() throws {
        let song = Track(bvid: "1", title: "雨天", artist: "QA")
        let queue = [song, Track(bvid: "2", title: "晴天"), song]
        XCTAssertNil(QuickAction.queueResults("播放队列", queue: queue))
        XCTAssertNil(QuickAction.queueResults("queue ", queue: queue))
        for query in ["队列 雨天 QA", "QUEUE qa"] {
            let actions = try XCTUnwrap(QuickAction.queueResults(query, queue: queue))
            XCTAssertEqual(actions.map(\.id), ["queue-row-0", "queue-row-2"])
            XCTAssertTrue(actions.allSatisfy(\.transient))
        }
    }
}
