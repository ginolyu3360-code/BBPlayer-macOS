import AppKit
import BBPlayerCore
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Observation
import SwiftUI

struct BilibiliCredentialAccess {
    var read: () throws -> String?
    var save: (String) throws -> Void
    var remove: () throws -> Void

    static let interactive = Self(
        read: { try CredentialStore.read() },
        save: { try CredentialStore.write($0) },
        remove: { try CredentialStore.delete() }
    )

    static let silent = Self(
        read: { try CredentialStore.read(allowInteraction: false) },
        save: { try CredentialStore.write($0, allowInteraction: false) },
        remove: { try CredentialStore.delete(allowInteraction: false) }
    )
}

@MainActor @Observable final class AppModel {
    let database: LibraryDatabase
    let backups: LibraryBackup
    @ObservationIgnored var sync: SyncEngine?
    @ObservationIgnored lazy var compactPlayer = CompactPlayerController(model: self)
    @ObservationIgnored lazy var lan = LANSyncController(model: self)
    let api: BilibiliClient
    let cache: AudioCache
    var player: NativePlaybackEngine
    let downloads: DownloadManager
    let music = ExternalMusicService()
    var section: LibrarySection = .home
    var query = "" {
        didSet { if query != oldValue { scheduleSuggestions() } }
    }
    var searchOrder: PlaylistSortOrder = .manual
    var searchDuration: SearchDuration = .any
    private(set) var searchHistory: [String] = []
    private(set) var searchSuggestions: [Track] = []
    private(set) var paginationError: String?
    private(set) var searchAnchor: String?
    @ObservationIgnored private var listAnchor: String?
    @ObservationIgnored private var suggestionTask: Task<Void, Never>?
    @ObservationIgnored private var searchCache: [Bool: SearchResults] = [:]
    private struct SearchResults {
        let term: String
        let tracks: [Track]
        let page: Int
        let hasMore: Bool
        let anchor: String?
        let order: PlaylistSortOrder
        let duration: SearchDuration
    }
    private(set) var searchLocal = false
    private(set) var submittedSearch = ""
    private(set) var searchError: String?
    var searchFocusRequest = 0

    var appearanceScheme: ColorScheme? {
        switch player.preferences.appearance {
        case "dark": .dark
        case "light": .light
        default: nil
        }
    }
    var playlistQuery = ""
    private(set) var playlistArtist = ""
    private(set) var playlistDuration: PlaylistTrackFilter.Duration = .any
    private(set) var playlistAdded: PlaylistAddedFilter = .any
    private(set) var playlistOrganization = PlaylistOrganization()
    @ObservationIgnored private var playlistTrackDrag: PlaylistTrackDrag?
    @ObservationIgnored private var playlistReorderTask: Task<Void, Never>?
    @ObservationIgnored private let playlistCoverDirectory: URL
    @ObservationIgnored private let playlistCoverImages = NSCache<NSUUID, NSImage>()
    var playlistFilter: PlaylistTrackFilter {
        PlaylistTrackFilter(query: playlistQuery, artist: playlistArtist, duration: playlistDuration,
                            added: showingDownloads ? .any : playlistAdded.dateFilter)
    }
    var hasPlaylistFilters: Bool { !playlistFilter.isEmpty }
    var canReorderPlaylist: Bool {
        openedPlaylist?.kind == "local" && playlistSort == .manual && !hasPlaylistFilters && !isRestoringLibrary
    }
    private(set) var playlistSort: PlaylistSortOrder = .manual
    var historyDate: Date?
    var historyEvents: [ListeningEvent] = []
    var followedUploader: FollowingProfile?
    var tracks: [Track] = []
    var playlists: [Playlist] = []
    var localPlaylists: [Playlist] = []
    private(set) var homePlaylistSnapshot: [Playlist] = []
    private(set) var homeShelves: LibraryDatabase.HomeShelves?
    var following: [FollowingProfile] = []
    var profile: BilibiliProfile?
    private(set) var loginForCurrentSessionOnly = false
    @ObservationIgnored private var activeCookie = ""
    enum LoginRecovery: Equatable {
        case keychain, connection, expired
    }
    private(set) var loginRecovery: LoginRecovery?
    private(set) var accountOperationInProgress = false
    @ObservationIgnored private var loginRetry: Task<Void, Never>?
    var accountTitle: String {
        if let profile { return profile.name }
        if accountOperationInProgress { return "正在恢复账号…" }
        switch loginRecovery {
        case .keychain: return "解锁 B 站账号"
        case .connection: return "重试连接 B 站"
        case .expired: return "B 站登录已过期"
        case nil: return "Bilibili 账号"
        }
    }
    var accountActionTitle: String {
        if profile != nil { return "管理 Bilibili 账号" }
        return loginRecovery == nil ? "登录 Bilibili" : accountTitle
    }
    private let accountDefaults: UserDefaults
    private let biliCredentials: BilibiliCredentialAccess
    private static let suppressAccountRestore = "suppress-bilibili-account-restore"
    var openedPlaylist: Playlist?
    var showingDownloads: Bool { openedPlaylist?.kind == "downloads" }
    var downloadedPlaylist: Playlist {
        let offline = downloads.completedTracks
        return Playlist(id: "system:downloads", title: "已下载", count: offline.count,
                        coverURL: offline.first?.coverURL, kind: "downloads")
    }
    var libraryPlaylists: [Playlist] {
        downloads.completedTracks.isEmpty ? localPlaylists : [downloadedPlaylist] + localPlaylists
    }
    var displayedPlaylist: Playlist? { showingDownloads ? downloadedPlaylist : openedPlaylist }
    var displayedTracks: [Track] {
        if section == .search {
            let filtered = searchDuration == .any ? tracks : tracks.filter { searchDuration.includes($0.duration) }
            return searchOrder.ordered(filtered)
        }
        guard showingDownloads else { return tracks }
        let filter = playlistFilter
        let offline = downloads.completedTracks
        return playlistSort.ordered(filter.isEmpty ? offline : offline.filter {
            (filter.query.isEmpty || ($0.title + " " + $0.artist).localizedCaseInsensitiveContains(filter.query))
                && (filter.artist.isEmpty || $0.artist.localizedCaseInsensitiveContains(filter.artist))
                && filter.duration.includes($0.duration)
        })
    }
    var deletedPlaylist: Playlist?
    var page = 1
    var hasMore = false
    var busy = false
    var isRestoringLibrary = false
    var localFilesRevision = 0
    var stageQuery: String?
    var playbackHue = PlaybackColors().hue
    var notice: String?
    var message: String?
    var lyricMessage: String?
    var playbackBindings: PlaybackBindings {
        didSet { accountDefaults.set(playbackBindings.keys, forKey: PlaybackBindings.key) }
    }
    var settingsQuery = ""
    var showPlayer = false
    var playbackPanel: PlaybackPanel?
    var showLogin = false
    var showImport = false
    var showNewPlaylist = false
    var summary: HistorySummary?
    var importJob: ImportJob?
    var importRunning = false
    var lyricCandidates: [LyricCandidate] = []
    var lyricSource = "netease"
    var currentTrackIsLiked = false
    @ObservationIgnored private var volumeBeforeMute = PlayerPreferences().volume

    func adjustVolume(by delta: Double) {
        let next = player.preferences.volume + delta
        player.preferences.volume = min(1, max(0, (next * 100).rounded() / 100))
        notice = "音量 \(Int((player.preferences.volume * 100).rounded()))%"
    }

    func toggleMute() {
        if player.preferences.volume > 0 {
            volumeBeforeMute = player.preferences.volume
            player.preferences.volume = 0
            notice = "已静音"
        } else {
            player.preferences.volume = volumeBeforeMute
            notice = "已恢复音量"
        }
    }

