import BBPlayerCore
import XCTest
@testable import BBPlayerMac

final class LibraryToolsTests: XCTestCase {
    @MainActor func testAliasesAndRecentActionsKeepOldPins() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        var history = ActionHistory(data: Data(#"{"uses":["missing","正在播放","正在播放","播放队列"],"pins":["播放队列"]}"#.utf8))
        XCTAssertEqual(history.pins, ["播放队列"])
        history.aliases = ["播放队列": "接下来"]
        let restored = ActionHistory(data: history.data)
        XCTAssertEqual(QuickAction.results("接下来", model: model, history: restored).first?.title, "播放队列")
        let actions = QuickAction.results("", model: model, history: restored)
        XCTAssertEqual(restored.recent(from: actions).map(\.title), ["正在播放", "播放队列"])
    }

    func testHistorySearchBeyondFirstPageAndRepeatedTracks() {
        var songs = (0...104).map { Track(bvid: "id\($0)", title: "Track \($0)", artist: "QA") }
        songs.append(songs[104])
        XCTAssertEqual(HistoryMatches.find(in: songs, query: "qa 104"), [songs[104]])
        XCTAssertEqual(HistoryMatches.find(in: songs, query: "id102"), [songs[102]])
    }

    func testComparisonAndAtomicRename() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let a = Playlist(title: "A", summary: "original")
        let b = Playlist(title: "B")
        let songs = (1...105).map { Track(bvid: "test\($0)", title: "Song \($0)") }
        try db.savePlaylist(a, tracks: songs)
        try db.savePlaylist(b, tracks: [songs[104], songs[2]])
        let result = try PlaylistComparison(lists: [a, b], database: db)
        XCTAssertEqual(result.songs, songs)
        XCTAssertEqual(result.shared, [songs[2], songs[104]])
        try db.renamePlaylist(b.id, title: "Changed")
        XCTAssertThrowsError(try db.prefixPlaylistTitles([a, b], prefix: "New "))
        XCTAssertEqual(try db.playlists().first(where: { $0.id == a.id })?.title, "A")
        try db.prefixPlaylistTitles(db.playlists(), prefix: "New ")
        XCTAssertEqual(try db.playlists().map(\.title), ["New A", "New Changed"])
        XCTAssertEqual(try db.playlists().first?.summary, "original")
        XCTAssertEqual(try db.playlistTracks(playlistID: a.id), songs)
    }
}
