import AppKit
import BBPlayerCore
import SwiftUI

struct SearchPreviewQuery: Equatable {
    let term: String
    let account: Int64?

    init?(draft: String, account: Int64?, active: Bool, local: Bool, composing: Bool, loadedTerm: String?) {
        let term = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard active, !local, !composing, !term.isEmpty, term.count <= 120, term != loadedTerm,
              !term.contains(where: \.isNewline),
              !["b23.tv", "bilibili.com", "/", "\\", "=", "?", "&", "@", "#"].contains(where: term.localizedCaseInsensitiveContains)
        else { return nil }
        self.term = term
        self.account = account
    }

    func results(
        delay: Duration = .milliseconds(420),
        lookup: (String) async throws -> [Track]
    ) async throws -> [Track] {
        try await Task.sleep(for: delay)
        try Task.checkCancellation()
        let tracks = try await lookup(term)
        try Task.checkCancellation()
        return Array(tracks.prefix(5))
    }
}

enum SearchSuggestion: Identifiable {
    case term(String)
    case track(Track, local: Bool)

    var id: String {
        switch self {
        case .term(let value): "history:" + value
        case .track(let track, _): "track:" + track.id
        }
    }

    static func nextID(in ids: [String], selected: String?, direction: Int) -> String? {
        guard let first = ids.first, let last = ids.last else { return nil }
        guard let selected, let index = ids.firstIndex(of: selected) else { return direction < 0 ? last : first }
        return ids[(index + direction + ids.count) % ids.count]
    }
}

struct MusicSearchBar: View {
    @Bindable var model: AppModel
    var focused: FocusState<Bool>.Binding
    @Environment(\.playbackColors) private var colors
    @State private var editor = SearchFieldEditor()
    @State private var composing = false
    @State private var engaged = false
    @State private var editedDraft: String?
    @State private var selectedID: String?
    @State private var clearBrowserID: UUID?
    @State private var response: PreviewResponse?

    private struct PreviewResponse {
        let request: SearchPreviewQuery
        let tracks: [Track]
        let failed: Bool
    }

