import XCTest
import BBPlayerCore

final class ListeningShelfTests: XCTestCase {
    func testFavoritesResumeDiscoveryAndCollageUseActiveLibrary() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("test.sqlite"))
        let tracks = (0..<24).map { n in
            Track(bvid: "fixture\(n)", title: "Song \(n)",
                  coverURL: URL(string: "https://example.invalid/\(n / 2).jpg"), duration: n < 2 ? 1000 : 60)
        }
        let playlist = Playlist(title: "Collection")
        try db.savePlaylist(playlist, tracks: tracks)
        let artwork = try db.playlistArtwork(playlist.id)
        XCTAssertEqual(artwork, [0,2,4,6].compactMap { tracks[$0].coverURL })
        try db.saveResume(trackID: tracks[0].id, position: 72, rate: 1)
        try db.saveResume(trackID: tracks[1].id, position: 999.8, rate: 1)
        try db.saveResume(trackID: tracks[2].id, position: 15, rate: 1)
        let other = Track(bvid: "history", title: "Outside library")
        try db.checkpointHistory(id: "h", track: other, started: Date(), listened: 30, completed: false)
        let shelves = try db.listeningShelves()
        XCTAssertEqual(shelves.unfinished, [tracks[0]])
        XCTAssertEqual(shelves.resumePositions, [tracks[0].id: 72])
        XCTAssertEqual(Set(shelves.discovery).count, 12)
        XCTAssertTrue(Set(shelves.discovery).isSubset(of: Set(tracks)))
        try db.setLiked(true, track: tracks[0])
        try db.setLiked(true, track: tracks[3])
        try db.setLiked(false, track: tracks[0])
        try db.setLiked(true, track: tracks[0])
        var favorites = db.recentFavorites().makeAsyncIterator()
        let initial = try await favorites.next()
        XCTAssertEqual(initial, [tracks[0], tracks[3]])
        var likes = db.likeChanges(for: tracks[3].id).makeAsyncIterator()
        let before = try await likes.next()
        XCTAssertEqual(before, true)
        try db.setLiked(false, track: tracks[3])
        let after = try await likes.next()
        XCTAssertEqual(after, false)
        let changed = try await favorites.next()
        XCTAssertEqual(changed, [tracks[0]])
    }

    func testResumePositionsUseTrackIDsAndFollowSavedChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("test.sqlite"))
        let first = Track(bvid: "series", cid: 1, title: "Episode", duration: 900)
        let second = Track(bvid: "series", cid: 2, title: "Episode", duration: 1200)
        try db.savePlaylist(Playlist(title: "Episodes"), tracks: [first, second])
        let started = Date()
        try db.checkpointHistory(id: "first", track: first, started: started, listened: 44, completed: false)
        try db.checkpointHistory(id: "second", track: second, started: started.addingTimeInterval(60), listened: 21, completed: false)
        try db.saveResume(trackID: first.id, position: 45.5, rate: 1)
        try db.saveResume(trackID: second.id, position: 23, rate: 1.25)

        let shelves = try db.listeningShelves()
        XCTAssertEqual(shelves.unfinished, [second, first])
        XCTAssertEqual(shelves.resumePositions, [first.id: 45.5, second.id: 23])

        try db.saveResume(trackID: first.id, position: 62, rate: 1)
        try db.saveResume(trackID: second.id, position: 0, rate: 1.25)
        let updated = try db.listeningShelves()
        XCTAssertEqual(updated.unfinished, [first])
        XCTAssertEqual(updated.resumePositions, [first.id: 62])
    }
}