    func togglePlaybackShuffle() {
        player.toggleShuffle()
        notice = player.snapshot.shuffled ? "随机播放已开启" : "随机播放已关闭"
    }

    var repeatLabel: String {
        switch player.snapshot.repeatMode {
        case .off: "循环关闭"
        case .queue: "列表循环"
        case .track: "单曲循环"
        }
    }

    func cyclePlaybackRepeat() {
        switch player.snapshot.repeatMode {
        case .off: player.setRepeat(.queue)
        case .queue: player.setRepeat(.track)
        case .track: player.setRepeat(.off)
        }
        notice = repeatLabel
    }
    var mainWindowVisible = true
    var floatingController: FloatingLyricsController?
    var reopenWindow: (() -> Void)?
    @ObservationIgnored private var routeTask: Task<Void, Never>?
    @ObservationIgnored private var lyricTask: Task<Void, Never>?
    @ObservationIgnored private var importTask: Task<Void, Never>?
    @ObservationIgnored private var importFetchTask: Task<Void, Never>?
    @ObservationIgnored private var lyricChoiceTask: Task<Void, Never>?
    @ObservationIgnored private var libraryEpoch = UUID()
    @ObservationIgnored private var routeID = UUID()
    @ObservationIgnored private let playlistSortDefaults: UserDefaults

    init(dataRoot: URL? = nil, bilibiliClient: BilibiliClient? = nil, playlistSortDefaults: UserDefaults = .standard, accountDefaults: UserDefaults = .standard,
         biliCredentials: BilibiliCredentialAccess = .silent) throws {
        self.biliCredentials = biliCredentials
        self.accountDefaults = accountDefaults
        playbackBindings = PlaybackBindings(accountDefaults.dictionary(forKey: PlaybackBindings.key) as? [String: String] ?? [:])
        self.playlistSortDefaults = playlistSortDefaults
        let root = try dataRoot ?? QAOptions.dataRoot ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("com.bbplayer.macos", isDirectory: true)
        playlistCoverDirectory = root.appendingPathComponent("playlist-covers", isDirectory: true)
        database = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        backups = LibraryBackup(library: database)
        sync = try SyncEngine.activate(library: database)
        api = bilibiliClient ?? BilibiliClient()
        cache = try AudioCache(root: root.appendingPathComponent("stream-cache"))
        player = NativePlaybackEngine(provider: api, database: database, cache: cache)
        downloads = try DownloadManager(root: root.appendingPathComponent("downloads"), provider: api, database: database)
        localPlaylists = try database.playlists()
        deletedPlaylist = try database.deletedPlaylist()
        playlistOrganization = (try? database.state(PlaylistOrganization.self, key: "playlist-organization")) ?? .init()
        playlistCoverImages.countLimit = 32
        importJob = try database.state(ImportJob.self, key: "import-job")
        connectPlayerCallbacks()
        floatingController = FloatingLyricsController(model: self)
        readSearchHistory()
    }
    func start() async {
        guard !QAOptions.enabled else { updateVisibility(); return }
        do { let backups = backups; _ = try await Task.detached { try backups.automaticIfNeeded() }.value }
        catch { message = "自动备份未完成：" + error.localizedDescription }
        lan.resumeCloud()
        if !lan.cloudConfigured, UserDefaults.standard.bool(forKey: "lan-sync-enabled") { lan.enable(allowInteraction: false) }
        await restoreLogin()
        updateVisibility()
    }
    func restoreLogin(authorizing access: BilibiliCredentialAccess? = nil, attempt: Int = 0) async {
        guard !accountOperationInProgress, profile == nil,
              !accountDefaults.bool(forKey: Self.suppressAccountRestore) else { return }
        accountOperationInProgress = true
        defer { accountOperationInProgress = false }
        cancelLoginRetry()
        let cookie: String
        do {
            guard let saved = try (access ?? biliCredentials).read(), !saved.isEmpty else {
                loginRecovery = nil
                return
            }
            cookie = saved
        } catch {
            loginRecovery = .keychain
            if access == nil { scheduleLoginRetry(attempt) }
            return
        }
        await api.setCookie(cookie)
        do {
            profile = try await api.profile()
            activeCookie = cookie
            loginRecovery = nil
            searchCache.removeAll()
            readSearchHistory()
            showLogin = false
            if [.favorites, .collections, .following].contains(section) { loadSection() }
        } catch APIError.loginRequired {
            await api.setCookie("")
            loginRecovery = .expired
        } catch {
            await api.setCookie("")
            loginRecovery = .connection
            if !Task.isCancelled { scheduleLoginRetry(attempt) }
        }
    }