    private var term: String { model.query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var active: Bool {
        engaged && focused.wrappedValue && model.playbackPanel == nil && !model.isRestoringLibrary
    }
    private var editingText: Binding<String> {
        Binding(get: { model.query }, set: { draft in
            guard draft != model.query else { return }
            engage()
            editedDraft = draft
            model.query = draft
        })
    }
    private var loadedTerm: String? {
        model.section == .search && model.searchError == nil ? model.submittedSearch : nil
    }
    private var request: SearchPreviewQuery? {
        guard editedDraft == model.query else { return nil }
        return SearchPreviewQuery(draft: model.query, account: model.profile?.id, active: active,
                           local: model.searchLocal, composing: composing, loadedTerm: loadedTerm)
    }
    private var currentResponse: PreviewResponse? {
        guard response?.request == request else { return nil }
        return response
    }
    private var remoteTracks: [Track] {
        guard !model.searchLocal else { return [] }
        let loaded = term == loadedTerm ? Array(model.displayedTracks.prefix(5)) : []
        let tracks = currentResponse?.tracks ?? loaded
        var seen = Set(model.searchSuggestions.map(\.id))
        return tracks.filter { seen.insert($0.id).inserted }
    }
    private var suggestions: [SearchSuggestion] {
        if term.isEmpty { return model.searchHistory.map(SearchSuggestion.term) }
        return model.searchSuggestions.map { .track($0, local: true) }
            + remoteTracks.map { .track($0, local: false) }
    }
    private var showingDropdown: Bool {
        active && !composing && (!suggestions.isEmpty || request != nil)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(model.searchLocal ? "搜索本地曲库" : "搜索歌曲、BV 号或 B 站链接", text: editingText)
                .textFieldStyle(.plain)
                .focused(focused)
                .simultaneousGesture(TapGesture().onEnded { engage() })
                .onSubmit { if !editor.hasMarkedText { submit() } }
            if !model.query.isEmpty {
                Button {
                    engage()
                    editedDraft = nil
                    model.clearSearch()
                    clearBrowserID = model.browserID
                    focused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).help("清除搜索").accessibilityLabel("清除搜索")
            }
            Button("搜索", action: submit)
                .buttonStyle(.borderless)
                .disabled(term.isEmpty || model.isRestoringLibrary)
        }
        .searchSurface(focused: focused.wrappedValue)
        .background(SearchFieldEventRegion(editor: editor, onEvent: handleEvent, onCompositionChange: { composing = $0 }))
        .overlay(alignment: .topLeading) {
            if showingDropdown { dropdown.offset(y: 41) }
        }
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.vertical, 8)
        .onChange(of: focused.wrappedValue) { _, hasFocus in
            if !hasFocus {
                engaged = false
                editedDraft = nil
                composing = false
                selectedID = nil
            }
        }
        .onChange(of: model.searchFocusRequest) { _, _ in engage() }
        .onChange(of: model.query) { _, draft in
            if draft != editedDraft { editedDraft = nil }
            selectedID = nil
        }
        .onChange(of: model.browserID) { _, id in
            if id != clearBrowserID { dismiss() }
            clearBrowserID = nil
        }
        .onChange(of: model.showPlayer) { _, visible in if visible { dismiss() } }
        .onChange(of: model.playbackPanel) { _, panel in if panel != nil { dismiss() } }
        .task(id: request) { [request] in
            guard let request else { response = nil; return }
            do {
                let tracks = try await request.results { term in
                    guard !editor.hasMarkedText else { throw CancellationError() }
                    return try await model.api.search(term)
                }
                guard !editor.hasMarkedText else { return }
                response = PreviewResponse(request: request, tracks: tracks, failed: false)
            } catch {
                guard !(error is CancellationError), !Task.isCancelled, !editor.hasMarkedText else { return }
                response = PreviewResponse(request: request, tracks: [], failed: true)
            }
        }
    }

    private var dropdown: some View {
        VStack(alignment: .leading, spacing: 4) {
            if term.isEmpty {
                dropdownHeader("最近搜索", canClear: true)
                ScrollViewReader { proxy in
                    MusicScrollView {
                        VStack(spacing: 2) {
                            ForEach(model.searchHistory, id: \.self) { term in
                                let suggestion = SearchSuggestion.term(term)
                                HStack(spacing: 2) {
                                    row(suggestion) { Label(term, systemImage: "clock.arrow.circlepath") }
                                    Button { model.removeSearchHistory(term) } label: { ToolIcon(symbol: "xmark.circle") }
                                        .buttonStyle(.plain).accessibilityLabel("删除搜索记录 " + term)
                                }.id(suggestion.id)
                            }
                        }
                    }
                    .frame(height: CGFloat(min(6, model.searchHistory.count)) * 36)
                    .onChange(of: selectedID) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
            } else {
                if !model.searchSuggestions.isEmpty {
                    dropdownHeader("本地曲库", canDismiss: model.searchLocal || (remoteTracks.isEmpty && request == nil))
                    ForEach(model.searchSuggestions) { trackRow($0, local: true) }
                }
                if !model.searchLocal && (!remoteTracks.isEmpty || request != nil) {
                    dropdownHeader("B 站预览", canDismiss: true)
                    if request != nil && currentResponse == nil {
                        HStack(spacing: 7) {
                            ProgressView().controlSize(.small)
                            Text("正在查找视频…").foregroundStyle(.secondary)
                        }.font(.callout).padding(.horizontal, 8).padding(.vertical, 5)
                    } else if currentResponse?.failed == true {
                        Text("暂时无法预览，按回车搜索").font(.callout).foregroundStyle(.secondary).padding(8)
                    } else if remoteTracks.isEmpty {
                        Text("没有更多预览结果").font(.callout).foregroundStyle(.secondary).padding(8)
                    } else {
                        ForEach(remoteTracks) { trackRow($0, local: false) }
                    }
                }
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(colors.backdrop, in: RoundedRectangle(cornerRadius: 13))
        .overlay {
            RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.10)).allowsHitTesting(false)
        }
        .background(SearchFieldEventRegion(editor: editor))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("搜索建议")
    }

    private func dropdownHeader(_ title: String, canClear: Bool = false, canDismiss: Bool = true) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            if canClear { Button("清空") { model.clearSearchHistory() }.buttonStyle(.borderless) }
            if canDismiss {
                Button(action: dismiss) { ToolIcon(symbol: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("收起搜索建议")
            }
        }.padding(.leading, 8)
    }

    private func trackRow(_ track: Track, local: Bool) -> some View {
        row(.track(track, local: local)) {
            HStack(spacing: 8) {
                Artwork(url: track.coverURL, radius: 5, seed: track.id).frame(width: 30, height: 27)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.callout.weight(.medium)).lineLimit(1)
                    if !track.artist.isEmpty {
                        Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 5)
                Image(systemName: local ? "arrow.up.left" : "play.fill").font(.caption2).foregroundStyle(.secondary)
            }
        }.help((local ? "在本地曲库搜索 " : "播放 ") + track.title)
    }

    private func row<Label: View>(_ suggestion: SearchSuggestion, @ViewBuilder label: () -> Label) -> some View {
        let selected = selectedID == suggestion.id
        return Button { choose(suggestion) } label: {
            label()
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .background(selected ? colors.selection : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func handleEvent(_ event: NSEvent) -> Bool {
        // Key-up only refreshes input-method state. Its location is unrelated to the field.
        guard event.type != .keyUp else { return false }
        guard active else { return false }
        if event.type != .keyDown {
            if !editor.contains(event) { dismiss() }
            return false
        }
        guard !editor.hasMarkedText, !composing,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        switch event.keyCode {
        case 125, 126:
            guard showingDropdown, !suggestions.isEmpty else { return false }
            selectedID = SearchSuggestion.nextID(in: suggestions.map(\.id), selected: selectedID,
                                                 direction: event.keyCode == 125 ? 1 : -1)
        case 36, 76:
            guard showingDropdown, let suggestion = suggestions.first(where: { $0.id == selectedID }) else { return false }
            choose(suggestion)
        case 53:
            dismiss()
        default:
            return false
        }
        return true
    }

    private func choose(_ suggestion: SearchSuggestion) {
        switch suggestion {
        case .term(let term):
            model.query = term
            submit()
        case .track(let track, true):
            dismiss()
            model.query = track.title
            model.showPlayer = false
            if model.searchLocal { model.submitSearch() }
            else { model.selectSearchSource(local: true, restorePrevious: false) }
        case .track(let track, false):
            guard !model.isRestoringLibrary else { return }
            dismiss()
            let isListed = model.section == .search && model.displayedTracks.contains { $0.id == track.id }
            if isListed { model.play(track) }
            else { model.player.setQueue([track]) }
        }
    }

    private func submit() {
        guard !term.isEmpty, !editor.hasMarkedText, !model.isRestoringLibrary else { return }
        dismiss()
        model.showPlayer = false
        model.submitSearch()
    }

    private func engage() {
        engaged = true
        model.playbackPanel = nil
    }

    private func dismiss() {
        engaged = false
        editedDraft = nil
        focused.wrappedValue = false
        selectedID = nil
    }
}

// SwiftUI's focused field owns editing. Inspect the native field editor so input method
// composition keeps its own navigation/cancel keys and never dispatches preview queries.
@MainActor
private final class SearchFieldEditor {
    weak var bar: NSView?
    weak var dropdown: NSView?

    var hasMarkedText: Bool { (bar?.window?.firstResponder as? NSTextView)?.hasMarkedText() == true }

    func contains(_ event: NSEvent) -> Bool {
        [bar, dropdown].compactMap { $0 }.contains { view in
            view.window != nil && view.window === event.window &&
                view.bounds.contains(view.convert(event.locationInWindow, from: nil))
        }
    }
}

private struct SearchFieldEventRegion: NSViewRepresentable {
    let editor: SearchFieldEditor
    var onEvent: ((NSEvent) -> Bool)? = nil
    var onCompositionChange: ((Bool) -> Void)? = nil

    final class Region: NSView {
        var onEvent: ((NSEvent) -> Bool)?
        var onCompositionChange: ((Bool) -> Void)?
        private var monitor: Any?
        private var compositionScheduled = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard onEvent != nil, window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, event.window === window else { return event }
                if onEvent?(event) == true { return nil }
                checkComposition()
                return event
            }
            NotificationCenter.default.addObserver(self, selector: #selector(textDidChange),
                                                   name: NSText.didChangeNotification, object: nil)
        }

        @objc private func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView, editor === window?.firstResponder else { return }
            checkComposition()
        }

        private func checkComposition() {
            guard !compositionScheduled else { return }
            compositionScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                compositionScheduled = false
                onCompositionChange?((window?.firstResponder as? NSTextView)?.hasMarkedText() == true)
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            NotificationCenter.default.removeObserver(self)
        }
    }

    func makeNSView(context: Context) -> Region {
        let view = Region()
        view.onEvent = onEvent
        view.onCompositionChange = onCompositionChange
        if onEvent == nil { editor.dropdown = view }
        else { editor.bar = view }
        return view
    }

    func updateNSView(_ view: Region, context: Context) {
        view.onEvent = onEvent
        view.onCompositionChange = onCompositionChange
    }

    static func dismantleNSView(_ view: Region, coordinator: ()) { view.detach() }
}

