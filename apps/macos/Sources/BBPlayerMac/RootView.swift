import AppKit
import BBPlayerCore
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openWindow) private var openWindow
    @FocusState private var searchFocused: Bool
    @FocusState private var panelFocus: PlaybackPanel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var colors: PlaybackColors { PlaybackColors(hue: model.playbackHue, dark: scheme == .dark) }
    @State private var sidebarVisible = true
    @AppStorage("sidebar-library-expanded") private var libraryExpanded = true
    @AppStorage("sidebar-playlists-expanded") private var playlistsExpanded = true
    @AppStorage("sidebar-bilibili-expanded") private var bilibiliExpanded = true
    @State private var collapsedCoverID: String?
    @State private var summary = ""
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
                    .background(colors.backdrop)
                }
                PlaybackBar(model: model, panel: model.playbackPanel,
                            centerWidth: min(600, geometry.size.width * 0.45), inlinePanel: inlinePanel, panelFocus: $panelFocus,
                            toggle: togglePanel, close: closePanel, panelContent: playbackPanel)
                if let deleted = model.deletedPlaylist {
                    HStack {
                        Text("已删除「\(deleted.title)」").lineLimit(1)
                        Spacer()
                        Button("撤销删除") { model.undoPlaylistDeletion() }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 7)
                    .background(colors.surface)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if let notice = model.notice {
                Text(notice).lineLimit(3).padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .padding(14).allowsHitTesting(false)
                    .task(id: notice) {
                        do { try await Task.sleep(for: .seconds(3)); model.notice = nil } catch {}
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
        .background(colors.backdrop)
        .task(id: model.player.currentTrack?.coverURL) {
            var next = PlaybackColors().hue
            if let url = model.player.currentTrack?.coverURL,
               let value = try? await ArtworkLoader.shared.hue(for: url) { next = value }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.38)) { model.playbackHue = next }
        }
        .preferredColorScheme(model.appearanceScheme)
        .sheet(isPresented: $model.showLogin) { LoginView(model: model) }
        .sheet(isPresented: $model.showImport) { ImportView(model: model) }
        .sheet(isPresented: $model.showNewPlaylist, onDismiss: { renaming = nil; summary = "" }) {
            VStack(alignment: .leading, spacing: 16) {
                Text(renaming == nil ? "新建歌单" : "编辑歌单").font(.title2.bold())
                TextField("歌单名称", text: $newTitle).textFieldStyle(.plain).searchSurface(focused: false).onSubmit(savePlaylist)
                TextField("歌单简介（选填）", text: $summary, axis: .vertical)
                    .lineLimit(3...6).textFieldStyle(.plain).padding(.vertical, 9).searchSurface(focused: false)
                HStack {
                    Button("取消", role: .cancel) { model.showNewPlaylist = false }
                    Spacer()
                    Button(renaming == nil ? "创建" : "保存", action: savePlaylist)
                        .buttonStyle(MDButtonStyle(prominent: true))
                        .keyboardShortcut(.defaultAction).disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(24).frame(width: 380).background(colors.backdrop).buttonStyle(MDButtonStyle())
        }
        .environment(\.playbackColors, colors)
        .tint(colors.accent)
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
            if model.section == .home && model.displayedTracks.isEmpty { model.loadSection() }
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
            MusicScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    navigation(.home)
                    sidebarHeading("曲库", expanded: $libraryExpanded)
                    if libraryExpanded {
                        ForEach([LibrarySection.playlists, .localFiles, .downloads, .history]) { navigation($0) }
                    }
                    if !model.libraryPlaylists.isEmpty {
                        sidebarHeading("我的歌单", expanded: $playlistsExpanded)
                        if playlistsExpanded {
                            ForEach(model.libraryPlaylists) { playlist in
                                sidebarButton(playlist.title, symbol: playlist.kind == "downloads" ? "arrow.down.circle.fill" : "music.note.list", selected: model.openedPlaylist?.id == playlist.id) {
                                    openLocalPlaylist(playlist)
                                }
                                .contextMenu { if playlist.kind == "local" { playlistActions(playlist) } }
                            }
                        }
                    }
                    sidebarHeading("B 站", expanded: $bilibiliExpanded)
                    if bilibiliExpanded {
                        ForEach([LibrarySection.favorites, .collections, .following, .watchLater, .multipart]) { navigation($0) }
                    }
                }.padding(10)
            }
            Divider()
            Menu {
                Button(model.accountActionTitle) { model.showLogin = true }
                Button("听歌统计") { navigate(.profile) }
                SettingsLink { Label("设置", systemImage: "gearshape") }
            } label: {
                Label(model.accountTitle, systemImage: "person.crop.circle")
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .padding(10)
        }.background(colors.surface)
    }

    private func navigation(_ section: LibrarySection) -> some View {
        sidebarButton(section.title, symbol: section.symbol,
                      selected: model.section == section && model.openedPlaylist == nil && !model.showPlayer) {
            navigate(section)
        }
    }

    private func sidebarHeading(_ title: String, expanded: Binding<Bool>) -> some View {
        Button {
            expanded.wrappedValue.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(title)
                Spacer(minLength: 0)
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 12)
                    .accessibilityHidden(true)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(scheme == .dark ? Color.white.opacity(0.7) : Color.black.opacity(0.68))
            .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 3)
            .contentShape(.interaction, Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(expanded.wrappedValue ? "已展开" : "已收起")
    }

    private func sidebarButton(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18)
                    .foregroundStyle(selected ? colors.accent : .secondary)
                Text(title).lineLimit(1).fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(scheme == .dark ? Color.white.opacity(0.9) : Color.black.opacity(0.88))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(selected ? colors.selection : .clear, in: RoundedRectangle(cornerRadius: 6))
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
        .searchSurface(focused: searchFocused)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    private var browser: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task {
                        guard let anchor = model.returnAnchor else { return }
                        await Task.yield()
                        if !Task.isCancelled { proxy.scrollTo(anchor) }
                    }
            }.id(model.browserID)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let previous = model.backTitle {
                    Button { model.goBack() } label: { ToolIcon(symbol: "chevron.left") }
                        .help("返回「\(previous)」").accessibilityLabel("返回到" + previous)
                        .keyboardShortcut("[", modifiers: .command)
                }
                if let playlist = model.displayedPlaylist {
                    let collapsed = collapsedCoverID == playlist.id && !model.displayedTracks.isEmpty
                    HStack(spacing: 8) {
                        if collapsed {
                            Artwork(url: playlist.coverURL ?? model.displayedTracks.first?.coverURL, radius: 6)
                                .frame(width: 32, height: 32)
                        }
                        Text(collapsed ? playlist.title : model.section.title)
                            .font(.headline).lineLimit(1).help(playlist.title)
                    }.frame(height: 32)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: collapsed)
                } else {
                    Text(model.expandedVideo.map { "分 P · " + $0.title } ?? model.followedUploader?.name ?? model.section.title)
                        .font(.system(size: 25, weight: .semibold)).lineLimit(1)
                }
                Spacer()
                if model.busy { ProgressView().controlSize(.small).accessibilityLabel("正在加载") }
                if let playlist = model.displayedPlaylist {
                    let local = playlist.kind == "local"
                    let filtered = (local || model.showingDownloads) && !model.playlistQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    let whole = local || model.showingDownloads || playlist.kind == "favorite"
                    Button {
                        model.playCollection()
                    } label: {
                        Label(filtered ? "播放筛选结果" : (whole ? "播放全部" : "播放已加载"), systemImage: "play.fill")
                    }.buttonStyle(MDButtonStyle(prominent: true)).disabled(model.displayedTracks.isEmpty || model.busy)
                    ActionMenu(title: "歌单操作") {
                        Group {
                            Button(filtered ? "筛选结果加入队列" : (whole ? "全部加入队列" : "已加载歌曲加入队列")) { model.enqueueCollection() }
                            if !model.showingDownloads { Button(playlist.kind == "favorite" ? "下载整个收藏夹" : (filtered ? "下载筛选结果" : (local ? "下载全部离线音频" : "下载已加载歌曲"))) { model.downloadCollection() } }
                            if model.canContinueParts { Button("续播分 P") { model.continueParts() } }
                        }.disabled(model.displayedTracks.isEmpty || model.busy)
                        if model.showingDownloads {
                            Button("管理下载") { navigate(.downloads) }
                        } else { Button("刷新") { model.loadSection() } }
                        if local { Divider(); playlistActions(playlist) }
                    }
                } else if model.section == .playlists || model.section == .home {
                    Button { model.showImport = true } label: { Label("导入歌单", systemImage: "square.and.arrow.down") }
                    Button { newTitle = ""; renaming = nil; model.showNewPlaylist = true } label: {
                        ToolIcon(symbol: "plus")
                    }.help("新建歌单").accessibilityLabel("新建歌单")
                } else if model.section != .search {
                    Button {
                        if model.section == .localFiles { model.localFilesRevision += 1 }
                        else { model.loadSection() }
                    } label: { ToolIcon(symbol: "arrow.clockwise") }
                        .help("刷新").accessibilityLabel("刷新")
                }
            }.buttonStyle(.borderless)
            if model.section == .search {
                HStack(spacing: 4) {
                    ForEach([false, true], id: \.self) { local in
                        let selected = model.searchLocal == local
                        Button { model.selectSearchSource(local: local) } label: {
                            Label(local ? "本地" : "B 站", systemImage: local ? "music.note.list" : "play.rectangle")
                                .font(.callout.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? colors.accent : Color.secondary)
                                .frame(width: 84, height: 30)
                                .background(selected ? colors.selection : .clear, in: Capsule())
                                .contentShape(Capsule())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    if !model.submittedSearch.isEmpty {
                        Text("「\(model.submittedSearch)」").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.accessibilityElement(children: .contain).accessibilityLabel("搜索来源")
            }
            if model.openedPlaylist?.kind == "local" || model.showingDownloads {
                HStack {
                    MusicSearchField(placeholder: "筛选歌名或歌手", text: Binding(
                        get: { model.playlistQuery },
                        set: { model.playlistQuery = $0; model.loadSection() }
                    )).frame(maxWidth: 360)
                    Spacer(minLength: 0)
                    Menu {
                        Picker("显示顺序", selection: Binding(get: { model.playlistSort }, set: model.setPlaylistSort)) {
                            ForEach(PlaylistSortOrder.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.pickerStyle(.inline)
                    } label: {
                        Label(model.playlistSort.label, systemImage: "arrow.up.arrow.down")
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(colors.surface, in: Capsule())
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("显示顺序")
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
            if model.section == .search, let error = model.searchError, model.displayedTracks.isEmpty {
                ContentUnavailableView {
                    Label("搜索失败", systemImage: "exclamationmark.circle")
                } description: { Text(error) }
                actions: { Button("重试") { model.loadSection() } }
            } else if model.section == .playlists && model.openedPlaylist == nil {
                if model.libraryPlaylists.isEmpty {
                    ContentUnavailableView("还没有歌单", systemImage: "music.note.list", description: Text("新建歌单或导入已有歌单。"))
                } else {
                    MusicScrollView { playlistGrid(model.libraryPlaylists).padding(20) }
                }
            } else if !model.playlists.isEmpty && model.openedPlaylist == nil {
                MusicScrollView { playlistGrid(model.playlists).padding(20); moreButton }
            } else if !model.following.isEmpty {
                followingList
            } else if model.busy && model.openedPlaylist?.kind == "favorite" {
                ProgressView("正在读取整个收藏夹…")
            } else if model.displayedTracks.isEmpty && !model.busy {
                if let playlist = model.displayedPlaylist { PlaylistCover(playlist: playlist) }
                emptyContent
            } else {
                tracks
            }
        }
    }

    private var home: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 780
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 26))
                              : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
            MusicScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let current = model.player.currentTrack {
                        Button { model.showPlayer = true } label: {
                            HStack(spacing: 16) {
                                Artwork(url: current.coverURL).frame(width: 78, height: 78)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(model.player.isPlaying ? "正在播放" : "播放详情")
                                        .font(.caption.bold()).foregroundStyle(colors.accent)
                                    Text(current.title).font(.title3.bold()).lineLimit(1)
                                    Text(current.artist).lineLimit(1).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }.padding(14).background(colors.surface, in: RoundedRectangle(cornerRadius: 18))
                        }.buttonStyle(.plain)
                    }
                    if model.libraryPlaylists.isEmpty && model.displayedTracks.isEmpty {
                        ContentUnavailableView {
                            Label("开始听歌", systemImage: "music.note")
                        } description: { Text("找一首歌，或把收藏带到这里。") }
                        actions: {
                            Button("搜索歌曲") { searchFocused = true }
                            Button("导入歌单") { model.showImport = true }
                            Button("添加本地音乐") { model.chooseLocalAudio() }
                        }
                    }
                    layout {
                        if !model.displayedTracks.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("最近播放").font(.title3.bold())
                                    Spacer()
                                    Button("查看历史") { navigate(.history) }.buttonStyle(.borderless)
                                }
                                ForEach(Array(model.displayedTracks.enumerated()), id: \.element.id) { index, track in
                                    TrackRow(model: model, track: track, index: index + 1)
                                }
                            }.frame(maxWidth: .infinity)
                        }
                        if !model.libraryPlaylists.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("我的歌单").font(.title3.bold())
                                playlistGrid(model.libraryPlaylists)
                            }.frame(maxWidth: .infinity)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
        }
    }

    private func playlistGrid(_ playlists: [Playlist]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 200), spacing: 16)], alignment: .leading, spacing: 18) {
            ForEach(playlists) { playlist in
                Button {
                    if playlist.kind == "local" || playlist.kind == "downloads" { openLocalPlaylist(playlist) }
                    else { model.open(playlist) }
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        Artwork(url: playlist.coverURL).aspectRatio(1, contentMode: .fit)
                        Text(playlist.title).font(.headline).lineLimit(2)
                        Text("\(playlist.count) 首歌曲").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).id(playlist.id)
                .contextMenu { if playlist.kind == "local" { playlistActions(playlist) } }
            }
        }
    }

    private var followingList: some View {
        MusicScrollView {
            LazyVStack(alignment: .leading) {
                ForEach(model.following) { person in
                    Button { model.openFollowing(person) } label: {
                        HStack(spacing: 10) {
                            Artwork(url: person.avatar, radius: 17).frame(width: 34, height: 34)
                            Text(person.name); Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).id(String(person.id))
                }
                moreButton
            }.padding(20)
        }
    }

    private var tracks: some View {
        VStack(spacing: 0) {
            if model.openedPlaylist == nil {
                HStack {
                    Button("播放已加载") { model.playCollection() }
                    if model.canContinueParts { Button("续播分 P") { model.continueParts() } }
                    ActionMenu(title: "列表操作") {
                        Button("已加载歌曲加入队列") { model.enqueueCollection() }
                        Button("下载已加载歌曲") { model.downloadCollection() }
                    }
                    Spacer()
                }.buttonStyle(.borderless).padding(.horizontal, 20).padding(.bottom, 9)
                    .disabled(model.displayedTracks.isEmpty || model.busy)
            }
            SelectableTrackList(model: model, tracks: model.displayedTracks, selectionScope: selectionScope, play: model.play,
                                playlist: model.displayedPlaylist, onCoverVisible: { [id = model.openedPlaylist?.id] visible in
                if model.openedPlaylist?.id == id { collapsedCoverID = visible ? nil : id }
            }, onEnd: {
                if model.section == .search && model.searchError == nil { model.loadMore() }
            })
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
        } else if model.showingDownloads && model.downloads.completedTracks.isEmpty {
            title = "还没有已下载的歌曲"
            message = "下载完成的歌曲会自动显示在这里。"
        } else if model.openedPlaylist?.kind == "local" || model.showingDownloads, !model.playlistQuery.isEmpty {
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
                Button { model.goBack() } label: { Label("返回浏览", systemImage: "chevron.left") }
                    .keyboardShortcut("[", modifiers: .command)
                    .buttonStyle(.borderless)
                Spacer()
                DanmakuControls().fixedSize()
            }
            .overlay { Text("正在播放").font(.headline) }
            .padding(.horizontal, 20).padding(.vertical, 6)
            PlayerView(model: model)
        }
    }

    @ViewBuilder private func playbackPanel(_ item: PlaybackPanel) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(item.title).font(.headline)
                Spacer()
                Button { closePanel(item) } label: { ToolIcon(symbol: "xmark") }
                    .buttonStyle(.borderless).help("关闭\(item.title)").accessibilityLabel("关闭\(item.title)")
            }.padding(12)
            Divider()
            switch item {
            case .queue: QueueView(model: model)
            case .lyrics: LyricsPanel(model: model)
            }
        }.background(colors.backdrop).onExitCommand { closePanel(item) }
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
        if model.section != section || model.openedPlaylist != nil || model.followedUploader != nil || model.expandedVideo != nil {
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
        Button("编辑歌单") { summary = playlist.summary ?? ""; renaming = playlist; newTitle = playlist.title; model.showNewPlaylist = true }
        Button("删除歌单", role: .destructive) { deleting = playlist }
    }

    private func savePlaylist() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let detail = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if let renaming { model.renamePlaylist(renaming, title: title, summary: detail) }
        else { model.createPlaylist(title, summary: detail) }
        renaming = nil
        model.showNewPlaylist = false
    }
}
