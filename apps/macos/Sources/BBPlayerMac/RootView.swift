import AppKit
import BBPlayerCore
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openWindow) private var openWindow
    @FocusState private var searchFocused: Bool
    @FocusState private var panelFocus: PlaybackPanel?
    @State private var sidebarVisible = true
    @State private var newTitle = ""
    @State private var renaming: Playlist?
    @State private var deleting: Playlist?

    var body: some View {
        GeometryReader { geometry in
            let inlinePanel = geometry.size.width >= 1100
            VStack(spacing: 0) {
                HSplitView {
                    if sidebarVisible {
                        sidebar.frame(minWidth: 174, idealWidth: 204, maxWidth: 270)
                    }
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            searchBar
                            Divider()
                            ZStack {
                                browser
                                    .opacity(model.showPlayer ? 0 : 1)
                                    .allowsHitTesting(!model.showPlayer)
                                    .disabled(model.showPlayer)
                                    .accessibilityHidden(model.showPlayer)
                                if model.showPlayer { nowPlaying }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        if inlinePanel, let panel = model.playbackPanel {
                            Divider()
                            playbackPanel(panel).frame(width: 300)
                        }
                    }
                    .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
                    .background(MD.background(scheme))
                }
                Divider()
                PlaybackBar(model: model, panel: model.playbackPanel, inlinePanel: inlinePanel, panelFocus: $panelFocus,
                            toggle: togglePanel, close: closePanel, panelContent: playbackPanel)
                if let deleted = model.deletedPlaylist {
                    HStack {
                        Text("已删除「\(deleted.title)」").lineLimit(1)
                        Spacer()
                        Button("撤销删除") { model.undoPlaylistDeletion() }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 7)
                    .background(MD.surface(scheme))
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { sidebarVisible.toggle() } label: {
                    Image(systemName: "sidebar.left")
                }
                .help(sidebarVisible ? "隐藏侧栏" : "显示侧栏")
                .accessibilityLabel(sidebarVisible ? "隐藏侧栏" : "显示侧栏")
            }
        }
        .disabled(model.isRestoringLibrary)
        .tint(MD.controlAccent(scheme))
        .preferredColorScheme(model.appearanceScheme)
        .sheet(isPresented: $model.showLogin) { LoginView(model: model) }
        .sheet(isPresented: $model.showImport) { ImportView(model: model) }
        .sheet(isPresented: $model.showNewPlaylist, onDismiss: { renaming = nil }) {
            VStack(alignment: .leading, spacing: 16) {
                Text(renaming == nil ? "新建歌单" : "重命名歌单").font(.title2.bold())
                TextField("歌单名称", text: $newTitle).onSubmit(savePlaylist)
                HStack {
                    Button("取消", role: .cancel) { model.showNewPlaylist = false }
                    Spacer()
                    Button(renaming == nil ? "创建" : "保存", action: savePlaylist)
                        .keyboardShortcut(.defaultAction).disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(24).frame(width: 380)
        }
        .alert("删除歌单？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { playlist in
            Button("取消", role: .cancel) { deleting = nil }
            Button("删除歌单", role: .destructive) { deleting = nil; model.deletePlaylist(playlist) }
        } message: { playlist in
            Text("将删除「\(playlist.title)」及其歌曲列表。可撤销最近一次删除，已下载的音频会保留。")
        }
        .alert("BBPlayer", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("好") { model.message = nil }
        } message: { Text(model.message ?? "") }
        .onAppear {
            let action = openWindow
            model.reopenWindow = { action(id: "main") }
            if model.section == .home && model.tracks.isEmpty { model.loadSection() }
        }
        .onChange(of: model.searchFocusRequest) { _, _ in searchFocused = true }
        .onChange(of: model.player.currentTrack?.id) { _, _ in
            if model.section == .home { model.loadSection() }
        }
        .onChange(of: model.showPlayer) { _, visible in
            if visible && model.playbackPanel == .lyrics { model.playbackPanel = nil }
            model.updateVisibility()
        }
        .onChange(of: model.player.preferences.floatingLyrics) { _, _ in model.updateVisibility() }
        .onChange(of: model.player.preferences.floatingLocked) { _, _ in model.updateVisibility() }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    navigation(.home)
                    sidebarHeading("曲库")
                    ForEach([LibrarySection.playlists, .localFiles, .downloads, .history]) { navigation($0) }
                    if !model.localPlaylists.isEmpty {
                        sidebarHeading("我的歌单")
                        ForEach(model.localPlaylists) { playlist in
                            sidebarButton(playlist.title, symbol: "music.note.list", selected: model.openedPlaylist?.id == playlist.id) {
                                openLocalPlaylist(playlist)
                            }
                            .contextMenu { playlistActions(playlist) }
                        }
                    }
                    sidebarHeading("B 站")
                    ForEach([LibrarySection.favorites, .collections, .following, .watchLater, .multipart]) { navigation($0) }
                }.padding(10)
            }
            Divider()
            Menu {
                Button(model.profile == nil ? "登录 Bilibili" : "管理 Bilibili 账号") { model.showLogin = true }
                Button("听歌统计") { navigate(.profile) }
                SettingsLink { Label("设置", systemImage: "gearshape") }
            } label: {
                Label(model.profile?.name ?? "Bilibili 账号", systemImage: "person.crop.circle")
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .padding(10)
        }.background(MD.surface(scheme))
    }

    private func navigation(_ section: LibrarySection) -> some View {
        sidebarButton(section.title, symbol: section.symbol,
                      selected: model.section == section && model.openedPlaylist == nil && !model.showPlayer) {
            navigate(section)
        }
    }

    private func sidebarHeading(_ title: String) -> some View {
        Text(title).font(.caption.weight(.medium))
            .foregroundStyle(scheme == .dark ? Color.white.opacity(0.7) : Color.black.opacity(0.68))
            .padding(.leading, 10).padding(.top, 12).padding(.bottom, 3)
            .accessibilityAddTraits(.isHeader)
    }

    private func sidebarButton(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18)
                    .foregroundStyle(selected ? MD.controlAccent(scheme) : .secondary)
                Text(title).lineLimit(1).fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(scheme == .dark ? Color.white.opacity(0.9) : Color.black.opacity(0.88))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(selected ? MD.container(scheme) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(.interaction, Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(model.searchLocal ? "搜索本地曲库" : "搜索歌曲、BV 号或 B 站链接", text: $model.query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit(submitSearch)
            if !model.query.isEmpty {
                Button {
                    model.clearSearch()
                    searchFocused = true
                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain).help("清除搜索").accessibilityLabel("清除搜索")
            }
            Button("搜索", action: submitSearch)
                .buttonStyle(.borderless)
                .disabled(model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(MD.surface(scheme), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    private var browser: some View {
        VStack(spacing: 0) {
            header
            content
                .id(BrowserRoute(section: model.section, playlistID: model.openedPlaylist?.id, uploaderID: model.followedUploader?.id))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if model.openedPlaylist != nil || model.followedUploader != nil {
                    Button { model.navigate(model.section) } label: { Image(systemName: "chevron.left") }
                        .help("返回").accessibilityLabel("返回")
                }
                Text(model.openedPlaylist?.title ?? model.followedUploader?.name ?? model.section.title)
                    .font(.system(size: 25, weight: .semibold)).lineLimit(1)
                Spacer()
                if model.busy { ProgressView().controlSize(.small).accessibilityLabel("正在加载") }
                if model.section == .playlists || model.section == .home {
                    Button { model.showImport = true } label: { Label("导入歌单", systemImage: "square.and.arrow.down") }
                    Button { newTitle = ""; renaming = nil; model.showNewPlaylist = true } label: {
                        Image(systemName: "plus")
                    }.help("新建歌单").accessibilityLabel("新建歌单")
                } else if model.section != .search {
                    Button { model.loadSection() } label: { Image(systemName: "arrow.clockwise") }
                        .help("刷新").accessibilityLabel("刷新")
                }
            }.buttonStyle(.borderless)
            if model.section == .search {
                Picker("搜索来源", selection: Binding(get: { model.searchLocal }, set: { model.selectSearchSource(local: $0) })) {
                    Text("B 站").tag(false)
                    Text("本地").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 164)
                if !model.submittedSearch.isEmpty {
                    Text("搜索「\(model.submittedSearch)」").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if model.openedPlaylist?.kind == "local" {
                HStack {
                    TextField("在此歌单中搜索歌名或歌手", text: $model.playlistQuery)
                        .onChange(of: model.playlistQuery) { _, _ in model.loadSection() }
                    Picker("显示顺序", selection: Binding(get: { model.playlistSort }, set: model.setPlaylistSort)) {
                        ForEach(PlaylistSortOrder.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.fixedSize()
                }
            }
        }.padding(.horizontal, 20).padding(.vertical, 14)
    }

    @ViewBuilder private var content: some View {
        switch model.section {
        case .home: home
        case .downloads: DownloadsView(model: model)
        case .localFiles: LocalMusicView(model: model)
        case .history, .profile: HistoryView(model: model)
        default:
            if model.section == .search, let error = model.searchError, model.tracks.isEmpty {
                ContentUnavailableView {
                    Label("搜索失败", systemImage: "exclamationmark.circle")
                } description: { Text(error) }
                actions: { Button("重试") { model.loadSection() } }
            } else if model.section == .playlists && model.openedPlaylist == nil {
                if model.localPlaylists.isEmpty {
                    ContentUnavailableView("还没有歌单", systemImage: "music.note.list", description: Text("新建歌单或导入已有歌单。"))
                } else {
                    ScrollView { playlistGrid(model.localPlaylists).padding(20) }
                }
            } else if !model.playlists.isEmpty && model.openedPlaylist == nil {
                ScrollView { playlistGrid(model.playlists).padding(20); moreButton }
            } else if !model.following.isEmpty {
                followingList
            } else if model.tracks.isEmpty && !model.busy {
                emptyContent
            } else {
                tracks
            }
        }
    }

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if model.localPlaylists.isEmpty && model.tracks.isEmpty {
                    ContentUnavailableView {
                        Label("开始听歌", systemImage: "music.note")
                    } description: { Text("找一首歌，或把收藏带到这里。") }
                    actions: {
                        Button("搜索歌曲") { searchFocused = true }
                        Button("导入歌单") { model.showImport = true }
                        Button("添加本地音乐") { model.chooseLocalAudio() }
                    }
                }
                if !model.tracks.isEmpty {
                    HStack { Text("最近播放").font(.title3.weight(.semibold)); Spacer(); Button("查看历史") { navigate(.history) } }
                    ForEach(Array(model.tracks.enumerated()), id: \.element.id) { index, track in
                        TrackRow(model: model, track: track, index: index + 1)
                    }
                }
                if !model.localPlaylists.isEmpty {
                    Text("我的歌单").font(.title3.weight(.semibold))
                    playlistGrid(model.localPlaylists)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
    }

    private func playlistGrid(_ playlists: [Playlist]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 200), spacing: 16)], alignment: .leading, spacing: 18) {
            ForEach(playlists) { playlist in
                Button {
                    if playlist.kind == "local" { openLocalPlaylist(playlist) }
                    else { model.open(playlist) }
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        Artwork(url: playlist.coverURL).aspectRatio(1, contentMode: .fit)
                        Text(playlist.title).font(.headline).lineLimit(2)
                        Text("\(playlist.count) 首歌曲").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { if playlist.kind == "local" { playlistActions(playlist) } }
            }
        }
    }

    private var followingList: some View {
        ScrollView {
            LazyVStack(alignment: .leading) {
                ForEach(model.following) { person in
                    Button { model.openFollowing(person) } label: {
                        HStack(spacing: 10) {
                            Artwork(url: person.avatar, radius: 17).frame(width: 34, height: 34)
                            Text(person.name); Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                moreButton
            }.padding(20)
        }
    }

    private var tracks: some View {
        VStack(spacing: 0) {
            HStack {
                let local = model.openedPlaylist?.kind == "local"
                let filtered = local && !model.playlistQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(local ? (filtered ? "播放筛选结果" : "播放全部") : "播放已加载") { model.playCollection() }
                if model.canContinueParts {
                    Button("续播分 P") { model.continueParts() }
                }
                Menu("更多") {
                    Button(local ? (filtered ? "筛选结果加入队列" : "全部加入队列") : "已加载歌曲加入队列") { model.enqueueCollection() }
                    Button(local ? (filtered ? "下载筛选结果" : "下载全部离线音频") : "下载已加载歌曲") { model.downloadCollection() }
                }
                Spacer()
            }.buttonStyle(.borderless).padding(.horizontal, 20).padding(.bottom, 9)
                .disabled(model.tracks.isEmpty || model.busy)
            SelectableTrackList(model: model, tracks: model.tracks, selectionScope: selectionScope, play: model.play)
            if model.section == .search, let error = model.searchError {
                HStack { Text(error).font(.caption); Spacer() }.padding(.horizontal, 20).padding(.top, 8)
            }
            moreButton
        }
    }

    private var selectionScope: String {
        model.section == .search ? "\(model.searchLocal)|\(model.submittedSearch)" : "\(model.playlistQuery)|\(model.playlistSort)"
    }

    @ViewBuilder private var moreButton: some View {
        if model.hasMore {
            Button(model.busy ? "加载中…" : "加载更多") { model.loadMore() }
                .disabled(model.busy).padding(10)
        }
    }

    private var emptyContent: some View {
        let title: String
        let message: String
        if model.section == .search {
            title = model.submittedSearch.isEmpty ? "搜索歌曲" : "没有找到歌曲"
            message = model.submittedSearch.isEmpty ? "输入歌曲、歌手或粘贴 B 站链接，按回车搜索。" : "试试其他关键词，或切换搜索来源。"
        } else if model.openedPlaylist?.kind == "local", !model.playlistQuery.isEmpty {
            title = "歌单里没有匹配的歌曲"
            message = "修改关键词，或清除筛选。"
        } else {
            title = "这里暂时没有内容"
            message = model.section == .multipart ? "在 B 站歌曲菜单中选择「展开分 P」。" : "内容载入后会显示在这里。"
        }
        return ContentUnavailableView(title, systemImage: model.section.symbol, description: Text(message))
    }

    private var nowPlaying: some View {
        VStack(spacing: 0) {
            HStack {
                Button { model.showPlayer = false } label: { Label("返回浏览", systemImage: "chevron.left") }
                    .buttonStyle(.borderless)
                Spacer()
                Text("正在播放").font(.headline)
                Spacer()
            }.padding(.horizontal, 20).padding(.vertical, 10)
            PlayerView(model: model)
        }
    }

    @ViewBuilder private func playbackPanel(_ item: PlaybackPanel) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(item.title).font(.headline)
                Spacer()
                Button { closePanel(item) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help("关闭\(item.title)").accessibilityLabel("关闭\(item.title)")
            }.padding(12)
            Divider()
            switch item {
            case .queue: QueueView(model: model)
            case .lyrics: LyricsPanel(model: model)
            }
        }.background(MD.background(scheme)).onExitCommand { closePanel(item) }
    }

    private func togglePanel(_ item: PlaybackPanel) {
        if model.playbackPanel == item { closePanel(item) }
        else { model.playbackPanel = item }
    }

    private func closePanel(_ item: PlaybackPanel) {
        guard model.playbackPanel == item else { return }
        model.playbackPanel = nil
        panelFocus = item
    }

    private func navigate(_ section: LibrarySection) {
        model.showPlayer = false
        if model.section != section || model.openedPlaylist != nil || model.followedUploader != nil {
            model.navigate(section)
        }
    }

    private func openLocalPlaylist(_ playlist: Playlist) {
        model.showPlayer = false
        model.openLocalPlaylist(playlist)
    }

    private func submitSearch() {
        model.showPlayer = false
        model.submitSearch()
    }

    @ViewBuilder private func playlistActions(_ playlist: Playlist) -> some View {
        Button("重命名") { renaming = playlist; newTitle = playlist.title; model.showNewPlaylist = true }
        Button("删除歌单", role: .destructive) { deleting = playlist }
    }

    private func savePlaylist() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if let renaming { model.renamePlaylist(renaming, title: title) }
        else { model.createPlaylist(title) }
        renaming = nil
        model.showNewPlaylist = false
    }
}

private struct BrowserRoute: Hashable {
    let section: LibrarySection
    let playlistID: String?
    let uploaderID: Int64?
}
