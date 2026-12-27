import AppKit
import XCTest
import BBPlayerCore
@testable import BBPlayerMac

final class SearchNavigationTests: XCTestCase {
    @MainActor private func settle(_ model: AppModel) async throws {
        for _ in 0..<200 {
            if !model.busy { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Navigation did not settle")
    }

    @MainActor func testInterruptedAndFailedPageRequestsRetryTheSamePage() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CollectionPageFixture.self]
        CollectionPageFixture.reset()
        let client = BilibiliClient(session: URLSession(configuration: config))
        let model = try AppModel(dataRoot: root, bilibiliClient: client)
        defer { model.shutdown() }
        model.section = .collections
        model.open(Playlist(title: "Pages", kind: "collection", remoteID: "43"))
        try await settle(model)
        XCTAssertEqual(model.tracks.count, 30)
        XCTAssertTrue(model.hasMore)

        model.loadMore()
        for _ in 0..<200 where CollectionPageFixture.pages.count < 2 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(CollectionPageFixture.pages, [1, 2])
        XCTAssertTrue(model.busy)
        XCTAssertEqual(model.page, 1)
        model.navigate(.home)
        model.goBack()
        try await settle(model)
        XCTAssertEqual(model.page, 1)
        XCTAssertTrue(model.hasMore)
        model.loadMore()
        try await settle(model)
        XCTAssertNotNil(model.paginationError)
        XCTAssertEqual(model.page, 1)
        XCTAssertTrue(model.hasMore)
        XCTAssertEqual(model.tracks.count, 30)
        model.loadMore()
        try await settle(model)
        XCTAssertNil(model.paginationError)
        XCTAssertEqual(CollectionPageFixture.pages, [1, 2, 2, 2])
        XCTAssertEqual(model.page, 2)
        XCTAssertEqual(model.tracks.count, 31)
        XCTAssertFalse(model.hasMore)
    }

