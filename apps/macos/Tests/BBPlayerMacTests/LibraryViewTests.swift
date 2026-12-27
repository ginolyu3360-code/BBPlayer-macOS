import AppKit
import SwiftUI
import XCTest
import BBPlayerCore
@testable import BBPlayerMac

final class LibraryViewTests: XCTestCase {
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
        let playlist = Playlist(title: "测试歌单 · Library")
        let tracks = (0..<205).map { Track(bvid: "fixture\($0)", title: "测试歌曲 \($0)", artist: "Test artist", duration: 180) }
        try model.database.savePlaylist(playlist, tracks: tracks)
        try model.database.checkpointHistory(id: "today", track: tracks[0], started: Date(), listened: 95, completed: false)
        model.section = .playlists
        model.open(playlist)
        await settle(model)
        XCTAssertEqual(model.tracks.count, 100)
        XCTAssertEqual(try model.collectionTracks().count, 205)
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
        try render(model, name: "home-light-900", size: CGSize(width: 900, height: 600))
        model.playbackPanel = .queue
        try render(model, name: "queue-light-1120", size: CGSize(width: 1120, height: 740))
        model.player.moveQueue(from: 1, to: 0)
        XCTAssertEqual(model.player.currentTrack?.title, longTitle)
        XCTAssertEqual(model.player.position, 51)
        model.playbackPanel = nil
        model.showPlayer = true
        model.player.preferences.appearance = "dark"
        try render(model, name: "playing-dark-1440", size: CGSize(width: 1440, height: 900))
        model.showPlayer = false
        XCTAssertEqual(model.section, .home)
        XCTAssertEqual(model.player.position, 51)
        try renderView(SettingsView(model: model), name: "settings", size: CGSize(width: 680, height: 530))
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

    @MainActor func testSidebarClickSelectsTheVisibleRow() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        let size = CGRect(x: 0, y: 0, width: 900, height: 600)
        let window = NSWindow(contentRect: size, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: RootView(model: model))
        window.contentView = host
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        await settle(model)
        let rowTopOffsets: [(CGFloat, LibrarySection)] = [(86, .playlists), (118, .localFiles), (150, .downloads), (182, .history)]
        for width: CGFloat in [900, 1120] {
            model.playbackPanel = width >= 1100 ? .queue : nil
            window.setContentSize(CGSize(width: width, height: 600))
            host.layoutSubtreeIfNeeded()
            for (offset, section) in rowTopOffsets {
                let x: CGFloat = section == .downloads ? 30 : 155
                let pointY = host.isFlipped ? offset : host.bounds.height - offset
                let point = host.convert(CGPoint(x: x, y: pointY), to: nil)
                for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
                    let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                    window.sendEvent(event)
                }
                try await Task.sleep(for: .milliseconds(20))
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

    @MainActor private func renderView<V: View>(_ view: V, name: String, size: CGSize, appearance: NSAppearance.Name = .aqua) throws {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        host.appearance = NSAppearance(named: appearance)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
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
