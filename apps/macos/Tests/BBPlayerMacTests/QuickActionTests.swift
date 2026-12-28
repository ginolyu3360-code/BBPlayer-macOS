import AppKit
import BBPlayerCore
import XCTest
@testable import BBPlayerMac

final class QuickActionTests: XCTestCase {
    @MainActor func testQueryRankingAndContext() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        XCTAssertTrue(QuickAction.results("下一首", model: model).allSatisfy { $0.title != "下一首" })
        XCTAssertFalse(QuickAction.results("", model: model).contains { $0.title == "批量整理歌单" })
        XCTAssertEqual(QuickAction.results("蓝牙 延迟", model: model).first?.title, "设置 · 歌词")
        XCTAssertEqual(QuickAction.results("eq", model: model).first?.title, "设置 · 均衡器")
        XCTAssertEqual(QuickAction.results("huancun", model: model).first?.title, "设置 · 音频缓存")
        XCTAssertTrue(QuickAction.results("无此命令", model: model).isEmpty)
        model.createPlaylist("夜间 播放队列")
        model.createPlaylist("夜间 播放队列")
        let results = QuickAction.results("播放队列", model: model)
        XCTAssertEqual(results.first?.title, "播放队列")
        XCTAssertEqual(Set(results.map(\.id)).count, 3)
        XCTAssertEqual(QuickAction.results("歌单 夜间", model: model).count, 2)
    }

    @MainActor func testBatchOrganizationPersistsWithoutChangingSongsOrOtherLists() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        let track = Track(bvid: "batch-fixture", title: "Track")
        for name in ["A", "B", "C"] { model.createPlaylist(name, tracks: [track]) }
        model.createPlaylistFolder("通勤")
        let folder = try XCTUnwrap(model.playlistFolders.first)
        let ids = Set(model.localPlaylists.prefix(2).map(\.id))
        XCTAssertTrue(model.organizePlaylists(ids, action: .pin(true)))
        XCTAssertTrue(model.organizePlaylists(ids, action: .move(folder.id)))
        XCTAssertFalse(model.organizePlaylists(ids.union(["missing"]), action: .pin(false)))
        XCTAssertFalse(model.organizePlaylists(ids, action: .move("missing")))
        let saved = try XCTUnwrap(model.database.state(PlaylistOrganization.self, key: "playlist-organization"))
        XCTAssertEqual(saved.pinned, ids)
        XCTAssertEqual(Set(saved.folderAssignments.keys), ids)
        XCTAssertTrue(model.organizePlaylists(ids, action: .pin(false)))
        XCTAssertEqual(Set(model.playlists(in: folder).map(\.id)), ids)
        XCTAssertTrue(model.organizePlaylists(ids, action: .move(nil)))
        XCTAssertTrue(model.playlists(in: folder).isEmpty)
        for list in model.localPlaylists {
            XCTAssertEqual(try model.database.tracks(playlistID: list.id).map(\.id), [track.id])
        }
    }
}