    @MainActor func testRemoteResultsKeepLoadedPagesUntilAccountChanges() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "search-navigation." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CollectionPageFixture.self]
        let client = BilibiliClient(session: URLSession(configuration: config))
        var cookie: String?
        let storage = BilibiliCredentialAccess(read: { cookie }, save: { cookie = $0 }, remove: { cookie = nil })
        let model = try AppModel(dataRoot: root, bilibiliClient: client, accountDefaults: defaults, biliCredentials: storage)
        defer { model.shutdown() }
        model.query = "Pages"
        model.submitSearch()
        try await settle(model)
        XCTAssertTrue(model.hasMore)
        model.loadMore()
        try await settle(model)
        XCTAssertEqual(model.tracks.count, 21)
        let anchor = try XCTUnwrap(model.tracks.last?.id)
        model.rememberSearchAnchor(anchor)
        model.selectSearchSource(local: true)
        try await settle(model)
        model.selectSearchSource(local: false)
        XCTAssertEqual(model.tracks.count, 21)
        try await settle(model)
        XCTAssertEqual(model.searchAnchor, anchor)
        XCTAssertEqual(model.page, 2)
        XCTAssertFalse(model.hasMore)
        model.navigate(.home)
        try await settle(model)
        model.navigate(.search)
        XCTAssertEqual(model.tracks.count, 21)
        XCTAssertEqual(model.searchAnchor, anchor)
        try await settle(model)
        XCTAssertEqual(model.page, 2)
        XCTAssertFalse(model.hasMore)
        model.selectSearchSource(local: true)
        try await settle(model)
        try await model.login(cookie: "fixture")
        try await settle(model)
        XCTAssertTrue(model.searchHistory.isEmpty)
        model.query = "Pages"
        model.selectSearchSource(local: false)
        XCTAssertTrue(model.tracks.isEmpty)
        XCTAssertNil(model.searchAnchor)
        try await settle(model)
        XCTAssertEqual(model.tracks.count, 20)
    }

    @MainActor func testListPaginationRetriesWithoutDuplicateRows() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CollectionPageFixture.self]
        let client = BilibiliClient(session: URLSession(configuration: config))
        let model = try AppModel(dataRoot: root, bilibiliClient: client)
        defer { model.shutdown() }
        model.profile = try await client.profile()
        for section in [LibrarySection.collections, .following] {
            CollectionPageFixture.reset()
            model.navigate(section)
            try await settle(model)
            let count = section == .collections ? 20 : 50
            XCTAssertEqual(model.playlists.count + model.following.count, count)
            XCTAssertTrue(model.hasMore)
            model.loadMore()
            try await settle(model)
            XCTAssertEqual(model.page, 1)
            XCTAssertNotNil(model.paginationError)
            model.loadMore()
            try await settle(model)
            XCTAssertEqual(CollectionPageFixture.pages, [1, 2, 2])
            XCTAssertEqual(model.page, 2)
            XCTAssertNil(model.paginationError)
            XCTAssertEqual(model.playlists.count + model.following.count, count + 1)
            XCTAssertFalse(model.hasMore)
        }
    }

    @MainActor func testSparseSearchKeepsPagingAndStopsAtRepeatedResultsUntilRetry() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CollectionPageFixture.self]
        CollectionPageFixture.reset()
        let client = BilibiliClient(session: URLSession(configuration: config))
        let model = try AppModel(dataRoot: root, bilibiliClient: client)
        defer { model.shutdown() }

        model.query = "Sparse"
        model.submitSearch()
        try await settle(model)
        model.searchDuration = .short
        XCTAssertTrue(model.displayedTracks.isEmpty)
        XCTAssertTrue(model.hasMore)
        model.loadMore()
        try await settle(model)
        XCTAssertEqual(model.page, 1)
        XCTAssertNotNil(model.paginationError)
        XCTAssertNil(model.searchError)

        model.loadMore()
        try await settle(model)
        XCTAssertEqual(model.page, 2)
        XCTAssertTrue(model.hasMore)
        XCTAssertNil(model.paginationError)
        XCTAssertEqual(model.displayedTracks.map(\.title), ["Sparse 2"])
        model.loadMore()
        try await settle(model)
        XCTAssertEqual(model.displayedTracks.map(\.title), ["Sparse 2", "Sparse 3"])
        XCTAssertEqual(CollectionPageFixture.pages, [1, 2, 2, 3])
        XCTAssertFalse(model.hasMore)
    }

    @MainActor func testEachSourceRestoresItsTermUnlessEditing() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CollectionPageFixture.self]
        let client = BilibiliClient(session: URLSession(configuration: config))
        let model = try AppModel(dataRoot: root, bilibiliClient: client)
        defer { model.shutdown() }
        model.query = "Pages"
        model.submitSearch()
        try await settle(model)
        model.query = "Rain"
        model.selectSearchSource(local: true)
        try await settle(model)
        model.selectSearchSource(local: false)
        XCTAssertEqual(model.query, "Pages")
        XCTAssertEqual(model.tracks.count, 20)
        try await settle(model)
        model.selectSearchSource(local: true)
        XCTAssertEqual(model.query, "Rain")
        try await settle(model)
        model.query = "Wind"
        model.selectSearchSource(local: false)
        XCTAssertEqual(model.submittedSearch, "Wind")
        try await settle(model)
    }

    @MainActor func testReturningToLocalPlaylistReloadsEarlierPagesAndEdits() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        let playlist = Playlist(title: "Original")
        let tracks = (1...205).map { Track(bvid: "item-\($0)", title: "Song \($0)") }
        try model.database.savePlaylist(playlist, tracks: tracks)
        model.openLocalPlaylist(playlist)
        try await settle(model)
        model.loadMore()
        try await settle(model)
        model.rememberListAnchor(tracks[145].id)
        model.navigate(.home)
        try await settle(model)
        try model.database.removeTrack(tracks[0].id, from: playlist.id)
        try model.database.renamePlaylist(playlist.id, title: "Edited")
        model.goBack()
        try await settle(model)
        XCTAssertEqual(model.openedPlaylist?.title, "Edited")
        XCTAssertEqual(model.returnAnchor, tracks[145].id)
        XCTAssertEqual(model.tracks.map(\.id), tracks[1...200].map(\.id))
        XCTAssertEqual(model.page, 2)
        model.loadMore()
        try await settle(model)
        XCTAssertEqual(model.tracks.map(\.id), tracks.dropFirst().map(\.id))
        XCTAssertFalse(model.hasMore)

        let second = Playlist(title: "Second")
        try model.database.savePlaylist(second, tracks: [])
        model.rememberListAnchor(tracks[150].id)
        model.openLocalPlaylist(second)
        try await settle(model)
        model.goBack()
        try await settle(model)
        XCTAssertEqual(model.returnAnchor, tracks[150].id)
        model.navigate(.home)
        try await settle(model)
        try model.database.removeTrack(tracks[150].id, from: playlist.id)
        model.goBack()
        try await settle(model)
        XCTAssertEqual(model.returnAnchor, tracks[151].id)
        model.navigate(.home)
        try await settle(model)
        try model.database.deletePlaylist(playlist.id)
        model.goBack()
        try await settle(model)
        XCTAssertNil(model.openedPlaylist)
        XCTAssertEqual(model.playlists.map(\.id), [second.id])
        XCTAssertTrue(model.tracks.isEmpty)
    }

    @MainActor func testSearchRestoresDurationOrderAndAnchorAndSavesOnlyTypedTerms() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CollectionPageFixture.self]
        let client = BilibiliClient(session: URLSession(configuration: config))
        let model = try AppModel(dataRoot: root, bilibiliClient: client)
        defer { model.shutdown() }
        let tracks = [Track(bvid: "a", title: "Rain A", duration: 240),
                      Track(bvid: "b", title: "Rain B", duration: 300),
                      Track(bvid: "c", title: "Rain C", duration: 360)]
        try model.database.savePlaylist(Playlist(title: "Rain"), tracks: tracks)
        model.query = "unused"
        model.query = "Rain"
        for _ in 0..<100 where model.searchSuggestions.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(model.searchSuggestions.map(\.title), tracks.map(\.title))
        XCTAssertTrue(model.searchHistory.isEmpty)
        model.selectSearchSource(local: true)
        try await settle(model)
        model.submitSearch()
        try await settle(model)
        model.searchDuration = .medium
        model.searchOrder = .durationDescending
        model.rememberSearchAnchor(tracks[1].id)
        model.selectSearchSource(local: false)
        try await settle(model)
        XCTAssertEqual(model.searchDuration, .any)
        model.selectSearchSource(local: true)
        XCTAssertEqual(model.searchAnchor, tracks[1].id)
        XCTAssertEqual(model.displayedTracks.map(\.title), ["Rain B", "Rain A"])
        try await settle(model)
        XCTAssertEqual(try model.collectionTracks().map(\.title), ["Rain B", "Rain A"])
        for term in ["Wind", " rain ", "https://b23.tv/demo?key=private"] {
            model.query = term
            model.submitSearch()
            try await settle(model)
        }
        XCTAssertEqual(model.searchHistory, ["rain", "Wind"])
        model.removeSearchHistory("Wind")
        let reopened = try AppModel(dataRoot: root)
        defer { reopened.shutdown() }
        XCTAssertEqual(reopened.searchHistory, ["rain"])
        reopened.clearSearchHistory()
        XCTAssertTrue(reopened.searchHistory.isEmpty)
        XCTAssertNil(try model.database.state([String].self, key: "search-history-v1.guest"))
    }
}