enum SearchResultCategory: String, CaseIterable, Identifiable {
    case videos, artists, playlists

    var id: Self { self }
    var title: String {
        switch self {
        case .videos: "歌曲与视频"
        case .artists: "歌手与 UP 主"
        case .playlists: "本地歌单"
        }
    }
    var symbol: String {
        switch self {
        case .videos: "play.rectangle"
        case .artists: "person.2"
        case .playlists: "music.note.list"
        }
    }
}

struct SearchResultCategories {
    struct Key: Hashable {
        let account: Int64?
        let local: Bool
        let term: String
    }

    private struct Page {
        var category: SearchResultCategory = .videos
        var anchors: [SearchResultCategory: String] = [:]
    }

    private var pages: [Key: Page] = [:]
    private var recency: [Key] = []

    subscript(key: Key) -> SearchResultCategory {
        get { pages[key]?.category ?? .videos }
        set {
            var page = pages[key] ?? Page()
            page.category = newValue
            remember(page, for: key)
        }
    }

    subscript(anchor key: Key, category category: SearchResultCategory) -> String? {
        get { pages[key]?.anchors[category] }
        set {
            guard let newValue else { return }
            var page = pages[key] ?? Page()
            page.anchors[category] = newValue
            remember(page, for: key)
        }
    }

