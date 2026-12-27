import XCTest
import BBPlayerCore
@testable import BBPlayerMac

final class PlaylistPolishTests: XCTestCase {
    func testLocalDurationIncludesUnloadedTracksAndObservesMembershipChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let playlist = Playlist(title: "Long playlist")
        let songs = (0..<205).map { index in
            Track(bvid: "sample\(index)", title: index == 204 ? "Song 100%" : "Song \(index)",
                  duration: index == 203 ? 0 : 12)
        }
        try database.savePlaylist(playlist, tracks: songs)
        let firstPage = try database.tracks(playlistID: playlist.id)
        XCTAssertEqual(firstPage.count, 100)

        var updates = database.playlistDurations(playlistID: playlist.id).makeAsyncIterator()
        let initial = try await updates.next()
        let full = try XCTUnwrap(initial)
        XCTAssertEqual(full.trackCount, 205)
        XCTAssertEqual(full.knownCount, 204)
        XCTAssertEqual(full.seconds, 2448)
        XCTAssertEqual(PlaylistTimeSummary.text(count: 205, tracks: firstPage, hasMore: true, filtered: false, fullDuration: full),
                       "205 首 · 已知时长 40:48")

        var filteredUpdates = database.playlistDurations(playlistID: playlist.id, query: " % ").makeAsyncIterator()
        let filtered = try await filteredUpdates.next()
        XCTAssertEqual(filtered?.trackCount, 1)
        XCTAssertEqual(PlaylistTimeSummary.text(count: 205, tracks: [], hasMore: true, filtered: true, fullDuration: filtered),
                       "筛选结果 1 首 · 总时长 0:12")

        try database.removeTrack(songs[203].id, from: playlist.id)
        let changed = try await updates.next()
        XCTAssertEqual(changed?.trackCount, 204)
        XCTAssertEqual(PlaylistTimeSummary.text(count: 204, tracks: firstPage, hasMore: true, filtered: false, fullDuration: changed),
                       "204 首 · 总时长 40:48")
    }

    func testPlaylistDurationSeparatesFullLoadedAndUnknownDurations() {
        let songs = [Track(bvid: "sample1", title: "One", duration: 120),
                     Track(bvid: "sample2", title: "Two", duration: 48)]
        XCTAssertEqual(PlaylistTimeSummary.text(count: 2, tracks: songs, hasMore: false, filtered: false),
                       "2 首 · 总时长 2:48")
        XCTAssertEqual(PlaylistTimeSummary.text(count: 5, tracks: songs, hasMore: true, filtered: false),
                       "已加载 2 首 / 共 5 首 · 已加载时长 2:48")
        XCTAssertEqual(PlaylistTimeSummary.text(count: 5, tracks: songs, hasMore: false, filtered: true),
                       "筛选结果 2 首 · 总时长 2:48")
        let partial = songs + [Track(bvid: "sample3", title: "Unknown")]
        XCTAssertEqual(PlaylistTimeSummary.text(count: 3, tracks: partial, hasMore: false, filtered: false),
                       "3 首 · 已知时长 2:48")
    }

    func testAnchorIgnoresOffscreenRowsAndKeepsPartiallyVisibleRow() {
        let frames = ["previous": CGRect(x: 0, y: -40, width: 60, height: 40),
                      "first": CGRect(x: 0, y: -12, width: 60, height: 40),
                      "next": CGRect(x: 0, y: 28, width: 60, height: 40)]
        XCTAssertEqual(VisibleSongFrames.first(in: frames), "first")
        XCTAssertNil(VisibleSongFrames.first(in: [:]))
    }

    func testCoverDoesNotCollapseUntilItLeavesTheViewport() {
        let cover = VisibleSongFrames.coverID("music")
        let frames = [cover: CGRect(x: 0, y: -159, width: 600, height: 160),
                      "row": CGRect(x: 0, y: 1, width: 600, height: 44)]
        XCTAssertEqual(VisibleSongFrames.first(in: frames, height: 300), cover)
        let shifted = frames.mapValues { $0.offsetBy(dx: 0, dy: -1) }
        XCTAssertEqual(VisibleSongFrames.first(in: shifted, height: 300), "row")
        let viewport = CGRect(x: 0, y: 0, width: 600, height: 300)
        XCTAssertNil(VisibleSongFrames.first(in: [VisibleSongFrames.viewportID: viewport], height: viewport.height))
        XCTAssertNil(VisibleSongFrames.first(in: ["preloaded": CGRect(x: 0, y: 300, width: 600, height: 44)],
                                             height: 300))
        XCTAssertNil(VisibleSongFrames.first(in: frames, height: 0))
    }

    func testPlaybackIndicatorOnlyAppliesToTheCurrentSong() {
        let other = SongRowPlaybackStatus(trackID: "next", currentID: "current", playing: true, requested: true)
        XCTAssertNil(other.indicator)
        XCTAssertFalse(other.canPause)
        XCTAssertEqual(SongRowPlaybackStatus(trackID: "current", currentID: "current", playing: false, requested: true), .starting)
        let playing = SongRowPlaybackStatus(trackID: "current", currentID: "current", playing: true, requested: true)
        XCTAssertEqual(playing.indicator?.symbol, "waveform")
        XCTAssertTrue(playing.canPause)
        let paused = SongRowPlaybackStatus(trackID: "current", currentID: "current", playing: false, requested: false)
        XCTAssertEqual(paused, .paused)
        XCTAssertFalse(paused.canPause)
    }

    func testInvalidDurationsNeverBecomeTotalsOrKnownFilterMatches() {
        let invalid = [0.0, -1, .nan, .infinity]
        let songs = invalid.enumerated().map { Track(bvid: String($0.offset), title: "Invalid", duration: $0.element) }
        XCTAssertEqual(PlaylistTimeSummary.text(count: 4, tracks: songs, hasMore: false, filtered: false),
                       "4 首 · 时长未知")
        for value in invalid {
            XCTAssertTrue(SearchDuration.any.includes(value))
            XCTAssertFalse(SearchDuration.short.includes(value))
            XCTAssertFalse(SearchDuration.medium.includes(value))
            XCTAssertFalse(SearchDuration.long.includes(value))
        }
    }

    func testDurationSortingPreservesTiesAndPutsUnknownLast() {
        let songs = [0.0, 360, 180, -1, 180, .nan].enumerated().map {
            Track(bvid: String($0.offset), title: "Sample", duration: $0.element)
        }
        XCTAssertEqual(PlaylistSortOrder.durationAscending.ordered(songs).map(\.bvid), ["2", "4", "1", "0", "3", "5"])
        XCTAssertEqual(PlaylistSortOrder.durationDescending.ordered(songs).map(\.bvid), ["1", "2", "4", "0", "3", "5"])
        XCTAssertFalse(SearchDuration.short.includes(180))
        XCTAssertTrue(SearchDuration.medium.includes(180))
        XCTAssertFalse(SearchDuration.medium.includes(360))
        XCTAssertTrue(SearchDuration.long.includes(360))
    }
}