private final class CollectionPageFixture: URLProtocol {
    private static let lock = NSLock()
    private static var seen: [Int] = []
    static var pages: [Int] { lock.withLock { seen } }
    static func reset() { lock.withLock { seen.removeAll() } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        var data: [String: Any] = [:]
        if url.path.hasSuffix("/season/list") || url.path.hasSuffix("/collected/list") || url.path.hasSuffix("/followings") {
            let page = Int(query.first { $0.name == "pn" }?.value ?? "") ?? -1
            let attempt = Self.lock.withLock {
                Self.seen.append(page)
                return Self.seen.filter { $0 == page }.count
            }
            let holdFirst = query.contains { $0.name == "season_id" && $0.value == "43" }
            if page == 2, holdFirst, attempt == 1 { return }
            if page == 2, attempt == (holdFirst ? 2 : 1) {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            if url.path.hasSuffix("/season/list") {
                data["medias"] = (1...(page == 1 ? 30 : 1)).map { ["bvid": "P\(page)-\($0)", "title": "Item \($0)"] }
            } else {
                let count = url.path.hasSuffix("/followings") ? 50 : 20
                let range = page == 1 ? 1...count : count...(count + 1)
                data["list"] = range.map { id -> [String: Any] in
                    ["id": id, "mid": id, "uname": "Profile \(id)", "title": "Collection \(id)"]
                }
            }
        } else if url.path.hasSuffix("/nav") {
            data["isLogin"] = true
            data["mid"] = 42
            data["uname"] = "fixture"
            data["wbi_img"] = ["img_url": "https://i.example/abcdefghijklmnopqrstuvwxyz012345.png",
                               "sub_url": "https://i.example/012345abcdefghijklmnopqrstuvwxyz.png"]
        } else if query.contains(where: { $0.name == "keyword" && $0.value == "Sparse" }) {
            let page = Int(query.first { $0.name == "page" }?.value ?? "") ?? -1
            let attempt = Self.lock.withLock {
                Self.seen.append(page)
                return Self.seen.filter { $0 == page }.count
            }
            let item = page == 2 && attempt == 1 ? 1 : page
            data["numPages"] = 3
            data["result"] = [["bvid": "sparse-\(item)", "title": "Sparse \(item)",
                               "duration": item == 1 ? "05:00" : "01:20", "type": "video"]]
        } else if url.absoluteString.contains("keyword=Pages") {
            let second = url.absoluteString.contains("page=2")
            data["result"] = (second ? 21...21 : 1...20).map {
                ["bvid": "video-\($0)", "title": "Track \($0)", "type": "video"]
            }
        } else {
            data["result"] = [["bvid": "BV1111111111", "title": "Rain online", "type": "video"]]
        }
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil),
              let body = try? JSONSerialization.data(withJSONObject: ["code": 0, "data": data]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