    private mutating func remember(_ page: Page, for key: Key) {
        pages[key] = page
        recency.removeAll { $0 == key }
        recency.append(key)
        if recency.count > 24 {
            let expired = recency.removeFirst()
            pages.removeValue(forKey: expired)
        }
    }
}

struct SearchArtistGroup: Identifiable {
    let id: String
    let artist: String
    var tracks: [Track]

    static func from(_ tracks: [Track], prioritizing query: String) -> [Self] {
        var groups: [Self] = []
        var offsets: [String: Int] = [:]
        for track in tracks {
            let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !artist.isEmpty else { continue }
            let key = artist.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            if let offset = offsets[key] { groups[offset].tracks.append(track) }
            else {
                offsets[key] = groups.count
                groups.append(Self(id: key, artist: artist, tracks: [track]))
            }
        }
        let matches = groups.filter { $0.artist.localizedStandardContains(query) }
        let others = groups.filter { !$0.artist.localizedStandardContains(query) }
        return matches + others
    }
}

enum SearchPlaylistMatches {
    static func inLibrary(_ playlists: [Playlist], query: String) -> [Playlist] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        return playlists.filter { playlist in
            guard playlist.kind == "local" else { return false }
            let metadata = playlist.title + " " + (playlist.summary ?? "")
            return words.allSatisfy { metadata.localizedStandardContains($0) }
        }
    }
}

struct SearchResultCategoryTabs: View {
    @Environment(\.playbackColors) private var colors
    @Binding var selection: SearchResultCategory

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SearchResultCategory.allCases) { category in
                let selected = category == selection
                Button { selection = category } label: {
                    Label(category.title, systemImage: category.symbol)
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? colors.accent : Color.secondary)
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(selected ? colors.selection : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("搜索结果类别")
    }
}

