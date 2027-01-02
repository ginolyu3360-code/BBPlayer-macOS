import AppKit
import SwiftUI
import XCTest
import BBPlayerCore
@testable import BBPlayerMac

final class LibraryViewTests: XCTestCase {
    func testSkipHelpRespectsQueueBoundariesAndShuffle() {
        var saved = PlaybackSnapshot()
        XCTAssertEqual(saved.skipHelp(forward: true), "下一首")
        saved.queue = [Track(bvid: "a", title: "First"), Track(bvid: "b", title: "Second", artist: "Band")]
        XCTAssertTrue(saved.skipHelp(forward: true).contains("Second · Band"))
        saved.index = 1
        XCTAssertTrue(saved.skipHelp(forward: true).contains("First"))
        saved.repeatMode = .off
        XCTAssertTrue(saved.skipHelp(forward: true).contains("暂停"))
        saved.shuffled = true
        XCTAssertTrue(saved.skipHelp(forward: true).contains("随机"))
        XCTAssertTrue(saved.skipHelp(forward: false).contains("First"))
    }

    @MainActor func testSaveFilteredQueueAndIndependentLyricOffsets() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var saved = PlaybackSnapshot()
        let a = Track(bvid: "a", title: "First", artist: "Band")
        let b = Track(bvid: "b", title: "Second", artist: "Band")
        saved.queue = [b, Track(bvid: "c", title: "Other"), a, b]
        saved.index = 2
        saved.position = 12
        try LibraryDatabase(url: root.appendingPathComponent("library.sqlite")).saveState(saved, key: "playback")
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        let tracks = QueueRow.rows(model.player.snapshot.queue, matching: "band").map(\.track)
        XCTAssertFalse(model.createPlaylist("  ", tracks: tracks))
        XCTAssertTrue(model.createPlaylist("  Mix  ", tracks: tracks))
        let playlist = try XCTUnwrap(model.localPlaylists.first { $0.title == "Mix" })
        XCTAssertEqual(playlist.count, 2)
        XCTAssertEqual(try model.database.tracks(playlistID: playlist.id).map(\.id), [b.id, a.id])
        XCTAssertEqual(model.player.snapshot.queue, saved.queue)
        XCTAssertEqual(model.player.currentTrack?.id, a.id)
        XCTAssertEqual(model.player.position, 12)
        model.setTrackLyricOffset(0.1)
        XCTAssertNil(try model.database.lyrics(trackID: a.id))
        model.player.preferences.lyricOffset = -0.2
        try model.applyLyrics(LyricDocument(lines: [LyricLine(start: 1, text: "Line")]))
        model.setTrackLyricOffset(0.3)
        XCTAssertEqual(try model.database.lyrics(trackID: a.id)?.offset, 0.3)
        XCTAssertEqual(model.player.lyrics.index(at: 0.95 + model.player.preferences.lyricOffset), 0)
        model.setTrackLyricOffset(0)
        XCTAssertEqual(model.player.preferences.lyricOffset, -0.2)
        XCTAssertNil(model.player.lyrics.index(at: 0.95 + model.player.preferences.lyricOffset))
    }

    func testFilteredQueuePreservesDuplicateIdentityAndOriginalIndices() {
        let song = Track(bvid: "BV123", title: "夜曲", artist: "Jay")
        var live = song
        live.title += " Live"
        let tracks = [song, Track(bvid: "BV456", title: "Other"), live]
        let full = QueueRow.rows(tracks, matching: "  ")
        XCTAssertEqual(full.count, 3)
        let filtered = QueueRow.rows(tracks, matching: " jay  夜曲 live ")
        XCTAssertEqual(filtered.map(\.index), [2])
        XCTAssertEqual(filtered.first?.id, full[2].id)
        XCTAssertNotEqual(full[0].id, full[2].id)
        XCTAssertEqual(QueueRow.rows(tracks, matching: "bv123").map(\.index), [0, 2])
        XCTAssertTrue(QueueRow.rows(tracks, matching: "missing").isEmpty)
    }

    func testPaginationRequiresAVisibleTailRow() {
        let rows = (0..<100).map { Track(bvid: "row-\($0)", title: "Title") }
        var frames = [rows[0].id: CGRect(x: 0, y: 0, width: 400, height: 50),
                      rows[99].id: CGRect(x: 0, y: 4950, width: 400, height: 50)]
        XCTAssertFalse(VisibleSongFrames.nearEnd(of: rows, frames: frames, height: 300))
        frames[rows[95].id] = CGRect(x: 0, y: 299, width: 400, height: 50)
        XCTAssertTrue(VisibleSongFrames.nearEnd(of: rows, frames: frames, height: 300))
        XCTAssertFalse(VisibleSongFrames.nearEnd(of: rows, frames: frames, height: 0))
    }

    @MainActor func testBackFromPartsRestoresFavoriteAndSearch() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SearchFixture.self]
        let client = BilibiliClient(session: URLSession(configuration: config))
        let sortSuite = "back-sort." + UUID().uuidString
        let sortDefaults = try XCTUnwrap(UserDefaults(suiteName: sortSuite))
        defer { sortDefaults.removePersistentDomain(forName: sortSuite) }
        let model = try AppModel(dataRoot: root, bilibiliClient: client, playlistSortDefaults: sortDefaults)
        defer { model.shutdown() }
        model.profile = try await client.profile()
        model.navigate(.favorites)
        await settle(model)
        let folder = try XCTUnwrap(model.playlists.first)
        model.open(folder)
        await settle(model)
        let original = model.tracks
        let song = try XCTUnwrap(original.last)
        model.expandPages(song)
        await settle(model)
        XCTAssertEqual(model.backTitle, folder.title)
        XCTAssertEqual(model.tracks.count, 2)
        try render(model, name: "parts-back", size: CGSize(width: 900, height: 600))
        model.loadSection()
        await settle(model)
        XCTAssertEqual(model.tracks.count, 2)
        model.showPlayer = true
        model.goBack()
        XCTAssertFalse(model.showPlayer)
        XCTAssertEqual(model.section, .multipart)
        let suite = "back-navigation." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: RootView(model: model).defaultAppStorage(defaults))
        window.contentView = host
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        let point = host.convert(CGPoint(x: 305, y: host.isFlipped ? 80 : host.bounds.height - 80), to: nil)
        for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.openedPlaylist?.id, folder.id)
        XCTAssertEqual(model.returnAnchor, song.id)
        XCTAssertEqual(model.tracks, original)
        XCTAssertFalse(model.busy)
        model.goBack()
        XCTAssertEqual(model.playlists, [folder])
        XCTAssertNil(model.openedPlaylist)
        model.query = "test"
        model.submitSearch()
        await settle(model)
        model.expandPages(try XCTUnwrap(model.tracks.first))
        await settle(model)
        model.goBack()
        XCTAssertEqual(model.section, .search)
        XCTAssertEqual(model.submittedSearch, "test")
        XCTAssertEqual(model.tracks.count, 1)
        model.expandPages(song)
        model.goBack()
        await settle(model)
        XCTAssertEqual(model.section, .favorites)
        XCTAssertNil(model.expandedVideo)

        let playlist = Playlist(title: "Local")
        try model.database.savePlaylist(playlist, tracks: original)
        model.openLocalPlaylist(playlist)
        await settle(model)
        model.playlistQuery = "现场"
        model.setPlaylistSort(.titleAscending)
        await settle(model)
        model.expandPages(song)
        await settle(model)
        model.goBack()
        XCTAssertEqual(model.playlistQuery, "现场")
        XCTAssertEqual(model.playlistSort, .titleAscending)
        XCTAssertEqual(model.tracks.map(\.id), [song.id])
    }

    @MainActor func testDownloadProgressInNarrowRow() throws {
        _ = NSApplication.shared
        var job = DownloadJob(track: Track(bvid: "active", title: "Long download"))
        job.status = .downloading
        job.received = 42_000_000
        job.total = 100_000_000
        let details = DownloadProgressDetails(job: job, speed: 2_300_000)
        let host = NSHostingView(rootView: details)
        XCTAssertLessThanOrEqual(host.fittingSize.width, 220)
        try renderView(details.padding(10), name: "download-rate", size: CGSize(width: 240, height: 80))
    }

    @MainActor func testDownloadedPlaylistIsLiveAndSeparateFromUserPlaylists() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("downloads")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let cover = root.appendingPathComponent("wide.png")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 90,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let bytes = try XCTUnwrap(bitmap.bitmapData)
        for offset in stride(from: 0, to: bitmap.bytesPerRow * 90, by: 4) {
            bytes[offset] = 26; bytes[offset+1] = 125; bytes[offset+2] = 168; bytes[offset+3] = 255
        }
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: cover)
        let song = Track(bvid: "saved", title: "海上来信 · A Song Across the Ocean", coverURL: cover)
        var done = DownloadJob(track: song)
        done.received = 16; done.total = 16
        try Data(repeating: 0, count: 16).write(to: folder.appendingPathComponent(WBI.md5(Data(song.id.utf8)) + ".m4a"))
        var failed = DownloadJob(track: Track(bvid: "missing", title: "尚未下载", coverURL: cover))
        failed.status = .failed
        try db.saveState([done, failed], key: "downloads")
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        model.navigate(.downloads)
        await settle(model)
        let host = NSHostingView(rootView: RootView(model: model))
        host.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        host.appearance = NSAppearance(named: .aqua)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let capture = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        let scale = Int(window.backingScaleFactor)
        let context = try XCTUnwrap(CGContext(data: nil, width: capture.pixelsWide, height: capture.pixelsHigh,
            bitsPerComponent: 8, bytesPerRow: capture.pixelsWide * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let pixels = try XCTUnwrap(context.data?.assumingMemoryBound(to: UInt8.self))
        var blueColumns = Set<Int>()
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(50))
            host.layoutSubtreeIfNeeded()
            host.cacheDisplay(in: host.bounds, to: capture)
            context.draw(try XCTUnwrap(capture.cgImage), in: CGRect(x: 0, y: 0, width: capture.pixelsWide, height: capture.pixelsHigh))
            for y in stride(from: 0, to: capture.pixelsHigh, by: 10 * scale) {
                for x in stride(from: 0, to: capture.pixelsWide, by: scale) {
                    let offset = y * context.bytesPerRow + 4 * x
                    if pixels[offset] < 60 && pixels[offset + 1] > 90 && pixels[offset + 2] > 140 {
                        blueColumns.insert(x)
                    }
                }
            }
            if !blueColumns.isEmpty { break }
        }
        XCTAssertTrue((52...56).contains(blueColumns.count), "Expected 56-point artwork, got \(blueColumns.count)")
        if let output = ProcessInfo.processInfo.environment["BBPLAYER_QA_SHOTS"] {
            let directory = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(capture.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("wide-download.png"))
        }
        let playlist = try XCTUnwrap(model.libraryPlaylists.first)
        XCTAssertEqual(playlist.title, "已下载")
        XCTAssertEqual(playlist.count, 1)
        XCTAssertTrue(model.localPlaylists.isEmpty)
        model.openLocalPlaylist(playlist)
        XCTAssertEqual(try model.collectionTracks(), [song])
        model.playlistQuery = "missing"
        XCTAssertTrue(model.displayedTracks.isEmpty)
        model.playlistQuery = ""
        model.downloads.remove(song.id)
        XCTAssertTrue(try model.collectionTracks().isEmpty)
        XCTAssertEqual(model.displayedPlaylist?.count, 0)
        XCTAssertTrue(model.libraryPlaylists.isEmpty)
    }

    @MainActor func testArtworkHueAndNeutralFallback() async throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        for neutral in [false, true] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: url) }
            let bytes = try XCTUnwrap(bitmap.bitmapData)
            for offset in stride(from: 0, to: bitmap.bytesPerRow * 4, by: 4) {
                bytes[offset] = neutral ? 255 : 0
                bytes[offset + 1] = neutral ? 255 : 0
                bytes[offset + 2] = 255
                bytes[offset + 3] = 255
            }
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
            let hue = try await ArtworkLoader.shared.hue(for: url)
            if neutral { XCTAssertNil(hue) }
            else { XCTAssertEqual(try XCTUnwrap(hue), 2.0 / 3, accuracy: 0.04) }
        }
    }

    @MainActor func testPlaylistSortAppliesToAllPagesAndPlaybackWithoutChangingStoredOrder() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "playlist-sort-tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let model = try AppModel(dataRoot: root, playlistSortDefaults: defaults)
        defer { model.shutdown() }
        let playlist = Playlist(title: "Episodes")
        let other = Playlist(title: "Other")
        let stored = (1...130).reversed().map { Track(bvid: "episode\($0)", title: "Episode \($0)", duration: Double($0)) }
        try model.database.savePlaylist(playlist, tracks: stored)
        try model.database.savePlaylist(other, tracks: [stored[0]])
        model.open(playlist)
        await settle(model)
        XCTAssertEqual(model.tracks.count, 100)

        model.setPlaylistSort(.titleAscending)
        await settle(model)
        let expected = Array(stored.reversed()).map(\.id)
        XCTAssertEqual(model.tracks.map(\.id), expected)
        XCTAssertEqual(try model.collectionTracks().map(\.id), expected)
        XCTAssertFalse(model.hasMore)

        model.playlistQuery = "Episode 12"
        model.loadSection()
        await settle(model)
        XCTAssertEqual(model.tracks.map(\.title), ["Episode 12", "Episode 120", "Episode 121", "Episode 122", "Episode 123", "Episode 124", "Episode 125", "Episode 126", "Episode 127", "Episode 128", "Episode 129"])
        XCTAssertEqual(try model.collectionTracks().map(\.id), model.tracks.map(\.id))
        XCTAssertEqual(try model.database.playlistTracks(playlistID: playlist.id).map(\.id), stored.map(\.id))

        model.open(other)
        await settle(model)
        XCTAssertEqual(model.playlistSort, .manual)
        model.open(playlist)
        await settle(model)
        XCTAssertEqual(model.playlistSort, .titleAscending)
        model.setPlaylistSort(.manual)
        await settle(model)
        XCTAssertEqual(model.tracks.map(\.id), Array(stored.prefix(100)).map(\.id))
    }

    @MainActor func testIsolatedLibraryHistoryAndUndoLayouts() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        let playlist = Playlist(title: "测试歌单 · Library", summary: "收藏的音乐与现场录音")
        let tracks = (0..<205).map { Track(bvid: "fixture\($0)", title: "测试歌曲 \($0)", artist: "Test artist", duration: 180) }
        try model.database.savePlaylist(playlist, tracks: tracks)
        try model.database.checkpointHistory(id: "today", track: tracks[0], started: Date(), listened: 95, completed: false)
        model.section = .playlists
        model.open(playlist)
        await settle(model)
        XCTAssertEqual(model.tracks.count, 100)
        XCTAssertEqual(try model.collectionTracks().count, 205)
        XCTAssertEqual(model.openedPlaylist?.count, 205)
        model.playbackHue = 0.55
        try render(model, name: "playlist")
        model.playlistQuery = "测试歌曲 204"
        model.loadSection()
        await settle(model)
        XCTAssertEqual(model.tracks.map(\.id), [tracks[204].id])
        XCTAssertEqual(try model.collectionTracks().map(\.id), [tracks[204].id])
        try render(model, name: "filtered")
        model.navigate(.history)
        model.selectHistoryDate(Date())
        await settle(model)
        XCTAssertEqual(model.historyEvents.map(\.id), ["today"])
        try render(model, name: "history")
        model.navigate(.playlists)
        model.deletePlaylist(playlist)
        await settle(model)
        XCTAssertEqual(model.deletedPlaylist?.id, playlist.id)
        try render(model, name: "undo")
        model.undoPlaylistDeletion()
        await settle(model)
        XCTAssertNil(model.deletedPlaylist)
        XCTAssertEqual(try model.database.playlistTracks(playlistID: playlist.id).count, 205)
        XCTAssertNil(model.message)
    }

    @MainActor func testSearchSubmitsOnSourceChangeButNotWhileTyping() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SearchFixture.self]
        SearchFixture.reset()
        let model = try AppModel(dataRoot: root, bilibiliClient: BilibiliClient(session: URLSession(configuration: config)))
        defer { model.shutdown() }
        let track = Track(bvid: "local", title: "雨夜 Rainfall", artist: "Local artist")
        try model.database.savePlaylist(Playlist(title: "Sample"), tracks: [track])
        XCTAssertEqual(model.section, .home)
        model.query = "雨夜"
        await settle(model)
        XCTAssertTrue(SearchFixture.requests.isEmpty)

        model.submitSearch()
        await settle(model)
        XCTAssertEqual(SearchFixture.requests, ["雨夜"])
        model.selectSearchSource(local: true)
        await settle(model)
        XCTAssertEqual(model.tracks.map(\.id), [track.id])
        model.query = " 雨夜 "
        model.selectSearchSource(local: false)
        model.selectSearchSource(local: false)
        await settle(model)
        XCTAssertEqual(model.query, " 雨夜 ")
        XCTAssertEqual(model.submittedSearch, "雨夜")
        XCTAssertEqual(model.tracks.map(\.title), ["Remote fixture"])
        XCTAssertEqual(SearchFixture.requests, ["雨夜", "雨夜"])

        model.query = "bad response"
        model.submitSearch()
        await settle(model)
        XCTAssertNotNil(model.searchError)
        XCTAssertNil(model.message)
        XCTAssertTrue(model.tracks.isEmpty)

        model.query = "stale"
        model.submitSearch()
        for _ in 0..<100 {
            if SearchFixture.requests.last == "stale" { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(SearchFixture.requests.last, "stale")
        model.query = "雨夜"
        model.selectSearchSource(local: true)
        await settle(model)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.tracks.map(\.title), [track.title])
        XCTAssertNil(model.searchError)
        let requests = SearchFixture.requests
        model.query = "  "
        model.selectSearchSource(local: false)
        await settle(model)
        XCTAssertEqual(SearchFixture.requests, requests)
        XCTAssertTrue(model.tracks.isEmpty)
        model.clearSearch()
        await settle(model)
        XCTAssertEqual(model.submittedSearch, "")
        XCTAssertTrue(model.tracks.isEmpty)
    }

    @MainActor func testHomeShelvesScrollWithoutHorizontalIndicators() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        let tracks = (1...8).map {
            Track(bvid: "shelf\($0)", title: "Track \($0)", artist: "Fixture", duration: 1_200)
        }
        for track in tracks {
            try model.database.checkpointHistory(id: track.id, track: track, started: Date(), listened: 90, completed: false)
            try model.database.saveResume(trackID: track.id, position: 90, rate: 1)
        }
        model.loadSection()
        await settle(model)
        let suite = "home-shelves-tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var layout = HomeLayout()
        layout.hidden = Set(HomeSection.allCases).subtracting([.recent, .resume])
        defaults.set(layout.data, forKey: HomeLayout.key)
        let host = NSHostingView(rootView: RootView(model: model).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 820, height: 780),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        func horizontalScrollViews(_ view: NSView) -> [NSScrollView] {
            var matches = view.subviews.flatMap { horizontalScrollViews($0) }
            if let scroll = view as? NSScrollView, let document = scroll.documentView,
               (60...260).contains(scroll.contentSize.height),
               document.frame.width > scroll.contentSize.width + 120 {
                matches.append(scroll)
            }
            return matches
        }
        var shelves: [NSScrollView] = []
        for _ in 0..<50 {
            host.layoutSubtreeIfNeeded()
            shelves = horizontalScrollViews(host)
            if shelves.count == 2 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(shelves.count, 2)
        for shelf in shelves {
            XCTAssertFalse(shelf.hasHorizontalScroller)
            let clip = shelf.contentView
            var target = clip.bounds
            target.origin.x += 120
            clip.scroll(to: clip.constrainBoundsRect(target).origin)
            shelf.reflectScrolledClipView(clip)
            XCTAssertGreaterThan(clip.bounds.minX, 0)
        }
    }

    @MainActor func testCandidateListRespectsSystemScrollerStyle() throws {
        _ = NSApplication.shared
        let tracks = (1...24).map {
            Track(bvid: "fixture\($0)", title: "午夜电台的雨声 · Chapter \($0)", artist: "远山", duration: 236)
        }
        let list = SourceCandidateList(candidates: tracks, select: { _ in }, preview: { _ in })
        try renderView(list.background(PlaybackColors().backdrop), name: "candidate-list", size: CGSize(width: 646, height: 330)) { host in
            @MainActor func findScrollView(_ view: NSView) -> NSScrollView? {
                if let scroll = view as? NSScrollView { return scroll }
                for child in view.subviews {
                    if let scroll = findScrollView(child) { return scroll }
                }
                return nil
            }
            let scroll = try XCTUnwrap(findScrollView(host))
            XCTAssertEqual(scroll.scrollerStyle, NSScroller.preferredScrollerStyle)
            XCTAssertEqual(scroll.autohidesScrollers, NSScroller.preferredScrollerStyle == .overlay)
            XCTAssertEqual(scroll.verticalScroller?.controlSize, .small)
            XCTAssertGreaterThan(scroll.documentView?.bounds.height ?? 0, scroll.bounds.height)
        }
    }

    @MainActor func testRefreshRendersHomeQueueLyricsAndSettingsForExistingLibrary() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacyTheme = root.appendingPathComponent("themes/old-decor/theme.json")
        try FileManager.default.createDirectory(at: legacyTheme.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacyContent = Data("old theme state".utf8)
        try legacyContent.write(to: legacyTheme)
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let longTitle = "午夜电台的雨声 Chapter Twelve – An exceptionally long track title for the narrow layout"
        let tracks = [Track(bvid: "fixture0", title: longTitle, artist: "远山 • Sample artist", duration: 260),
                      Track(bvid: "fixture1", title: "窗边的风 Evening breeze", artist: "Sample artist", duration: 225)]
        var snapshot = PlaybackSnapshot()
        snapshot.queue = tracks
        snapshot.position = 51
        try db.saveState(snapshot, key: "playback")
        try db.savePlaylist(Playlist(title: "夜间歌单 · After Hours"), tracks: tracks)
        try db.checkpointHistory(id: "recent", track: tracks[0], started: Date(), listened: 51, completed: false)
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        model.player.setLyrics(LyricsParser.parse("""
        [00:15.00]街角的灯还没有熄灭
        [00:47.00]窗外落下第一滴雨 A long line of lyrics wraps before the panel edge
        [01:08.00]城市静下来，风从巷尾吹过
        """))
        model.loadSection()
        await settle(model)
        XCTAssertEqual(model.tracks.map(\.title), [longTitle])
        model.player.preferences.appearance = "light"
        model.navigate(.localFiles)
        await settle(model)
        try render(model, name: "local-empty", size: CGSize(width: 900, height: 600))
        model.openLocalPlaylist(try XCTUnwrap(model.localPlaylists.first))
        await settle(model)
        try render(model, name: "playlist-narrow", size: CGSize(width: 900, height: 600))
        model.playbackPanel = .queue
        try render(model, name: "playlist-queue-900", size: CGSize(width: 900, height: 600))
        model.playbackPanel = nil
        let song = try XCTUnwrap(model.database.songIdentity(sourceID: tracks[0].id))
        let replacement = SourceReplacementView(model: model, songID: song.id, original: tracks[0])
        let size = NSHostingView(rootView: replacement).fittingSize
        XCTAssertLessThan(size.height, 500)
        try renderView(replacement, name: "source-replacement", size: size)
        model.query = "雨声"
        model.selectSearchSource(local: true)
        await settle(model)
        try render(model, name: "search-local", size: CGSize(width: 900, height: 600))
        model.clearSearch()
        model.selectSearchSource(local: false)
        model.navigate(.home)
        await settle(model)
        let shelves = try XCTUnwrap(model.homeShelves)
        XCTAssertEqual(shelves.frequent, model.localPlaylists.map(\.id))
        XCTAssertEqual(shelves.additions.map(\.id), tracks.reversed().map(\.id))
        try render(model, name: "home-shelves", size: CGSize(width: 1280, height: 1280))
        try render(model, name: "home-light-900", size: CGSize(width: 900, height: 600))
        model.playbackPanel = .queue
        try renderView(RootView(model: model, sidebarVisible: false), name: "queue-no-sidebar", size: CGSize(width: 900, height: 600))
        try render(model, name: "queue-light-900", size: CGSize(width: 900, height: 600))
        XCTAssertEqual(model.playbackPanel, .queue)
        try render(model, name: "queue-light-1120", size: CGSize(width: 1120, height: 740))
        XCTAssertEqual(model.playbackPanel, .queue)
        model.player.moveQueue(from: 1, to: 0)
        XCTAssertEqual(model.player.currentTrack?.title, longTitle)
        XCTAssertEqual(model.player.position, 51)
        model.playbackPanel = nil
        model.showPlayer = true
        model.player.preferences.appearance = "dark"
        model.playbackPanel = .queue
        try render(model, name: "playing-queue-900", size: CGSize(width: 900, height: 600))
        XCTAssertEqual(model.playbackPanel, .queue)
        try render(model, name: "compact-queue", size: CGSize(width: 1120, height: 740))
        try renderView(CompactPlayerView(model: model, pinned: true, setPinned: { _ in }, setExpanded: { _ in }),
                       name: "mini-player", size: CGSize(width: 360, height: 160))
        model.playbackPanel = nil
        try render(model, name: "playing-short", size: CGSize(width: 980, height: 600))
        try render(model, name: "playing-dark-1440", size: CGSize(width: 1440, height: 900))
        model.showPlayer = false
        XCTAssertEqual(model.section, .home)
        XCTAssertEqual(model.player.position, 51)
        try renderView(SettingsView(model: model), name: "settings", size: CGSize(width: 680, height: 530))
        try renderView(Form { BackupSettingsView(model: model) }.formStyle(.grouped),
                       name: "backup-actions", size: CGSize(width: 680, height: 400))
        XCTAssertEqual(try Data(contentsOf: legacyTheme), legacyContent)
    }

    @MainActor func testLoginRecoveryAcrossRestartsAndKeychainDenial() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "login-tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SearchFixture.self]
        var stored = "stale"
        var locked = false
        var writable = false
        let access = BilibiliCredentialAccess(read: {
            if locked { throw CocoaError(.fileReadNoPermission) }
            return stored
        }, save: { if writable { stored = $0 } }, remove: { stored = "" })
        func makeModel(_ name: String) throws -> AppModel {
            try AppModel(dataRoot: root.appendingPathComponent(name),
                         bilibiliClient: BilibiliClient(session: URLSession(configuration: config)),
                         accountDefaults: defaults, biliCredentials: access)
        }
        let first = try makeModel("first")
        defer { first.shutdown() }
        try await first.login(cookie: "fixture-session")
        XCTAssertTrue(first.loginForCurrentSessionOnly)
        writable = true
        first.retrySavingLogin(using: access)
        XCTAssertFalse(first.loginForCurrentSessionOnly)
        locked = true
        let next = try makeModel("replacement")
        defer { next.shutdown() }
        await next.restoreLogin()
        XCTAssertEqual(next.loginRecovery, .keychain)
        let authorized = BilibiliCredentialAccess(read: { stored }, save: access.save, remove: access.remove)
        await next.restoreLogin(authorizing: authorized)
        locked = false
        XCTAssertEqual(next.profile?.id, 42)
        XCTAssertNil(next.loginRecovery)
        let restarted = try makeModel("auto-update")
        defer { restarted.shutdown() }
        stored = "fixture-unavailable"
        await restarted.restoreLogin()
        XCTAssertEqual(restarted.loginRecovery, .connection)
        XCTAssertEqual(stored, "fixture-unavailable")
        stored = "fixture-session"
        for _ in 0..<60 where restarted.profile == nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(restarted.profile?.id, 42)
        let expired = try makeModel("expired")
        defer { expired.shutdown() }
        stored = "fixture-expired"
        await expired.restoreLogin()
        XCTAssertEqual(expired.loginRecovery, .expired)
        XCTAssertNil(expired.profile)
    }

    @MainActor func testLoginRemainsUsableWhenKeychainDeniesSavingAndOldAccountIsNotRestored() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "account-tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        var readCount = 0
        var allowsSaving = false
        var stored = "old-account"
        let access = BilibiliCredentialAccess(
            read: { readCount += 1; return stored },
            save: {
                guard allowsSaving else { throw CocoaError(.fileWriteNoPermission) }
                stored = $0
            },
            remove: { throw CocoaError(.fileWriteNoPermission) }
        )
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SearchFixture.self]
        let client = BilibiliClient(session: URLSession(configuration: config))
        let model = try AppModel(dataRoot: root, bilibiliClient: client, accountDefaults: defaults, biliCredentials: access)
        defer { model.shutdown() }
        try await model.login(cookie: "test-session")
        XCTAssertTrue(model.loginForCurrentSessionOnly)
        XCTAssertEqual(model.profile?.name, "Account fixture")
        XCTAssertEqual(readCount, 0)
        await model.logout()
        XCTAssertNil(model.profile)
        await model.restoreLogin()
        XCTAssertEqual(readCount, 0)
        XCTAssertEqual(stored, "old-account")

        allowsSaving = true
        try await model.login(cookie: "new-account")
        XCTAssertFalse(model.loginForCurrentSessionOnly)
        let second = try AppModel(dataRoot: root.appendingPathComponent("reopen"), bilibiliClient: client,
                                  accountDefaults: defaults, biliCredentials: access)
        defer { second.shutdown() }
        await second.restoreLogin()
        XCTAssertEqual(readCount, 2)
        XCTAssertEqual(stored, "new-account")
        XCTAssertEqual(second.profile?.name, "Account fixture")
    }

    @MainActor func testEmptyFilteredSearchAutomaticallyLoadsTheNextPage() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        let songs = (0..<101).map { Track(bvid: "result\($0)", title: String(format: "Song %03d", $0),
                                         duration: $0 == 100 ? 420 : 120) }
        try model.database.savePlaylist(Playlist(title: "Filtered"), tracks: songs)
        model.query = "Song"
        model.selectSearchSource(local: true)
        await settle(model)
        model.searchDuration = .long
        XCTAssertTrue(model.displayedTracks.isEmpty)
        XCTAssertTrue(model.hasMore)
        let host = NSHostingView(rootView: RootView(model: model))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.orderOut(nil); window.contentView = nil }
        window.orderFront(nil)
        for _ in 0..<100 where model.hasMore { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.page, 2)
        XCTAssertEqual(model.displayedTracks.map(\.id), [songs[100].id])
        XCTAssertFalse(model.hasMore)
    }

    @MainActor func testScrolledPlaylistRestoresVisibleRowAfterNavigation() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        let songs = (0..<80).map { Track(bvid: "row\($0)", title: "Song \($0)", duration: 180) }
        let list = Playlist(title: "Long playlist")
        try model.database.savePlaylist(list, tracks: songs)
        model.openLocalPlaylist(list)
        await settle(model)
        let host = NSHostingView(rootView: RootView(model: model))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.orderOut(nil); window.contentView = nil }
        window.orderFront(nil)
        @MainActor func songTable(_ view: NSView) -> NSTableView? {
            if let table = view as? NSTableView, table.numberOfRows >= songs.count { return table }
            for child in view.subviews {
                if let table = songTable(child) { return table }
            }
            return nil
        }
        host.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(songTable(host))
        table.scrollRowToVisible(42)
        try await Task.sleep(for: .milliseconds(300))
        let first = table.rows(in: table.visibleRect).location
        guard (30...42).contains(first) else { return XCTFail("Expected a scrolled song list, got row \(first)") }
        if let output = ProcessInfo.processInfo.environment["BBPLAYER_QA_SHOTS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let folder = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("collapsed.png"))
        }
        model.navigate(.home)
        await settle(model)
        host.layoutSubtreeIfNeeded()
        model.goBack()
        await settle(model)
        let anchor = try XCTUnwrap(model.returnAnchor)
        XCTAssertTrue(songs[(first - 1)...first].contains { $0.id == anchor })
        for _ in 0..<50 {
            if let restored = songTable(host), abs(restored.rows(in: restored.visibleRect).location - first) <= 1 { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Restored row \(String(describing: songTable(host).map { $0.rows(in: $0.visibleRect).location })) instead of \(first)")
    }

    @MainActor func testSidebarClickSelectsTheVisibleRow() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "sidebar-tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        let size = CGRect(x: 0, y: 0, width: 900, height: 600)
        let window = NSWindow(contentRect: size, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: RootView(model: model).defaultAppStorage(defaults))
        window.contentView = host
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        await settle(model)
        func click(x: CGFloat, offset: CGFloat) async throws {
            let pointY = host.isFlipped ? offset : host.bounds.height - offset
            let point = host.convert(CGPoint(x: x, y: pointY), to: nil)
            for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        try await click(x: 155, offset: 86)
        XCTAssertEqual(model.section, .playlists)
        try await click(x: 155, offset: 60)
        XCTAssertEqual(defaults.object(forKey: "sidebar-library-expanded") as? Bool, false)
        XCTAssertEqual(model.section, .playlists)
        try await click(x: 30, offset: 60)
        XCTAssertEqual(defaults.object(forKey: "sidebar-library-expanded") as? Bool, true)
        let rowTopOffsets: [(CGFloat, LibrarySection)] = [(86, .playlists), (118, .localFiles), (150, .downloads), (182, .history)]
        for width: CGFloat in [900, 1120] {
            model.playbackPanel = width >= 1100 ? .queue : nil
            window.setContentSize(CGSize(width: width, height: 600))
            host.layoutSubtreeIfNeeded()
            for (offset, section) in rowTopOffsets {
                try await click(x: section == .downloads ? 30 : 155, offset: offset)
                XCTAssertEqual(model.section, section, "Unexpected destination at sidebar offset \(offset) and width \(width)")
            }
        }
    }

    @MainActor private func settle(_ model: AppModel) async {
        for _ in 0..<100 { if !model.busy { return }; try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.busy)
    }

    @MainActor private func render(_ model: AppModel, name: String, size: CGSize = CGSize(width: 1120, height: 740)) throws {
        try renderView(RootView(model: model), name: name, size: size,
                       appearance: model.appearanceScheme == .dark ? .darkAqua : .aqua)
    }

    @MainActor private func renderView<V: View>(_ view: V, name: String, size: CGSize, appearance: NSAppearance.Name = .aqua, inspect: ((NSView) throws -> Void)? = nil) throws {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        host.appearance = NSAppearance(named: appearance)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try inspect?(host)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        XCTAssertEqual(bitmap.pixelsWide, Int(host.bounds.width * window.backingScaleFactor))
        if let output = ProcessInfo.processInfo.environment["BBPLAYER_QA_SHOTS"] {
            let directory = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
        }
        window.orderOut(nil)
        window.contentView = nil
    }
}