    private func scheduleLoginRetry(_ attempt: Int) {
        let delays = [2, 8, 30]
        guard delays.indices.contains(attempt) else { return }
        loginRetry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delays[attempt])) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.loginRetry = nil
            await self.restoreLogin(attempt: attempt + 1)
        }
    }

    private func persistLogin(_ cookie: String, using access: BilibiliCredentialAccess) {
        // Never restore a previous account if this write fails or cannot be verified.
        accountDefaults.set(true, forKey: Self.suppressAccountRestore)
        loginForCurrentSessionOnly = true
        do {
            try access.save(cookie)
            guard try access.read() == cookie else { return }
            accountDefaults.removeObject(forKey: Self.suppressAccountRestore)
            loginForCurrentSessionOnly = false
        } catch { return }
    }

    func retrySavingLogin(using access: BilibiliCredentialAccess = .interactive) {
        guard !accountOperationInProgress, profile != nil, !activeCookie.isEmpty, loginForCurrentSessionOnly else { return }
        persistLogin(activeCookie, using: access)
    }

    /// The restore sheet prevents new UI edits while these existing writers drain.
    func restoreLibrary(_ prepared: PreparedLibraryRestore, merge: Bool = false, preferImportedMetadata: Bool = false) async throws {
        guard !isRestoringLibrary else { throw APIError.unavailable("资料恢复正在进行，请稍候。") }
        lan.stopCloud()
        lan.stop()
        isRestoringLibrary = true
        defer { isRestoringLibrary = false }
        libraryEpoch = UUID()
        playlistTrackDrag = nil
        suggestionTask?.cancel(); searchSuggestions = []
        homePlaylistSnapshot = []
        homeShelves = nil
        let pendingRoute = routeTask, pendingLyrics = lyricTask, pendingImport = importTask
        let pendingFetch = importFetchTask, pendingChoice = lyricChoiceTask
        pendingRoute?.cancel(); pendingLyrics?.cancel(); pendingImport?.cancel()
        pendingFetch?.cancel(); pendingChoice?.cancel()
        routeID = UUID()
        downloads.pauseAll()
        player.endPreview(); player.shutdown()
        // Media commands now address an empty engine while the library is replaced.
        player = NativePlaybackEngine(provider: api, database: database, cache: cache, restore: false, writesSuspended: true)
        await pendingRoute?.value; await pendingLyrics?.value; await pendingImport?.value
        await pendingFetch?.value; await pendingChoice?.value
        await playlistReorderTask?.value
        busy = false
        do {
            let backups = backups
            try await Task.detached {
                if merge { try backups.merge(prepared, preferImportedMetadata: preferImportedMetadata) }
                else { try backups.restore(prepared) }
            }.value
        } catch {
            player.shutdown()
            player = NativePlaybackEngine(provider: api, database: database, cache: cache, allowAutoplay: false)
            connectPlayerCallbacks()
            throw error
        }
        sync = nil
        player.completeLibraryRestore(preferences: (try? database.state(PlayerPreferences.self, key: "preferences")) ?? PlayerPreferences())
        connectPlayerCallbacks()
        importJob = nil; importRunning = false; deletedPlaylist = nil
        localPlaylists = (try? database.playlists()) ?? []
        summary = try? database.summary()
        historyEvents = []; historyDate = nil; openedPlaylist = nil
        previousPages.removeAll(); expandedVideo = nil; followedUploader = nil; following = []; returnAnchor = nil
        clearSearchSession(); readSearchHistory()
        tracks = []; playlists = []; section = .playlists
        isRestoringLibrary = false
        loadSection()
    }
    private func connectPlayerCallbacks() {
        player.onTrackChanged = { [weak self] track in self?.loadLyrics(track) }
        player.onError = { [weak self] error in self?.message = error.localizedDescription }
        lyricMessage = nil
        // A paused snapshot already has a current track before playback emits a track change.
        guard let track = player.currentTrack else { return }
        do {
            if let cached = try database.lyrics(trackID: track.id) { player.setLyrics(cached) }
        } catch {
            lyricMessage = error.localizedDescription
        }
    }
    // Per-profile runtime state stays out of portable backups and the sync log.
    private var searchHistoryKey: String {
        "search-history-v1." + (profile.map { String($0.id) } ?? "guest")
    }
    private func readSearchHistory() {
        searchHistory = (try? database.state([String].self, key: searchHistoryKey)) ?? []
    }
    private func updateSearchHistory(_ values: [String]) {
        guard !isRestoringLibrary else { return }
        do {
            if values.isEmpty { try database.removeState(key: searchHistoryKey) }
            else { try database.saveState(values, key: searchHistoryKey) }
            searchHistory = values
        } catch { notice = "无法更新搜索记录，请重试。" }
    }
    private func recordSearch(_ term: String) {
        guard !term.isEmpty, term.count <= 120,
              !term.contains(where: { $0.isNewline }),
              !["://", "b23.tv", "bilibili.com", "=", "/", "\\"].contains(where: { term.lowercased().contains($0) }) else { return }
        guard searchHistory.first != term else { return }
        updateSearchHistory([term] + searchHistory.filter { $0.caseInsensitiveCompare(term) != .orderedSame }.prefix(11))
    }
    func removeSearchHistory(_ term: String) {
        updateSearchHistory(searchHistory.filter { $0 != term })
    }
    func clearSearchHistory() { updateSearchHistory([]) }

    private func scheduleSuggestions() {
        suggestionTask?.cancel()
        searchSuggestions = []
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, !isRestoringLibrary else { return }
        let database = database
        suggestionTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(170))
                let suggestions = try await Task.detached(priority: .userInitiated) {
                    try database.search(term, limit: 5)
                }.value
                try Task.checkCancellation()
                self?.searchSuggestions = suggestions
            } catch { /* Suggestions are optional; submitting the query still works. */ }
        }
    }

    private func clearSearchSession() {
        searchCache.removeAll()
        query = ""; submittedSearch = ""; searchError = nil; paginationError = nil
        suggestionTask?.cancel(); searchSuggestions = []
        searchAnchor = nil; listAnchor = nil
        searchOrder = .manual; searchDuration = .any
    }
    func rememberSearchAnchor(_ trackID: String) {
        guard section == .search else { return }
        searchAnchor = trackID
    }
    func rememberListAnchor(_ trackID: String) {
        if section == .search { rememberSearchAnchor(trackID) }
        else if openedPlaylist != nil { listAnchor = trackID }
    }

    private struct BrowserPage {
        let section: LibrarySection
        let playlist: Playlist?
        let uploader: FollowingProfile?
        let parts: Track?
        let tracks: [Track]
        let playlists: [Playlist]
        let following: [FollowingProfile]
        let page: Int
        let hasMore: Bool
        let filter: String
        let artist: String
        let duration: PlaylistTrackFilter.Duration
        let added: PlaylistAddedFilter
        let sort: PlaylistSortOrder
        let query: String
        let submitted: String
        let local: Bool
        let searchError: String?
        let paginationError: String?
        let searchOrder: PlaylistSortOrder
        let searchDuration: SearchDuration
        let date: Date?
        let events: [ListeningEvent]
        let anchor: String?
        let reload: Bool

        var title: String { playlist?.title ?? uploader?.name ?? parts?.title ?? section.title }
    }
    private var previousPages: [BrowserPage] = []
    private(set) var expandedVideo: Track?
    private(set) var returnAnchor: String?
    private(set) var browserID = UUID()
    var backTitle: String? { previousPages.last?.title }

    private func rememberSearchResults() {
        guard section == .search, !submittedSearch.isEmpty,
              (!busy && searchError == nil) || !tracks.isEmpty else { return }
        searchCache[searchLocal] = SearchResults(term: submittedSearch, tracks: tracks, page: page,
            hasMore: hasMore, anchor: searchAnchor, order: searchOrder, duration: searchDuration)
    }

    private func rememberPage(anchor: String? = nil) {
        rememberSearchResults()
        previousPages.append(BrowserPage(section: section, playlist: openedPlaylist, uploader: followedUploader,
            parts: expandedVideo, tracks: tracks, playlists: playlists, following: following,
            page: page, hasMore: hasMore, filter: playlistQuery, artist: playlistArtist,
            duration: playlistDuration, added: playlistAdded, sort: playlistSort,
            query: section == .search ? submittedSearch : query, submitted: submittedSearch, local: searchLocal,
            searchError: searchError, paginationError: paginationError,
            searchOrder: searchOrder, searchDuration: searchDuration,
            date: historyDate, events: historyEvents, anchor: anchor ?? (section == .search ? searchAnchor : listAnchor),
            reload: busy && tracks.isEmpty && playlists.isEmpty && following.isEmpty && !showingDownloads))
        if previousPages.count > 24 { previousPages.removeFirst() }
        listAnchor = nil
        returnAnchor = nil
        browserID = UUID()
    }

    func goBack() {
        guard !isRestoringLibrary else { return }
        if showPlayer { showPlayer = false; return }
        guard let saved = previousPages.popLast() else { return }
        rememberSearchResults()
        routeTask?.cancel()
        routeID = UUID()
        busy = false
        section = saved.section
        openedPlaylist = saved.playlist
        followedUploader = saved.uploader
        expandedVideo = saved.parts
        tracks = saved.tracks
        playlists = saved.playlists
        following = saved.following
        page = saved.page
        hasMore = saved.hasMore
        playlistQuery = saved.filter
        playlistArtist = saved.artist
        playlistDuration = saved.duration
        playlistAdded = saved.added
        playlistSort = saved.sort
        query = saved.query
        submittedSearch = saved.submitted
        searchLocal = saved.local
        searchError = saved.searchError
        paginationError = saved.paginationError
        searchOrder = saved.searchOrder
        searchDuration = saved.searchDuration
        searchAnchor = saved.section == .search ? saved.anchor : nil
        listAnchor = saved.playlist == nil ? nil : saved.anchor
        historyDate = saved.date
        historyEvents = saved.events
        returnAnchor = saved.anchor
        browserID = UUID()
        // Preserve the restored rows until the live query has replaced the same prefix.
        if openedPlaylist?.kind == "local" || (section == .search && searchLocal) {
            loadSection(restoringPages: saved.page)
        } else if saved.reload || section == .playlists || section == .home {
            loadSection()
        }
    }

    func navigate(_ destination: LibrarySection) {
        guard !isRestoringLibrary else { return }
        if destination != section || openedPlaylist != nil || followedUploader != nil || expandedVideo != nil {
            rememberPage()
        } else if destination == .search {
            rememberSearchResults()
        }
        let cached = destination == .search ? searchCache[searchLocal] : nil
        enterSection(destination, cached: cached?.term == submittedSearch ? cached : nil)
    }

    private func enterSection(_ destination: LibrarySection, cached: SearchResults? = nil) {
        expandedVideo = nil
        hasMore = false
        resetPlaylistFilters(); historyDate = nil; historyEvents = []
        section = destination; followedUploader = nil; openedPlaylist = nil; page = 1; tracks = []; playlists = []; following = []
        returnAnchor = nil; listAnchor = nil
        if destination == .search {
            browserID = UUID()
            returnAnchor = cached?.anchor
            searchAnchor = cached?.anchor
            tracks = cached?.tracks ?? []
            page = cached?.page ?? 1
            hasMore = cached?.hasMore ?? false
            searchOrder = cached?.order ?? .manual
            searchDuration = cached?.duration ?? .any
        }
        loadSection(restoringPages: cached?.page)
    }
    func submitSearch() {
        guard !isRestoringLibrary else { return }
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        if section != .search || submittedSearch != keyword { rememberPage() }
        submittedSearch = keyword
        recordSearch(keyword)
        enterSection(.search)
    }

    func selectSearchSource(local: Bool, restorePrevious: Bool = true) {
        guard !isRestoringLibrary, searchLocal != local else { return }
        if section != .search { rememberPage() }
        rememberSearchResults()
        let cached = searchCache[local]
        let draft = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // A newly typed query wins. Otherwise each source remembers its own search.
        if restorePrevious, section == .search, !draft.isEmpty, draft == submittedSearch,
           let cached, cached.term != draft {
            query = cached.term
        }
        searchLocal = local
        submittedSearch = query.trimmingCharacters(in: .whitespacesAndNewlines)
        enterSection(.search, cached: cached?.term == submittedSearch ? cached : nil)
    }

    func clearSearch() {
        guard !isRestoringLibrary else { return }
        clearSearchSession()
        if section == .search { navigate(.search) }
    }

    func loadSection(more: Bool = false, restoringPages: Int? = nil) {
        guard !isRestoringLibrary else { return }
        routeTask?.cancel(); let token = UUID(); routeID = token; busy = true
        if !more { searchError = nil }
        paginationError = nil
        if showingDownloads {
            following = []
            busy = false
            hasMore = false
            return
        }
        let sort = playlistSort
        let filter = playlistFilter
        let sortedLocalPlaylist = openedPlaylist?.kind == "local" && sort != .manual
        // page represents the last successful response, never the in-flight request.
        let requestedPage = more ? page + 1 : 1
        let prefixPages = max(1, restoringPages ?? 1)
        let localLimit = prefixPages * 100
        if sortedLocalPlaylist && restoringPages == nil { tracks = []; hasMore = false }
        routeTask = Task { [weak self] in
            guard let self else { return }
            defer { if routeID == token { busy = false } }
            do {
                var resultTracks: [Track] = [], resultPlaylists: [Playlist] = [], resultFollowing: [FollowingProfile] = []
                var remoteHasMore: Bool?
                var loadedLocalPlaylists: [Playlist]?
                var loadedHomeShelves: LibraryDatabase.HomeShelves?
                try Task.checkCancellation()
                let destination = section
                if let followedUploader { resultTracks = try await api.uploaderTracks(userID: followedUploader.id, page: requestedPage) }
                else if let playlist = openedPlaylist {
                    if playlist.kind == "local" {
                        let database = database
                        resultTracks = try await Task.detached(priority: .userInitiated) {
                            if sortedLocalPlaylist {
                                return sort.ordered(try database.playlistTracks(playlistID: playlist.id, filter: filter))
                            }
                            return try database.playlistTracks(playlistID: playlist.id, filter: filter,
                                                               limit: localLimit, offset: (requestedPage - 1) * 100)
                        }.value
                    } else if playlist.kind == "favorite" {
                        let contents = try await api.favoriteContents(playlist)
                        try Task.checkCancellation()
                        guard routeID == token else { return }
                        resultTracks = contents.tracks
                        openedPlaylist?.summary = contents.summary
                        openedPlaylist?.count = resultTracks.count
                    } else {
                        let result = try await api.remoteTrackPage(playlist, page: requestedPage)
                        resultTracks = result.tracks
                        remoteHasMore = result.hasMore
                    }
                } else {
                    switch destination {
                    case .home:
                        let database = database
                        let result = try await Task.detached(priority: .userInitiated) {
                            (recent: try database.recentTracks(limit: 6), playlists: try database.playlists(),
                             shelves: try database.homeShelves())
                        }.value
                        resultTracks = result.recent
                        loadedLocalPlaylists = result.playlists
                        loadedHomeShelves = result.shelves
                    case .search:
                        if !submittedSearch.isEmpty {
                            if searchLocal {
                                resultTracks = try database.search(submittedSearch, limit: localLimit, offset: (requestedPage - 1) * 100)
                            } else {
                                let result = try await api.searchPage(submittedSearch, page: requestedPage)
                                resultTracks = result.tracks
                                remoteHasMore = result.hasMore
                            }
                        }
                    case .playlists: resultPlaylists = try database.playlists()
                    case .favorites: guard let profile else { showLogin = true; return }; resultPlaylists = try await api.favoriteFolders(userID: profile.id)
                    case .collections:
                        guard let profile else { showLogin = true; return }
                        let result = try await api.collectionPage(userID: profile.id, page: requestedPage)
                        resultPlaylists = result.playlists
                        remoteHasMore = result.hasMore
                    case .following:
                        guard let profile else { showLogin = true; return }
                        let result = try await api.followingPage(userID: profile.id, page: requestedPage)
                        resultFollowing = result.profiles
                        remoteHasMore = result.hasMore
                    case .watchLater: resultTracks = try await api.watchLater()
                    case .multipart:
                        if let expandedVideo { resultTracks = try await api.pages(expandedVideo) }
                        else { resultTracks = (try database.state([Track].self, key: "multipart")) ?? [] }
                    case .history, .profile:
                        let database = database
                        let date = historyDate
                        let result = try await Task.detached { (try database.summary(), try database.recentTracks(limit: 100, offset: (requestedPage - 1) * 100), try date.map { try database.listeningEvents(on: $0, offset: (requestedPage - 1) * 100) } ?? []) }.value
                        try Task.checkCancellation(); guard routeID == token else { return }
                        summary = result.0; resultTracks = date == nil ? result.1 : result.2.map(\.track)
                        historyEvents = more ? historyEvents + result.2 : result.2
                    case .downloads, .localFiles: break
                    }
                }
                try Task.checkCancellation(); guard routeID == token else { return }
                let updatedPlaylists = try loadedLocalPlaylists ?? database.playlists()
                var seenTracks = Set(more ? tracks.map(\.id) : [])
                var seenPlaylists = Set(more ? playlists.map(\.id) : [])
                var seenPeople = Set(more ? following.map(\.id) : [])
                let uniqueTracks = resultTracks.filter { seenTracks.insert($0.id).inserted }
                let uniquePlaylists = resultPlaylists.filter { seenPlaylists.insert($0.id).inserted }
                let uniquePeople = resultFollowing.filter { seenPeople.insert($0.id).inserted }
                let receivedCount = resultTracks.count + resultPlaylists.count + resultFollowing.count
                let uniqueCount = uniqueTracks.count + uniquePlaylists.count + uniquePeople.count
                let paginatedRemote = remoteHasMore == true || (followedUploader != nil && resultTracks.count >= 30)
                if more && paginatedRemote && receivedCount > 0 && uniqueCount == 0 {
                    throw APIError.unavailable("这一页没有返回新的项目，请重试。")
                }
                // Revalidate the first remote page without replaying every paginated request.
                // Only keep subsequent pages if the first page is still identical.
                let keepTail = !more && destination == .search && !searchLocal && prefixPages > 1 &&
                    remoteHasMore == true && !uniqueTracks.isEmpty && tracks.starts(with: uniqueTracks)
                if more {
                    tracks += uniqueTracks
                    playlists += uniquePlaylists
                    following += uniquePeople
                }
                else if !keepTail {
                    if let anchor = returnAnchor, openedPlaylist?.kind == "local", restoringPages != nil,
                       !seenTracks.contains(anchor), let oldIndex = tracks.firstIndex(where: { $0.id == anchor }) {
                        let fallback = uniqueTracks.isEmpty ? nil : uniqueTracks[min(oldIndex, uniqueTracks.count - 1)].id
                        returnAnchor = fallback
                        listAnchor = fallback
                    }
                    tracks = uniqueTracks
                    playlists = uniquePlaylists
                    following = uniquePeople
                }
                if !keepTail {
                    page = requestedPage
                    if openedPlaylist?.kind == "local" || (destination == .search && searchLocal) {
                        hasMore = !sortedLocalPlaylist && resultTracks.count == localLimit
                        if !sortedLocalPlaylist && prefixPages > 1 { page = max(1, (resultTracks.count + 99) / 100) }
                    } else if openedPlaylist?.kind == "favorite" {
                        hasMore = false
                    } else if let remoteHasMore {
                        hasMore = remoteHasMore
                    } else if followedUploader != nil {
                        hasMore = resultTracks.count >= 30
                    } else {
                        switch destination {
                        case .history, .profile: hasMore = resultTracks.count >= 100
                        default: hasMore = false
                        }
                    }
                }
                localPlaylists = updatedPlaylists
                if let loadedHomeShelves {
                    homePlaylistSnapshot = updatedPlaylists
                    homeShelves = loadedHomeShelves
                }
                if let opened = openedPlaylist, opened.kind == "local" {
                    openedPlaylist = localPlaylists.first { $0.id == opened.id }
                    if openedPlaylist == nil {
                        // A different window or a sync may have removed this saved destination.
                        previousPages.removeAll { $0.playlist?.id == opened.id }
                        enterSection(.playlists)
                        notice = "歌单已移除，已返回歌单列表。"
                    }
                }
            } catch is CancellationError { }
            catch {
                guard routeID == token, !Task.isCancelled else { return }
                if more { paginationError = error.localizedDescription }
                else if section == .search { searchError = error.localizedDescription }
                else { message = error.localizedDescription }
            }
        }
    }
    func openLocalPlaylist(_ playlist: Playlist) {
        guard !isRestoringLibrary else { return }
        open(playlist)
    }
    func open(_ playlist: Playlist) {
        guard !isRestoringLibrary else { return }
        if openedPlaylist?.id != playlist.id {
            let fromGrid = openedPlaylist == nil && [.playlists, .collections, .favorites].contains(section)
            rememberPage(anchor: fromGrid ? playlist.id : nil)
        }
        if playlist.kind == "local" || playlist.kind == "downloads" { section = .playlists }
        expandedVideo = nil
        followedUploader = nil
        following = []
        resetPlaylistFilters(); openedPlaylist = playlist; tracks = []; page = 1; hasMore = false
        playlistSort = (playlist.kind == "local" || showingDownloads ? playlistSortDefaults.string(forKey: "playlist-view-order." + playlist.id) : nil)
            .flatMap(PlaylistSortOrder.init(rawValue:)) ?? .manual
        loadSection()
    }
    func setPlaylistSort(_ sort: PlaylistSortOrder) {
        guard !isRestoringLibrary, let playlist = openedPlaylist, playlist.kind == "local" || showingDownloads, playlistSort != sort else { return }
        playlistSort = sort
        let key = "playlist-view-order." + playlist.id
        if sort == .manual { playlistSortDefaults.removeObject(forKey: key) }
        else { playlistSortDefaults.set(sort.rawValue, forKey: key) }
        tracks = []; hasMore = false
        loadSection()
    }
    func loadMore() { guard !isRestoringLibrary, hasMore, !busy else { return }; loadSection(more: true) }
    func play(_ track: Track) {
        guard !isRestoringLibrary else { return }
        if let playlist = openedPlaylist, playlist.kind == "local" {
            do {
                let all = try collectionTracks()
                guard let index = all.firstIndex(where: { $0.id == track.id }) else { return }
                player.setQueue(all, index: index)
            } catch { message = error.localizedDescription }
            return
        }
        let visible = displayedTracks
        if let index = visible.firstIndex(where: { $0.id == track.id }) { player.setQueue(visible, index: index) }
        else { player.setQueue([track]) }
    }
    func collectionTracks() throws -> [Track] {
        guard !isRestoringLibrary else { throw APIError.unavailable("资料恢复正在进行，请稍候。") }
        if let playlist = openedPlaylist, playlist.kind == "local" {
            if playlistSort != .manual {
                guard !busy else { throw APIError.unavailable("正在读取歌单，请稍候。") }
                return tracks
            }
            return try database.playlistTracks(playlistID: playlist.id, filter: playlistFilter)
        }
        return displayedTracks
    }
    func playCollection() {
        do { let all = try collectionTracks(); if !all.isEmpty { player.setQueue(all) } }
        catch { message = error.localizedDescription }
    }
    var canContinueParts: Bool {
        guard section == .multipart, openedPlaylist == nil, tracks.count > 1, let first = tracks.first else { return false }
        return tracks.allSatisfy { $0.source == "bilibili" && $0.bvid == first.bvid && $0.cid != nil }
    }
    func continueParts() {
        guard !isRestoringLibrary, !busy, canContinueParts else { return }
        if let current = player.currentTrack, tracks.contains(where: { $0.id == current.id }),
           player.isPlaybackRequested { return }
        do {
            guard let index = try database.resumePartIndex(in: tracks) else {
                message = "没有可续播的分 P。"
                return
            }
            player.setQueue(tracks, index: index)
        } catch { message = error.localizedDescription }
    }
    func enqueueCollection() {
        do { let added = player.enqueue(try collectionTracks()); notice = "已加入队列 \(added) 首歌曲，已跳过重复项。" }
        catch { message = error.localizedDescription }
    }
    func downloadCollection() {
        do { download(try collectionTracks()) }
        catch { message = error.localizedDescription }
    }
    func download(_ tracks: [Track]) {
        downloads.add(tracks, quality: player.preferences.audioQuality ?? .aac)
    }
    func selectHistoryDate(_ date: Date?) {
        guard !isRestoringLibrary else { return }
        if historyDate == nil && date != nil { rememberPage() }
        if date == nil, historyDate != nil, previousPages.last?.section == section, previousPages.last?.date == nil {
            goBack()
            return
        }
        historyDate = date; historyEvents = []; tracks = []; hasMore = false; page = 1; loadSection()
    }
    @discardableResult
    func createPlaylist(_ title: String, summary: String? = nil, tracks: [Track] = []) -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isRestoringLibrary, !name.isEmpty else { return false }
        let playlist = Playlist(title: name, summary: summary)
        do { try database.savePlaylist(playlist, tracks: tracks) }
        catch { message = error.localizedDescription; return false }
        do {
            localPlaylists = try database.playlists()
            if section == .playlists && openedPlaylist == nil { loadSection() }
            if !tracks.isEmpty, let saved = localPlaylists.first(where: { $0.id == playlist.id }) {
                notice = "已保存到「\(name)」 · \(saved.count) 首"
            }
        } catch { message = error.localizedDescription }
        return true
    }
    func renamePlaylist(_ playlist: Playlist, title: String, summary: String? = nil) {
        guard !isRestoringLibrary else { return }
        do {
            try database.renamePlaylist(playlist.id, title: title, summary: summary)
            localPlaylists = try database.playlists()
            if openedPlaylist?.id == playlist.id {
                openedPlaylist = localPlaylists.first { $0.id == playlist.id }
            }
            loadSection()
        } catch { message = error.localizedDescription }
    }
    func add(_ track: Track, to playlist: Playlist) {
        add([track], to: playlist)
    }
    func add(_ tracks: [Track], to playlist: Playlist) {
        guard !isRestoringLibrary else { return }
        do { try database.append(tracks, to: playlist.id); notice = "已添加到「\(playlist.title)」"; localPlaylists = try database.playlists(); if openedPlaylist?.id == playlist.id { loadSection() } }
        catch { message = error.localizedDescription }
    }
    func deletePlaylist(_ playlist: Playlist) {
        guard !isRestoringLibrary else { return }
        do {
            let previousDeletion = deletedPlaylist
            try database.deletePlaylist(playlist.id)
            deletedPlaylist = try database.deletedPlaylist()
            localPlaylists = try database.playlists()
            if let previousDeletion, previousDeletion.id != deletedPlaylist?.id {
                let file = playlistOrganization.coverFiles[previousDeletion.id]
                if updatePlaylistOrganization({
                    $0.pinned.remove(previousDeletion.id)
                    $0.folderAssignments.removeValue(forKey: previousDeletion.id)
                    $0.coverFiles.removeValue(forKey: previousDeletion.id)
                }) { removePlaylistCoverFile(file) }
            }
            previousPages.removeAll { $0.playlist?.id == playlist.id }
            if openedPlaylist?.id == playlist.id { enterSection(.playlists) } else { loadSection() }
        }
        catch { message = error.localizedDescription }
    }
    func undoPlaylistDeletion() {
        guard !isRestoringLibrary else { return }
        do {
            try database.restoreDeletedPlaylist()
            deletedPlaylist = nil
            localPlaylists = try database.playlists()
            loadSection()
        }
        catch { message = error.localizedDescription }
    }
    func remove(_ track: Track, from playlist: Playlist) {
        guard !isRestoringLibrary else { return }
        do { try database.removeTrack(track.id, from: playlist.id); loadSection() }
        catch { message = error.localizedDescription }
    }
    func expandPages(_ track: Track) {
        guard !isRestoringLibrary else { return }
        let token = UUID()
        routeTask?.cancel(); routeID = token; busy = true
        let epoch = libraryEpoch
        routeTask = Task { [weak self] in
            guard let self else { return }; defer { if routeID == token { busy = false } }
            do {
                let result = try await api.pages(track); try Task.checkCancellation()
                guard !isRestoringLibrary, libraryEpoch == epoch else { return }
                var remembered = (try database.state([Track].self, key: "multipart")) ?? []
                if !remembered.contains(where: { $0.bvid == track.bvid }) { remembered.append(track); try database.saveState(remembered, key: "multipart") }
                guard routeID == token else { return }
                busy = false
                if expandedVideo?.bvid != track.bvid { rememberPage(anchor: track.id) }
                expandedVideo = track
                followedUploader = nil; following = []; page = 1
                section = .multipart; openedPlaylist = nil; tracks = result; playlists = []; hasMore = false
                searchError = nil; paginationError = nil
            } catch is CancellationError { } catch {
                if routeID == token && !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }
    func openFollowing(_ person: FollowingProfile) {
        guard !isRestoringLibrary else { return }
        rememberPage(anchor: String(person.id))
        expandedVideo = nil
        followedUploader = person; openedPlaylist = nil; tracks = []; playlists = []; following = []; hasMore = false; page = 1; loadSection()
    }
    func cancelLoginRetry() {
        loginRetry?.cancel()
        loginRetry = nil
    }

    func login(cookie: String) async throws {
        guard !accountOperationInProgress else { throw APIError.unavailable("正在读取账号，请稍后再试。") }
        accountOperationInProgress = true
        defer { accountOperationInProgress = false }
        await api.setCookie(cookie)
        let signedInProfile: BilibiliProfile
        do { signedInProfile = try await api.profile() }
        catch { await api.setCookie(activeCookie); throw error }
        cancelLoginRetry()
        loginRecovery = nil
        persistLogin(cookie, using: biliCredentials)
        activeCookie = cookie
        if profile?.id != signedInProfile.id {
            previousPages.removeAll(); clearSearchSession()
        }
        profile = signedInProfile
        readSearchHistory()
        if !loginForCurrentSessionOnly { showLogin = false }
        loadSection()
    }
    func logout() async {
        guard !accountOperationInProgress else { return }
        accountOperationInProgress = true
        defer { accountOperationInProgress = false }
        accountDefaults.set(true, forKey: Self.suppressAccountRestore)
        cancelLoginRetry()
        loginRecovery = nil
        try? biliCredentials.remove()
        pauseImport()
        downloads.pauseAll()
        player.pause()
        player.stop()
        await api.setCookie("")
        activeCookie = ""
        previousPages.removeAll(); returnAnchor = nil
        routeTask?.cancel(); routeID = UUID(); busy = false
        openedPlaylist = nil; expandedVideo = nil; followedUploader = nil; following = []
        profile = nil
        clearSearchSession(); readSearchHistory()
        loginForCurrentSessionOnly = false
        tracks = []
        playlists = []
        hasMore = false
        page = 1
    }
    func loadLyrics(_ track: Track) {
        guard !isRestoringLibrary else { return }
        lyricTask?.cancel(); player.setLyrics(LyricDocument()); lyricMessage = nil
        lyricTask = Task { [weak self] in
            guard let self else { return }
            do {
                let document: LyricDocument
                if let cached = try database.lyrics(trackID: track.id) { document = cached }
                else { document = try await music.automaticLyrics(for: track); try Task.checkCancellation(); try database.saveLyrics(document, trackID: track.id, synchronize: false) }
                try Task.checkCancellation(); guard player.currentTrack?.id == track.id else { return }
                player.setLyrics(document)
            } catch is CancellationError { } catch { if player.currentTrack?.id == track.id { lyricMessage = error.localizedDescription } }
        }
    }
    func applyLyrics(_ document: LyricDocument) throws {
        guard !isRestoringLibrary else { throw APIError.unavailable("资料恢复正在进行，请稍候。") }
        guard let track = player.currentTrack else { return }
        try database.saveLyrics(document, trackID: track.id, track: track); player.setLyrics(document); lyricMessage = nil
    }
    func setTrackLyricOffset(_ seconds: Double) {
        guard !isRestoringLibrary, seconds.isFinite, !player.lyrics.lines.isEmpty else { return }
        var document = player.lyrics
        document.offset = seconds
        do { try applyLyrics(document) } catch { message = error.localizedDescription }
    }
    func searchLyrics(_ query: String) async {
        guard !isRestoringLibrary else { return }
        let epoch = libraryEpoch
        do {
            let results = try await music.searchLyrics(query, source: lyricSource)
            guard !Task.isCancelled, !isRestoringLibrary, libraryEpoch == epoch else { return }
            lyricCandidates = results
        } catch { if !Task.isCancelled && libraryEpoch == epoch && !isRestoringLibrary { message = error.localizedDescription } }
    }
    func chooseLyrics(_ candidate: LyricCandidate) async {
        guard !isRestoringLibrary, let trackID = player.currentTrack?.id else { return }
        let epoch = libraryEpoch
        lyricChoiceTask?.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let document = try await music.lyrics(candidate)
                try Task.checkCancellation()
                guard !isRestoringLibrary, libraryEpoch == epoch, player.currentTrack?.id == trackID else { return }
                try applyLyrics(document)
            } catch { if libraryEpoch == epoch && !isRestoringLibrary && !Task.isCancelled { message = error.localizedDescription } }
        }
        lyricChoiceTask = task
        await task.value
    }
    func beginImport(input: String, source: String) async {
        guard !isRestoringLibrary, !importRunning else { return }
        let epoch = libraryEpoch
        importFetchTask?.cancel()
        busy = true
        let task = Task { [weak self] in
            guard let self else { return }
            defer { if libraryEpoch == epoch { busy = false } }
            do {
                let (title, songs) = try await music.fetchPlaylist(input: input, source: source)
                try Task.checkCancellation()
                guard !isRestoringLibrary, libraryEpoch == epoch else { return }
                importJob = ImportJob(title: title, matches: songs.map { ImportMatch(song: $0) }); persistImport(); resumeImport()
            } catch { if libraryEpoch == epoch && !isRestoringLibrary && !Task.isCancelled { message = error.localizedDescription } }
        }
        importFetchTask = task
        await task.value
    }
    func resumeImport() {
        guard !isRestoringLibrary, !importRunning, let job = importJob, !job.saved else { return }
        if let until = job.cooldownUntil, until > Date() {
            message = "匹配暂时冷却中，请在 " + until.formatted(date: .omitted, time: .standard) + " 后继续。"
            return
        }
        importJob?.cooldownUntil = nil
        importJob?.pauseReason = nil
        importRunning = true
        importTask = Task { [weak self] in
            guard let self else { return }; defer { importRunning = false }
            var consecutiveEmpty = 0
            while let job = importJob, job.cursor < job.matches.count {
                let index = job.cursor, song = job.matches[index].song
                if job.matches[index].reviewed || job.matches[index].track != nil { importJob?.cursor = index + 1; persistImport(); continue }
                do {
                    let sorted = try await api.importCandidates(for: song)
                    try Task.checkCancellation()
                    importJob?.matches[index].candidates = Array(sorted.prefix(8))
                    importJob?.matches[index].selected = sorted.isEmpty ? nil : 0
                    importJob?.matches[index].score = sorted.first.map { Matching.score(song, $0) } ?? 0
                    importJob?.matches[index].error = sorted.isEmpty ? "未找到歌名相关的结果，请重新搜索或粘贴 B 站视频链接。" : nil
                    consecutiveEmpty = sorted.isEmpty ? consecutiveEmpty + 1 : 0
                    if consecutiveEmpty >= 5 {
                        pauseImportForRecovery("连续 5 首未找到相关结果，可能是搜索受限或关键词不合适。已暂停，请稍后重试失败项。", seconds: 300)
                        return
                    }
                } catch is CancellationError { persistImport(); return }
                catch {
                    if Task.isCancelled { persistImport(); return }
                    importJob?.matches[index].error = error.localizedDescription
                    let reason: String
                    let rateLimited: Bool
                    if case APIError.remote(let code, let detail) = error {
                        reason = "搜索服务错误（\(code)）：\(detail)"
                        rateLimited = [412, 429, -412, -352].contains(code)
                    } else {
                        reason = error.localizedDescription
                        rateLimited = false
                    }
                    pauseImportForRecovery(reason + "。当前歌曲未跳过，请稍后继续。", seconds: rateLimited ? 300 : 60)
                    return
                }
                importJob?.cursor = index + 1; persistImport()
            }
        }
    }
    @discardableResult func selectImportTrack(_ track: Track, at index: Int, jobID: String) -> Bool {
        guard !isRestoringLibrary else { return false }
        guard var job = importJob, job.id == jobID, !job.saved, job.matches.indices.contains(index) else {
            message = "导入任务已变化，请重新打开歌曲的搜索窗口。"
            return false
        }
        // Mutate a local value before publishing it to Observation. Reading importJob
        // during an in-place nested write violates Swift's exclusive-access rule.
        var match = job.matches[index]
        if let existing = match.candidates.firstIndex(where: { $0.id == track.id }) {
            match.candidates[existing] = track
            match.selected = existing
        } else {
            match.candidates.append(track)
            match.selected = match.candidates.count - 1
        }
        match.score = Matching.score(match.song, track)
        match.error = nil
        match.reviewed = true
        job.matches[index] = match
        do {
            try database.saveState(job, key: "import-job")
            importJob = job
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }
    func retryFailedImport() {
        guard !isRestoringLibrary, !importRunning, let job = importJob else { return }
        if let until = job.cooldownUntil, until > Date() {
            message = "匹配暂时冷却中，请在 " + until.formatted(date: .omitted, time: .standard) + " 后重试。"
            return
        }
        guard importJob?.retryFailures() == true else { return }
        persistImport()
        resumeImport()
    }
    private func pauseImportForRecovery(_ reason: String, seconds: TimeInterval) {
        guard !isRestoringLibrary else { return }
        importJob?.pauseReason = reason
        importJob?.cooldownUntil = Date().addingTimeInterval(seconds)
        persistImport()
        message = reason
    }
    func pauseImport() { importTask?.cancel(); importFetchTask?.cancel() }
    func persistImport() { guard !isRestoringLibrary else { return }; do { if let importJob { try database.saveState(importJob, key: "import-job") } } catch { message = error.localizedDescription } }
    func saveImport() {
        guard !isRestoringLibrary, let job = importJob, !importRunning else { return }
        guard job.matches.allSatisfy({ $0.reviewed || ($0.track != nil && $0.score >= 0.72) }) else { message = "请先确认或跳过所有未匹配和低置信度项目。"; return }
        let selected = job.matches.compactMap(\.track)
        guard !selected.isEmpty else { message = "没有可保存的歌曲。"; return }
        do { try database.savePlaylist(Playlist(title: job.title), tracks: selected); importJob?.saved = true; persistImport(); localPlaylists = try database.playlists(); message = "已保存 \(selected.count) 首歌曲到「\(job.title)」。" }
        catch { message = error.localizedDescription }
    }
    func updateVisibility() {
        player.visualizerVisible = mainWindowVisible && showPlayer && stageQuery == nil
        floatingController?.update()
    }
    func editLocalAudio(_ track: Track) -> Bool {
        guard !isRestoringLibrary, track.source == "local" else { return false }
        do { try database.saveLocalTrack(track, protectingExisting: true); localFilesRevision += 1; notice = "歌曲资料已更新，原音频文件未改动。"; loadSection(); return true }
        catch { message = "资料未保存：" + error.localizedDescription; return false }
    }
    func chooseLocalAudio(relinking original: Track? = nil) {
        guard !isRestoringLibrary else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = original == nil
        panel.allowedFileTypes = ["mp3", "aac", "m4a", "flac", "wav"]
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls, epoch = libraryEpoch
        importFetchTask?.cancel()
        importFetchTask = Task {
            do {
                for url in urls {
                    let track = try await LocalMusic.read(url, replacing: original)
                    try Task.checkCancellation()
                    guard !isRestoringLibrary, libraryEpoch == epoch else { return }
                    try database.saveLocalTrack(track, protectingExisting: original != nil)
                    localFilesRevision += 1
                }
                message = original == nil ? "已导入原文件引用，音频未复制或改写。" : "文件已重新关联，歌曲身份和历史保持。当前队列仍使用原地址。"
                loadSection()
            } catch { if !Task.isCancelled && libraryEpoch == epoch { message = "文件不可读取或导入未完成，已保留现有资料：" + error.localizedDescription } }
        }
    }
    func shutdown() { suggestionTask?.cancel(); loginRetry?.cancel(); lan.shutdown(); compactPlayer.close(); pauseImport(); downloads.pauseAll(); player.shutdown() }
}

