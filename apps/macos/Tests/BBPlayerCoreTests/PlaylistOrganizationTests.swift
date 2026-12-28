import GRDB
import XCTest
@testable import BBPlayerCore

final class PlaylistOrganizationTests: XCTestCase {
    func testCompoundFilterUsesTheEntirePlaylistAndPersistsKnownDates() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("library.sqlite")
        let database = try LibraryDatabase(url: url)
        let playlist = Playlist(title: "Library")
        var tracks = (0..<205).map { Track(bvid: "compound\($0)", title: "Song \($0)", artist: "Performer", duration: 90) }
        tracks[0].title = "100%_ Match"
        tracks[0].duration = 240
        tracks[1].title = "100%_ Another"
        tracks[1].duration = 240
        tracks[1].artist = "Guest"
        tracks[204].title = "100%_ Last"
        tracks[204].duration = 180
        try database.savePlaylist(playlist, tracks: tracks)
        try await database.pool.write { [sourceID = tracks[0].id] db in
            // Simulate an existing member that predates the new tracking.
            try db.execute(sql: """
                DELETE FROM playlist_addition WHERE playlist_id=? AND song_id=(SELECT song_id FROM song_source WHERE source_id=?)
                """, arguments: [playlist.id, sourceID])
        }
        try database.savePlaylist(playlist, tracks: tracks)
        try database.append(tracks[0], to: playlist.id)
        XCTAssertEqual(try database.tracks(playlistID: playlist.id).count, 100)
        let recent = PlaylistTrackFilter(query: "100%_", artist: "performer", duration: .medium,
                                         added: .since(Date().addingTimeInterval(-60)))
        XCTAssertEqual(try database.playlistTracks(playlistID: playlist.id, filter: recent, limit: 100), [tracks[204]])
        do {
            var observation = database.playlistDurations(playlistID: playlist.id, filter: recent).makeAsyncIterator()
            let duration = try await observation.next()
            XCTAssertEqual(duration, PlaylistDuration(trackCount: 1, knownCount: 1, seconds: 180))
        }
        try database.deletePlaylist(playlist.id)
        try database.restoreDeletedPlaylist()
        try database.pool.close()
        let reopened = try LibraryDatabase(url: url)
        XCTAssertEqual(try reopened.playlistTracks(playlistID: playlist.id, filter: recent), [tracks[204]])
        let unknown = PlaylistTrackFilter(query: "100%_", artist: "performer", duration: .medium, added: .unknown)
        XCTAssertEqual(try reopened.playlistTracks(playlistID: playlist.id, filter: unknown), [tracks[0]])
        try reopened.removeTrack(tracks[0].id, from: playlist.id)
        try reopened.append(tracks[0], to: playlist.id)
        XCTAssertEqual(try reopened.playlistTracks(playlistID: playlist.id, filter: recent), [tracks[204], tracks[0]])
    }

    func testRelativeReorderMovesAcrossLoadedPagesAndDoesNotTouchOtherPlaylists() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let playlist = Playlist(title: "Order")
        let other = Playlist(title: "Other")
        let tracks = (0..<205).map { Track(bvid: "reorder\($0)", title: "Track \($0)") }
        try database.savePlaylist(playlist, tracks: tracks)
        try database.savePlaylist(other, tracks: [tracks[202], tracks[2]])
        // Removing an entry leaves a hole in sort_order.
        try database.removeTrack(tracks[100].id, from: playlist.id)
        XCTAssertTrue(try database.moveTrack(tracks[202].id, in: playlist.id, relativeTo: tracks[2].id, after: false))
        XCTAssertEqual(try database.tracks(playlistID: playlist.id, limit: 5), [tracks[0], tracks[1], tracks[202], tracks[2], tracks[3]])
        XCTAssertTrue(try database.moveTrack(tracks[202].id, in: playlist.id, relativeTo: tracks[204].id, after: true))
        XCTAssertEqual(Array(try database.playlistTracks(playlistID: playlist.id).suffix(4)), [tracks[201], tracks[203], tracks[204], tracks[202]])
        XCTAssertFalse(try database.moveTrack(tracks[202].id, in: playlist.id, relativeTo: tracks[204].id, after: true))
        XCTAssertFalse(try database.moveTrack(tracks[202].id, in: playlist.id, relativeTo: "missing", after: true))
        XCTAssertEqual(try database.tracks(playlistID: other.id), [tracks[202], tracks[2]])
    }
}