private final class SearchFixture: URLProtocol {
    private static let lock = NSLock()
    private static var keywords: [String] = []
    static var requests: [String] { lock.withLock { keywords } }
    static func reset() { lock.withLock { keywords = [] } }
    private var delivery: DispatchWorkItem?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let keyword = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "keyword" })?.value
        if let keyword { Self.lock.withLock { Self.keywords.append(keyword) } }
        let body: String
        switch keyword {
        case nil where url.path.hasSuffix("/created/list-all"):
            body = #"{"code":0,"data":{"list":[{"id":8,"title":"歌曲","media_count":2}]}}"#
        case nil where url.path.hasSuffix("/resource/list"):
            body = #"{"code":0,"data":{"medias":[{"bvid":"BV1111111111","title":"Track A"},{"bvid":"BV2222222222","title":"现场演出"}],"has_more":false}}"#
        case nil where url.path.hasSuffix("/pagelist"):
            body = #"{"code":0,"data":[{"cid":123,"part":"开场"},{"cid":124,"part":"第二首"}]}"#
        case nil where request.value(forHTTPHeaderField: "Cookie") == "fixture-unavailable":
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        case nil where request.value(forHTTPHeaderField: "Cookie") == "fixture-expired":
            body = #"{"code":0,"data":{"isLogin":false}}"#
        case nil:
            body = #"{"code":0,"data":{"isLogin":true,"mid":42,"uname":"Account fixture","wbi_img":{"img_url":"https://i.example/abcdefghijklmnopqrstuvwxyz012345.png","sub_url":"https://i.example/012345abcdefghijklmnopqrstuvwxyz.png"}}}"#
        case "bad response":
            body = #"{"code":0,"data":{}}"#
        default:
            body = #"{"code":0,"data":{"result":[{"type":"video","bvid":"BV1234567890","title":"Remote fixture"}]}}"#
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { return }
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data(body.utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
        delivery = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (keyword == "stale" ? 0.2 : 0), execute: work)
    }

    override func stopLoading() { delivery?.cancel() }
}