extension AppModel {
    private func resetPlaylistFilters() {
        playlistQuery = ""
        playlistArtist = ""
        playlistDuration = .any
        playlistAdded = .any
    }

    func setPlaylistFilters(artist: String, duration: PlaylistTrackFilter.Duration, added: PlaylistAddedFilter) {
        guard !isRestoringLibrary, openedPlaylist?.kind == "local" || showingDownloads else { return }
        let artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let added: PlaylistAddedFilter = showingDownloads ? .any : added
        guard artist != playlistArtist || duration != playlistDuration || added != playlistAdded else { return }
        playlistArtist = artist
        playlistDuration = duration
        playlistAdded = added
        tracks = []
        hasMore = false
        loadSection()
    }

    func clearPlaylistFilters() {
        guard hasPlaylistFilters else { return }
        resetPlaylistFilters()
        tracks = []
        hasMore = false
        loadSection()
    }

    var playlistFolders: [PlaylistFolder] { playlistOrganization.folders }

    var pinnedPlaylists: [Playlist] {
        localPlaylists.filter { playlistOrganization.pinned.contains($0.id) }
    }

    var unfiledPlaylists: [Playlist] {
        libraryPlaylists.filter {
            !playlistOrganization.pinned.contains($0.id) && playlistOrganization.folderAssignments[$0.id] == nil
        }
    }