struct SearchResultCategoryContent: View {
    @Environment(\.playbackColors) private var colors
    let model: AppModel
    let category: SearchResultCategory
    @Binding var anchor: String?
    let openPlaylist: (Playlist) -> Void

    var body: some View {
        switch category {
        case .videos: EmptyView()
        case .artists: artistResults
        case .playlists: playlistResults
        }
    }

    private enum ArtistResult: Identifiable {
        case heading(SearchArtistGroup)
        case track(Track, index: Int)

        var id: String {
            switch self {
            case .heading(let group): "artist:" + group.id
            case .track(let track, _): "track:" + track.id
            }
        }
    }

    private var artistResults: some View {
        let groups = SearchArtistGroup.from(model.displayedTracks, prioritizing: model.submittedSearch)
        let rows: [ArtistResult] = groups.flatMap { group in
            [ArtistResult.heading(group)] + group.tracks.enumerated().map { .track($0.element, index: $0.offset + 1) }
        }
        return MusicScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                if groups.isEmpty && !model.busy && model.searchError == nil {
                    Text("已加载的歌曲没有歌手或 UP 主资料。").foregroundStyle(.secondary).padding(.vertical, 15)
                }
                ForEach(rows) { row in
                    switch row {
                    case .heading(let group):
                        Label(group.artist, systemImage: model.searchLocal ? "person.crop.circle" : "person.crop.rectangle")
                            .font(.headline)
                            .padding(.horizontal, 8)
                            .padding(.top, 12)
                            .padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                    case .track(let track, let index):
                        TrackRow(model: model, track: track, index: index)
                    }
                }
                if let error = model.searchError ?? model.paginationError {
                    retry(error)
                } else if model.hasMore {
                    Color.clear.frame(height: 1)
                        .accessibilityHidden(true)
                        .task(id: model.busy ? nil : model.page) {
                            if !Task.isCancelled { model.loadMore() }
                        }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 20)
            .padding(.bottom, 15)
        }
        .scrollPosition(id: $anchor, anchor: .top)
    }

    private func retry(_ error: String) -> some View {
        HStack {
            Text(error).foregroundStyle(.secondary)
            Button("重试") {
                if model.paginationError != nil { model.loadMore() }
                else { model.loadSection() }
            }.buttonStyle(.borderless)
        }.padding(.vertical, 8)
    }

    @ViewBuilder private var playlistResults: some View {
        let playlists = SearchPlaylistMatches.inLibrary(model.localPlaylists, query: model.submittedSearch)
        if playlists.isEmpty {
            VStack {
                ContentUnavailableView("没有匹配的本地歌单", systemImage: "music.note.list")
                if let error = model.searchError ?? model.paginationError { retry(error) }
            }
        } else {
            MusicScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135, maximum: 195), spacing: 14)],
                          alignment: .leading, spacing: 14) {
                    ForEach(playlists) { playlist in
                        Button { openPlaylist(playlist) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                PlaylistMosaic(model: model, playlist: playlist)
                                    .aspectRatio(1, contentMode: .fit)
                                Text(playlist.title).font(.headline).lineLimit(2)
                                Text("\(playlist.count) 首歌曲").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(colors.surface, in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(playlist.title)
                        .id(playlist.id)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
                .padding(.bottom, 15)
            }
            .scrollPosition(id: $anchor, anchor: .top)
        }
    }
}

struct SearchMatchBadge: View {
    @Environment(\.playbackColors) private var colors
    let score: Double

    init(score: Double) {
        self.score = score.isFinite ? min(1, max(0, score)) : 0
    }

    init(song: ExternalSong, track: Track) {
        self.init(score: Matching.score(song, track))
    }

    var body: some View {
        let emphasis = score >= 0.72 ? colors.accent : Color.secondary
        Text("匹配 \(Int((score * 100).rounded())) 分")
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(emphasis)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(emphasis.opacity(0.12), in: Capsule())
            .fixedSize()
            .help("根据歌名、歌手、时长和版本计算的匹配评分")
    }
}
