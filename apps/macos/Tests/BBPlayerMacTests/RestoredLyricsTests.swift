import Foundation
import XCTest
import BBPlayerCore
@testable import BBPlayerMac

final class RestoredLyricsTests: XCTestCase {
    @MainActor func testPausedStartupDisplaysCachedLyricsAtRestoredPosition() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let other = Track(bvid: "other", title: "Other track")
        let current = Track(bvid: "current", title: "Paused track", duration: 120)
        var snapshot = PlaybackSnapshot()
        snapshot.queue = [other, current]
        snapshot.index = 1
        snapshot.position = 18
        snapshot.rate = 1.25
        try database.saveState(snapshot, key: "playback")
        try database.saveLyrics(LyricsParser.parse("[00:00.00]Other text"), trackID: other.id, synchronize: false)
        var document = LyricsParser.parse("[00:15.00]First line\n[00:18.50]Second line\n[00:22.00]Last line",
                                         translation: "[00:18.50]Translated line", source: "fixture")
        document.offset = 0.75
        try database.saveLyrics(document, trackID: current.id, synchronize: false)

        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        XCTAssertEqual(model.player.currentTrack?.id, current.id)
        XCTAssertEqual(model.player.position, snapshot.position)
        XCTAssertEqual(model.player.snapshot.rate, snapshot.rate)
        XCTAssertEqual(model.player.lyrics.lines, document.lines)
        XCTAssertEqual(model.player.lyrics.offset, document.offset)
        XCTAssertEqual(model.player.lyrics.index(at: model.player.position), 1)
        XCTAssertFalse(model.player.isPlaybackRequested)
        XCTAssertFalse(model.player.isLoading)
        XCTAssertFalse(model.player.isPlaying)
    }

    @MainActor func testPausedStartupWithNoCachedLyricsKeepsLyricsEmpty() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let other = Track(bvid: "cached", title: "Other track")
        let current = Track(bvid: "uncached", title: "Paused track")
        var snapshot = PlaybackSnapshot()
        snapshot.queue = [other, current]
        snapshot.index = 1
        try database.saveState(snapshot, key: "playback")
        let lyrics = LyricsParser.parse("[00:00.00]Other text")
        try database.saveLyrics(lyrics, trackID: other.id, synchronize: false)

        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        XCTAssertEqual(model.player.currentTrack?.id, current.id)
        XCTAssertTrue(model.player.lyrics.lines.isEmpty)
        XCTAssertNil(model.lyricMessage)
        XCTAssertFalse(model.player.isPlaybackRequested)
        XCTAssertNil(try database.lyrics(trackID: current.id))
    }

    @MainActor func testFailedLibraryRestoreReattachesCachedLyricsToPausedEngine() async throws {
        let suite = "restored-lyrics-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let database = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let track = Track(bvid: "restore", title: "Paused track", duration: 120)
        var snapshot = PlaybackSnapshot()
        snapshot.queue = [track]
        snapshot.position = 30
        try database.saveState(snapshot, key: "playback")
        let lyrics = LyricsParser.parse("[00:20.00]Cached text")
        try database.saveLyrics(lyrics, trackID: track.id, synchronize: false, track: track)

        let model = try AppModel(dataRoot: root, playlistSortDefaults: defaults, accountDefaults: defaults)
        defer { model.shutdown() }
        model.lan = LANSyncController(model: model, defaults: defaults)
        model.player.preferences.autoplay = true
        let oldPlayer = model.player
        let file = root.appendingPathComponent("fixture.bbbackup")
        try model.backups.export(to: file)
        let prepared = try model.backups.prepareRestore(from: file)
        try Data("Backup directory blocked by a file".utf8).write(to: model.backups.directory)

        do {
            try await model.restoreLibrary(prepared)
            XCTFail("Restore should fail when its protection directory is unavailable")
        } catch {
            XCTAssertEqual((error as NSError).domain, NSCocoaErrorDomain)
        }
        XCTAssertFalse(model.player === oldPlayer)
        XCTAssertEqual(model.player.currentTrack?.id, track.id)
        XCTAssertEqual(model.player.position, snapshot.position)
        XCTAssertEqual(model.player.lyrics.lines, lyrics.lines)
        XCTAssertTrue(model.player.preferences.autoplay)
        XCTAssertFalse(model.player.isPlaybackRequested)
        XCTAssertFalse(model.player.isLoading)
    }
}