    func playlists(in folder: PlaylistFolder) -> [Playlist] {
        localPlaylists.filter {
            !playlistOrganization.pinned.contains($0.id) && playlistOrganization.folderAssignments[$0.id] == folder.id
        }
    }

    func createPlaylistFolder(_ name: String) {
        guard let name = availableFolderName(name) else { return }
        updatePlaylistOrganization { $0.folders.append(PlaylistFolder(id: UUID().uuidString, name: name)) }
    }

    func renamePlaylistFolder(_ folder: PlaylistFolder, to name: String) {
        guard let name = availableFolderName(name, excluding: folder.id) else { return }
        updatePlaylistOrganization {
            guard let index = $0.folders.firstIndex(where: { $0.id == folder.id }) else { return }
            $0.folders[index].name = name
        }
    }

    func deletePlaylistFolder(_ folder: PlaylistFolder) {
        updatePlaylistOrganization {
            $0.folders.removeAll { $0.id == folder.id }
            $0.folderAssignments = $0.folderAssignments.filter { $0.value != folder.id }
        }
    }

    private func availableFolderName(_ raw: String, excluding id: String? = nil) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        guard !playlistFolders.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            message = "已有同名文件夹。"
            return nil
        }
        return name
    }

    func organizePlaylists(_ ids: Set<String>, action: PlaylistBatchAction) -> Bool {
        let valid = Set(localPlaylists.filter { $0.kind == "local" }.map(\.id))
        guard !ids.isEmpty, ids.isSubset(of: valid) else { return false }
        if case .move(let folderID?) = action, !playlistFolders.contains(where: { $0.id == folderID }) { return false }
        return updatePlaylistOrganization { organization in
            switch action {
            case .pin(true): organization.pinned.formUnion(ids)
            case .pin(false): organization.pinned.subtract(ids)
            case .move(let folderID):
                for id in ids { organization.folderAssignments[id] = folderID }
            }
        }
    }

    func togglePin(for playlist: Playlist) {
        guard playlist.kind == "local" else { return }
        updatePlaylistOrganization {
            if $0.pinned.contains(playlist.id) { $0.pinned.remove(playlist.id) }
            else { $0.pinned.insert(playlist.id) }
        }
    }

    func placePlaylist(_ playlist: Playlist, in folder: PlaylistFolder?) {
        guard playlist.kind == "local", folder == nil || playlistFolders.contains(where: { $0.id == folder?.id }) else { return }
        updatePlaylistOrganization { $0.folderAssignments[playlist.id] = folder?.id }
    }

    @discardableResult
    private func updatePlaylistOrganization(_ edit: (inout PlaylistOrganization) -> Void) -> Bool {
        guard !isRestoringLibrary else { return false }
        var updated = playlistOrganization
        edit(&updated)
        do {
            try database.saveState(updated, key: "playlist-organization")
            playlistOrganization = updated
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    func playlistCover(for playlist: Playlist) -> NSImage? {
        guard let file = playlistOrganization.coverFiles[playlist.id] else { return nil }
        if let image = playlistCoverImages.object(forKey: file as NSUUID) { return image }
        guard let image = NSImage(contentsOf: playlistCoverURL(file)) else { return nil }
        playlistCoverImages.setObject(image, forKey: file as NSUUID)
        return image
    }

    func choosePlaylistCover(for playlist: Playlist) {
        guard !isRestoringLibrary, playlist.kind == "local" else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "使用此图片"
        guard panel.runModal() == .OK, let source = panel.url else { return }
        do { try storePlaylistCover(source, for: playlist) }
        catch { message = error.localizedDescription }
    }

    private func storePlaylistCover(_ source: URL, for playlist: Playlist) throws {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 640
              ] as CFDictionary) else { throw APIError.unavailable("无法读取这张图片。") }
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw APIError.unavailable("无法保存这张图片。")
        }
        CGImageDestinationAddImage(output, thumbnail, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw APIError.unavailable("无法保存这张图片。") }
        let file = UUID()
        let previous = playlistOrganization.coverFiles[playlist.id]
        try FileManager.default.createDirectory(at: playlistCoverDirectory, withIntermediateDirectories: true)
        try (data as Data).write(to: playlistCoverURL(file), options: .atomic)
        if updatePlaylistOrganization({ $0.coverFiles[playlist.id] = file }) { removePlaylistCoverFile(previous) }
        else { removePlaylistCoverFile(file) }
    }

    func resetPlaylistCover(for playlist: Playlist) {
        guard let file = playlistOrganization.coverFiles[playlist.id] else { return }
        if updatePlaylistOrganization({ $0.coverFiles.removeValue(forKey: playlist.id) }) { removePlaylistCoverFile(file) }
    }

    private func playlistCoverURL(_ file: UUID) -> URL {
        playlistCoverDirectory.appendingPathComponent(file.uuidString).appendingPathExtension("jpg")
    }

    private func removePlaylistCoverFile(_ file: UUID?) {
        guard let file else { return }
        playlistCoverImages.removeObject(forKey: file as NSUUID)
        try? FileManager.default.removeItem(at: playlistCoverURL(file))
    }

    func beginPlaylistTrackDrag(_ track: Track, additional: [Track]) -> UUID {
        let drag = PlaylistTrackDrag(track: track, additional: additional, playlistID: openedPlaylist?.id)
        playlistTrackDrag = drag
        return drag.id
    }

    func canDropPlaylistTrack(on playlist: Playlist) -> Bool {
        !isRestoringLibrary && playlist.kind == "local" && playlistTrackDrag?.playlistID != playlist.id && playlistTrackDrag != nil
    }

    func canReorderPlaylistTrack(relativeTo target: Track) -> Bool {
        guard canReorderPlaylist, let drag = playlistTrackDrag else { return false }
        return drag.track.id != target.id && drag.playlistID == openedPlaylist?.id
    }

    func addDraggedTracks(_ id: UUID, to playlist: Playlist) {
        guard !isRestoringLibrary, playlist.kind == "local", localPlaylists.contains(where: { $0.id == playlist.id }),
              let drag = playlistTrackDrag, drag.id == id, drag.playlistID != playlist.id else { return }
        playlistTrackDrag = nil
        add(drag.additional.isEmpty ? [drag.track] : drag.additional, to: playlist)
    }

    func reorderDraggedTrack(_ id: UUID, relativeTo target: Track, after: Bool) {
        guard canReorderPlaylist, let playlist = openedPlaylist,
              let drag = playlistTrackDrag, drag.id == id, drag.playlistID == playlist.id, drag.track.id != target.id else { return }
        playlistTrackDrag = nil
        let database = database, pages = page, pending = playlistReorderTask
        playlistReorderTask = Task { [weak self] in
            await pending?.value
            guard let self, !isRestoringLibrary else { return }
            do {
                let changed = try await Task.detached(priority: .userInitiated) {
                    try database.moveTrack(drag.track.id, in: playlist.id, relativeTo: target.id, after: after)
                }.value
                if changed, openedPlaylist?.id == playlist.id { loadSection(restoringPages: max(pages, page)) }
            } catch { message = error.localizedDescription }
        }
    }
}
