import AppKit
import BBPlayerCore
import XCTest
@testable import BBPlayerMac

final class PlaylistOrganizationViewTests: XCTestCase {
    @MainActor func testSidebarDragAndFoldersPersistAcrossRelaunch() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = Playlist(title: "Source")
        let destination = Playlist(title: "Destination")
        let tracks = (0..<2).map { Track(bvid: "sidebar\($0)", title: "Song \($0)") }
        do {
            let database = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
            try database.savePlaylist(source, tracks: tracks)
            try database.savePlaylist(destination, tracks: [])
        }
        do {
            let model = try AppModel(dataRoot: root)
            defer { model.shutdown() }
            model.openLocalPlaylist(source)
            model.createPlaylistFolder("Road trips")
            let folder = try XCTUnwrap(model.playlistFolders.first)
            model.placePlaylist(destination, in: folder)
            XCTAssertEqual(model.playlists(in: folder).map(\.id), [destination.id])
            model.togglePin(for: destination)
            XCTAssertEqual(model.pinnedPlaylists.map(\.id), [destination.id])
            XCTAssertEqual(model.playlists(in: folder).map(\.id), [])
            let token = model.beginPlaylistTrackDrag(tracks[0], additional: tracks)
            model.addDraggedTracks(UUID(), to: destination)
            XCTAssertTrue(try model.database.playlistTracks(playlistID: destination.id).isEmpty)
            model.addDraggedTracks(token, to: destination)
            XCTAssertEqual(try model.database.playlistTracks(playlistID: destination.id), tracks)
            XCTAssertEqual(try model.database.playlistTracks(playlistID: source.id), tracks)
        }
        let reopened = try AppModel(dataRoot: root)
        defer { reopened.shutdown() }
        let folder = try XCTUnwrap(reopened.playlistFolders.first)
        XCTAssertEqual(folder.name, "Road trips")
        XCTAssertEqual(reopened.pinnedPlaylists.map(\.id), [destination.id])
        reopened.togglePin(for: destination)
        XCTAssertEqual(reopened.playlists(in: folder).map(\.id), [destination.id])
        reopened.deletePlaylistFolder(folder)
        XCTAssertTrue(reopened.playlistFolders.isEmpty)
        XCTAssertEqual(Set(reopened.unfiledPlaylists.map(\.id)), [source.id, destination.id])
        XCTAssertEqual(try reopened.database.playlistTracks(playlistID: destination.id), tracks)
    }
}
