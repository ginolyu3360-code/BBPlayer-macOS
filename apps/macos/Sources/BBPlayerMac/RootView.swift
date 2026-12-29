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
    @AppStorage("accent-hue") private var accentHue = -1.0
    @AppStorage("artwork-surface") private var tinted = true
    @Environment(\.colorSchemeContrast) private var contrast
    private var colors: PlaybackColors {
        PlaybackColors(hue: accentHue < 0 ? model.playbackHue : accentHue, dark: scheme == .dark,
                       tinted: tinted && contrast == .standard && model.player.currentTrack?.coverURL != nil)
    }
    @State private var sidebarVisible: Bool
    @Environment(\.openSettings) private var openSettings
    @State private var showingCommands = false
    @State private var optionsOpen = false
    @State private var wallOpen = false
    @State private var galleryOpen = false
    @State private var practiceOpen = false
    @State private var pendingCommand: QuickAction.Target?
    @State private var organizing = false
    @AppStorage(HomeLayout.key) private var homeLayoutData = Data()
    @AppStorage(GridDensity.key) private var gridDensity = GridDensity.medium
    @State private var gridQuery = ""
    @State private var gridFolder = ""
    @AppStorage("playlist-single-cover") private var singleCover = false
    @AppStorage("playlist-grid-order") private var gridOrder = PlaylistGridOrder.original
    @State private var editingHome = false
    @State private var showMix = false
    @State private var immersive = false
    @State private var revealHeader = true
    @State private var pointerAtTop = false
    @State private var narrowWindow = false
    @State private var resumeRevision = 0
    @State private var resumePositions: [String: Double] = [:]
    @State private var revealingTransport = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var recentLikes: [Track] = []
    @State private var unfinished: [Track] = []
    @State private var discovery: [Track] = []
    @State private var discoveryRevision = 0
    @State private var folderName = ""
    @State private var editingFolder: PlaylistFolder?
    @State private var showFolderEditor = false
    @State private var collapsedFolders = Set<String>()
    @State private var searchCategories = SearchResultCategories()
    private var searchKey: SearchResultCategories.Key {
        .init(account: model.profile?.id, local: model.searchLocal, term: model.submittedSearch)
    }
    private var showingCategory: Bool {
        model.section == .search && !model.submittedSearch.isEmpty && searchCategories[searchKey] != .videos
    }
    @AppStorage("sidebar-library-expanded") private var libraryExpanded = true
    @AppStorage("sidebar-playlists-expanded") private var playlistsExpanded = true
    @AppStorage("sidebar-bilibili-expanded") private var bilibiliExpanded = true
    @State private var collapsedCoverID: String?
    @State private var restoredBrowser: UUID?
    @State private var categoryReturnAnchor: String?
    private var sidebarShown: Bool {
        sidebarVisible && !immersive && !(narrowWindow && model.playbackPanel != nil)
    }
    private var additions: [Track] { model.homeShelves?.additions ?? [] }
    private var frequent: [Playlist] {
        (model.homeShelves?.frequent ?? []).compactMap { id in model.localPlaylists.first { $0.id == id } }
    }
    @FocusState private var drawerFocused: Bool
    @State private var summary = ""
    @State private var newTitle = ""
    @State private var renaming: Playlist?
    @State private var deleting: Playlist?

    init(model: AppModel, sidebarVisible: Bool? = nil) {
        self.model = model
        _sidebarVisible = State(initialValue: sidebarVisible ?? (UserDefaults.standard.object(forKey: "main-sidebar-visible") as? Bool ?? true))
    }

    var body: some View {
        GeometryReader { geometry in
            let drawerWidth = min(350, max(300, geometry.size.width * 0.29))
            let inset = model.playbackPanel == nil ? 0 : drawerWidth
            let sidebarLimit = max(174, min(270, geometry.size.width - inset - 425))
            VStack(spacing: 0) {
                // Keep AppKit's split view inside the content area, below the unified toolbar.
                Divider()
                HSplitView {
                    if sidebarShown {
                        sidebar.frame(minWidth: 174, idealWidth: min(204, sidebarLimit), maxWidth: sidebarLimit)
                    }
                    VStack(spacing: 0) {
                        if !immersive {
                            MusicSearchBar(model: model, focused: $searchFocused).zIndex(2)
                            Divider()
                        }
                        ZStack(alignment: .topLeading) {
                            browser
                                .opacity(model.showPlayer ? 0 : 1)
                                .allowsHitTesting(!model.showPlayer)
                                .disabled(model.showPlayer)
                                .accessibilityHidden(model.showPlayer)
                            if model.showPlayer { nowPlaying }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            BrowserBackGesture(enabled: !searchFocused && model.playbackPanel == nil && (model.showPlayer || model.backTitle != nil)) {
                                model.goBack()
                            }
                        }
                    }
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                    .background(colors.backdrop)
                }
                .padding(.trailing, inset)
                .overlay(alignment: .trailing) {
                    if let panel = model.playbackPanel {
                        playbackPanel(panel)
                            .frame(width: drawerWidth)
                            .frame(maxHeight: .infinity)
                            .background(colors.backdrop)
                            .overlay(alignment: .leading) { Divider() }
                            .shadow(color: .black.opacity(0.08), radius: 10, x: -3)
                            .transition(reduceMotion ? .identity : .move(edge: .trailing))
                            .task(id: panel) { drawerFocused = true }
                    }
                }
                .clipped()
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.playbackPanel)
                if !immersive || revealingTransport || voiceOver || model.playbackPanel != nil {
                    PlaybackBar(model: model, panel: model.playbackPanel,
                            centerWidth: min(600, geometry.size.width * 0.45), panelFocus: $panelFocus,
                            toggle: togglePanel)
                        .transition(reduceMotion ? .identity : .opacity)
                }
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
            .onChange(of: geometry.size.width < 1040, initial: true) { _, narrow in narrowWindow = narrow }
            .onContinuousHover { phase in
                guard immersive else { return }
                if case .active(let point) = phase {
                    pointerAtTop = point.y < 76
                    revealingTransport = point.y > geometry.size.height - 106
                } else { revealingTransport = false; pointerAtTop = false }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: revealingTransport)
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
            ToolbarItem(placement: .primaryAction) {
                ActionShortcuts(model: model) { command in
                    pendingCommand = command
                    runPendingCommand()
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { showingCommands = true } label: { Image(systemName: "command") }
                    .keyboardShortcut("k", modifiers: .command)
                    .help("命令面板 ⌘K").accessibilityLabel("命令面板")
            }
            ToolbarItem(placement: .navigation) {
                Button {
                    if !sidebarShown {
                        immersive = false
                        if narrowWindow { model.playbackPanel = nil }
                        sidebarVisible = true
                    } else { sidebarVisible = false }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .help(sidebarShown ? "隐藏侧栏" : "显示侧栏")
                .accessibilityLabel(sidebarShown ? "隐藏侧栏" : "显示侧栏")
            }
        }
        .disabled(model.stageQuery != nil)
        .accessibilityHidden(model.stageQuery != nil)
        .overlay {
            if let query = model.stageQuery {
                QueueGallery(model: model, query: query, expanded: true, commands: { showingCommands = true })
                    .id(query)
            }
        }
        .disabled(model.isRestoringLibrary)
        .background(colors.backdrop)
        .task(id: model.player.currentTrack?.coverURL) {
            var next = PlaybackColors().hue
            if let url = model.player.currentTrack?.coverURL,
               let value = try? await ArtworkLoader.shared.hue(for: url) { next = value }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { model.playbackHue = next }
        }
        .task(id: upcomingArtwork) {
            guard let url = upcomingArtwork else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                _ = try await ArtworkLoader.shared.image(url)
            } catch { /* Artwork remains optional. */ }
        }
        .sheet(isPresented: $showingCommands, onDismiss: runPendingCommand) {
            QuickActionPanel(model: model) { command in
                pendingCommand = command
                showingCommands = false
            }
        }
        .sheet(isPresented: $optionsOpen) { ShortcutOptions(model: model) }
        .sheet(isPresented: $galleryOpen) { QueueGallery(model: model) }
        .sheet(isPresented: $wallOpen) { CoverWall(model: model) }
        .sheet(isPresented: $editingHome) { HomeLayoutEditor(data: $homeLayoutData) }
        .sheet(isPresented: $showMix) { ListeningMix(model: model) }
        .sheet(isPresented: $organizing) { PlaylistOrganizer(model: model) }
        .preferredColorScheme(model.appearanceScheme)
        .alert(editingFolder == nil ? "新建文件夹" : "重命名文件夹", isPresented: $showFolderEditor) {
            TextField("文件夹名称", text: $folderName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let editingFolder { model.renamePlaylistFolder(editingFolder, to: folderName) }
                else { model.createPlaylistFolder(folderName) }
            }.disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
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
        .background(WindowObserver { [action = openWindow] window in
            model.reopenWindow = { [weak window] in
                if let window, window.isVisible || window.isMiniaturized {
                    if window.isMiniaturized { window.deminiaturize(nil) }
                    window.makeKeyAndOrderFront(nil)
                } else { action(id: "main") }
                NSApp.activate(ignoringOtherApps: true)
            }
        })
        .onAppear {
            if model.section == .home && model.homeShelves == nil && !model.busy { model.loadSection() }
        }
        .onChange(of: sidebarVisible) { _, shown in
            UserDefaults.standard.set(shown, forKey: "main-sidebar-visible")
        }
        .onChange(of: model.localPlaylists) { _, _ in
            if model.section == .home && model.homePlaylistSnapshot != model.localPlaylists && !model.busy && !model.isRestoringLibrary { model.loadSection() }
        }
        .onChange(of: model.browserID) { _, _ in collapsedCoverID = nil }
        .onChange(of: model.profile?.id) { _, _ in searchCategories = SearchResultCategories() }
        .task(id: model.player.currentTrack?.id) {
            model.currentTrackIsLiked = false
            guard let current = model.player.currentTrack, current.source == "bilibili" else { return }
            do {
                for try await liked in model.database.likeChanges(for: current.id) {
                    guard !Task.isCancelled else { return }
                    model.currentTrackIsLiked = liked
                }
            } catch { if !Task.isCancelled { model.notice = "暂时无法读取收藏状态" } }
        }
        .onChange(of: model.searchFocusRequest) { _, _ in
            immersive = false
            model.playbackPanel = nil
            searchFocused = true
        }
        .onChange(of: model.player.currentTrack?.id) { _, _ in
            if model.section == .home { model.loadSection() }
        }
        .onChange(of: model.showPlayer) { _, visible in
            searchFocused = false
            if !visible { immersive = false }
            if visible && model.playbackPanel == .lyrics { model.playbackPanel = nil }
            model.updateVisibility()
        }
        .onChange(of: model.stageQuery) { model.updateVisibility() }
        .onChange(of: immersive) { _, enabled in
            revealingTransport = false
            pointerAtTop = false
            revealHeader = true
        }
        .task(id: immersive) {
            guard immersive else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { revealHeader = false }
        }
        .onChange(of: (model.mainWindowVisible && (model.stageQuery != nil || model.showPlayer || model.playbackPanel == .lyrics)), initial: true) { _, visible in
            model.player.lyricsVisible = visible
        }
        .onChange(of: (model.mainWindowVisible && model.stageQuery == nil && (!immersive || revealingTransport || voiceOver || model.playbackPanel != nil)), initial: true) { _, visible in
            model.player.waveformVisible = visible
        }
        .onChange(of: model.player.preferences.floatingLyrics) { _, _ in model.updateVisibility() }
        .onChange(of: model.player.preferences.floatingLocked) { _, _ in model.updateVisibility() }
    }

    private var upcomingArtwork: URL? {
        guard model.mainWindowVisible, model.player.isPlaying else { return nil }
        let snapshot = model.player.snapshot
        guard !snapshot.shuffled, snapshot.repeatMode != .track, !snapshot.queue.isEmpty else { return nil }
        let next = snapshot.index + 1
        if snapshot.queue.indices.contains(next) { return snapshot.queue[next].coverURL }
        return snapshot.repeatMode == .queue ? snapshot.queue.first?.coverURL : nil
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            MusicScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    navigation(.home)
                    sidebarHeading("曲库", expanded: $libraryExpanded)
                    if libraryExpanded {
                        ForEach([LibrarySection.playlists, .localFiles, .downloads, .history, .search]) { navigation($0) }
                    }
                    if !model.libraryPlaylists.isEmpty || !model.playlistFolders.isEmpty {
                        HStack(spacing: 0) {
                            sidebarHeading("我的歌单", expanded: $playlistsExpanded)
                            Button { editFolder(nil) } label: { Image(systemName: "folder.badge.plus") }
                                .buttonStyle(.plain).padding(.top, 8).help("新建文件夹").accessibilityLabel("新建文件夹")
                        }
                        if playlistsExpanded {
                            ForEach(model.pinnedPlaylists) { sidebarPlaylist($0, pinned: true) }
                            ForEach(model.playlistFolders) { folder in
                                DisclosureGroup(isExpanded: folderExpanded(folder.id)) {
                                    ForEach(model.playlists(in: folder)) { sidebarPlaylist($0) }
                                } label: {
                                    Label(folder.name, systemImage: "folder").lineLimit(1)
                                        .contextMenu {
                                            Button("重命名文件夹") { editFolder(folder) }
                                            Button("解散文件夹，保留歌单") { model.deletePlaylistFolder(folder) }
                                        }
                                }.padding(.horizontal, 6).padding(.vertical, 3)
                            }
                            ForEach(model.unfiledPlaylists) { sidebarPlaylist($0) }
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

    private func folderExpanded(_ id: String) -> Binding<Bool> {
        Binding(get: { !collapsedFolders.contains(id) }, set: { expanded in
            if expanded { collapsedFolders.remove(id) } else { collapsedFolders.insert(id) }
        })
    }

    private func editFolder(_ folder: PlaylistFolder?) {
        editingFolder = folder
        folderName = folder?.name ?? ""
        showFolderEditor = true
        playlistsExpanded = true
    }

    private func sidebarPlaylist(_ playlist: Playlist, pinned: Bool = false) -> some View {
        sidebarButton(playlist.title, symbol: pinned ? "pin.fill" : playlist.kind == "downloads" ? "arrow.down.circle.fill" : "music.note.list",
                      selected: model.openedPlaylist?.id == playlist.id && !model.showPlayer) {
            openLocalPlaylist(playlist)
        }
        .contextMenu { if playlist.kind == "local" { playlistActions(playlist) } }
        .playlistTrackDrop(model: model, playlist: playlist)
    }

    private var categorySelection: Binding<SearchResultCategory> {
        Binding(get: { searchCategories[searchKey] }, set: { next in
            if next == .videos {
                restoredBrowser = nil
                categoryReturnAnchor = model.searchAnchor
            }
            searchCategories[searchKey] = next
        })
    }

    private var browser: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task(id: model.busy || showingCategory ? nil : model.browserID) {
                        guard !model.busy, !showingCategory, restoredBrowser != model.browserID else { return }
                        restoredBrowser = model.browserID
                        let target = categoryReturnAnchor ?? model.returnAnchor ?? (model.section == .search ? model.searchAnchor : nil)
                        categoryReturnAnchor = nil
                        guard let target else { return }
                        await Task.yield()
                        if !Task.isCancelled { proxy.scrollTo(target, anchor: .top) }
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
                            PlaylistArtwork(model: model, playlist: playlist, fallback: model.displayedTracks.first?.coverURL, radius: 6)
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
                    if collapsedCoverID == playlist.id && !model.displayedTracks.isEmpty {
                        PlaylistControls(model: model, playlist: playlist, playlistMenu: playlistMenu(playlist))
                    }
                } else if model.section == .playlists || model.section == .home {
                    if model.section == .home {
                        Button { wallOpen = true } label: { ToolIcon(symbol: "square.grid.3x3") }
                            .accessibilityLabel("封面墙").help("封面墙")
                        Button { editingHome = true } label: { Label("首页布局", systemImage: "slider.horizontal.3") }
                    } else {
                        Menu {
                            Toggle("使用单张封面", isOn: $singleCover)
                            Divider()
                            Picker("网格密度", selection: $gridDensity) {
                                ForEach(GridDensity.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.pickerStyle(.inline)
                        } label: { ToolIcon(symbol: "square.grid.2x2") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("网格密度").help("调整歌单网格密度")
                        Button { showMix = true } label: { ToolIcon(symbol: "sparkles") }
                            .help("智能歌单").accessibilityLabel("智能歌单")
                    }
                    if model.section == .playlists && !model.localPlaylists.isEmpty {
                        Button { organizing = true } label: { Label("批量整理", systemImage: "checklist") }
                    }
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
                searchOptions.accessibilityElement(children: .contain).accessibilityLabel("搜索来源和筛选")
                if !model.submittedSearch.isEmpty {
                    SearchResultCategoryTabs(selection: categorySelection)
                }
            }
            if model.openedPlaylist?.kind == "local" || model.showingDownloads {
                HStack {
                    MusicSearchField(placeholder: "筛选歌名或歌手", text: Binding(
                        get: { model.playlistQuery },
                        set: { model.playlistQuery = $0; model.loadSection() }
                    )).frame(maxWidth: 360)
                    Spacer(minLength: 0)
                    PlaylistFilterMenu(model: model)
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
        }.padding(.horizontal, 20).padding(.vertical, model.displayedPlaylist != nil ? 8 : 12)
    }

    @ViewBuilder private var content: some View {
        switch model.section {
        case .home: home
        case .downloads: DownloadsView(model: model)
        case .localFiles: LocalMusicView(model: model)
        case .history, .profile: HistoryView(model: model)
        default:
            if showingCategory {
                SearchResultCategoryContent(model: model, category: searchCategories[searchKey],
                                            anchor: $searchCategories[anchor: searchKey, category: searchCategories[searchKey]],
                                            openPlaylist: openLocalPlaylist)
            } else if model.section == .search, let error = model.searchError, model.paginationError == nil, model.tracks.isEmpty {
                ContentUnavailableView {
                    Label("搜索失败", systemImage: "exclamationmark.circle")
                } description: { Text(error) }
                actions: { Button("重试") { model.loadSection() } }
            } else if model.section == .playlists && model.openedPlaylist == nil {
                if model.libraryPlaylists.isEmpty {
                    ContentUnavailableView("还没有歌单", systemImage: "music.note.list", description: Text("新建歌单或导入已有歌单。"))
                } else {
                    playlistBrowser
                }
            } else if !model.playlists.isEmpty && model.openedPlaylist == nil {
                MusicScrollView { playlistGrid(model.playlists).padding(20); moreButton }
            } else if !model.following.isEmpty {
                followingList
            } else if model.busy && model.openedPlaylist?.kind == "favorite" {
                ProgressView("正在读取整个收藏夹…")
            } else if model.section == .search && model.displayedTracks.isEmpty {
                VStack {
                    if !model.busy { emptyContent }
                    moreButton
                }
                .task(id: model.busy ? nil : model.page) {
                    if model.hasMore && model.paginationError == nil && model.searchError == nil { model.loadMore() }
                }
            } else if model.displayedTracks.isEmpty && !model.busy && model.displayedPlaylist == nil {
                VStack { emptyContent; moreButton }
            } else {
                tracks
            }
        }
    }

    private var playlistBrowser: some View {
        let folders = model.playlistFolders
        let folder = folders.first { $0.id == gridFolder }
        let candidates = model.libraryPlaylists.filter { list in
            guard let folder else { return true }
            return model.playlistOrganization.folderAssignments[list.id] == folder.id
        }
        let lists = gridOrder.results(candidates, matching: gridQuery)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                if !folders.isEmpty {
                    Picker("文件夹", selection: $gridFolder) {
                        Text("全部文件夹").tag("")
                        ForEach(folders) { Text($0.name).tag($0.id) }
                    }.labelsHidden().frame(width: 118)
                    .onChange(of: folders) { if folder == nil { gridFolder = "" } }
                }
                MusicSearchField(placeholder: "筛选歌单标题或简介", text: $gridQuery)
                Text("\(lists.count) 个").monospacedDigit().foregroundStyle(.secondary)
                Picker("排序", selection: $gridOrder) {
                    ForEach(PlaylistGridOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.frame(width: 158)
            }.padding(.horizontal, 20)
            if lists.isEmpty {
                ContentUnavailableView {
                    Label("没有匹配的歌单", systemImage: "magnifyingglass")
                } actions: { Button("清除筛选") { gridQuery = ""; gridFolder = "" } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MusicScrollView { playlistGrid(lists).padding(20) }
            }
        }
    }

    private var visibleHomeSections: [HomeSection] {
        let layout = HomeLayout(data: homeLayoutData)
        return layout.order.filter { section in
            guard !layout.hidden.contains(section) else { return false }
            switch section {
            case .current: return model.player.currentTrack != nil
            case .resume: return !unfinished.isEmpty
            case .recent: return !model.tracks.isEmpty
            case .playlists: return !model.libraryPlaylists.isEmpty || !frequent.isEmpty
            case .likes: return !recentLikes.isEmpty
            case .discovery: return !discovery.isEmpty
            case .additions: return !additions.isEmpty
            }
        }
    }

    @ViewBuilder private func homeSection(_ section: HomeSection, width: CGFloat) -> some View {
        let layout = HomeLayout(data: homeLayoutData)
        switch section {
        case .current:
            if let current = model.player.currentTrack {
                HStack(spacing: 16) {
                    listeningBanner(current, large: width >= 700)
                    if width >= 830 && !discovery.isEmpty && !layout.hidden.contains(.discovery) {
                        DiscoveryCard(tracks: discovery) { playDiscovery() }
                            .frame(width: min(295, width * 0.26), height: 188)
                    }
                }
            }
        case .resume:
            if !unfinished.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("继续收听").font(.title3.bold())
                    ResumeStrip(actions: shelfActions, tracks: unfinished, positions: resumePositions, width: width - 40) { track in
                        guard !model.isRestoringLibrary, let index = unfinished.firstIndex(where: { $0.id == track.id }) else { return }
                        model.player.setQueue(unfinished, index: index)
                    }
                }
            }
        case .recent:
            if !model.tracks.isEmpty {
                shelf("最近播放", tracks: model.tracks, width: width, history: true)
            }
        case .playlists:
            let source = layout.playlistSource ?? .automatic
            if source == .pinned {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("置顶歌单").font(.title3.bold())
                        Spacer()
                        Button("全部歌单") { navigate(.playlists) }.buttonStyle(.borderless)
                    }
                    if model.pinnedPlaylists.isEmpty {
                        Text("在歌单上点击右键，选择「置顶歌单」即可在这里显示。").foregroundStyle(.secondary)
                    } else {
                        playlistGrid(model.pinnedPlaylists)
                    }
                }
            } else if source == .automatic && !frequent.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("常听歌单").font(.title3.bold())
                        Image(systemName: "info.circle").foregroundStyle(.secondary)
                            .help("按歌单内歌曲累计收听时长排序，同一首歌可计入多个歌单。")
                            .accessibilityLabel("按歌单内歌曲累计收听时长排序")
                        Spacer()
                        Button("全部歌单") { navigate(.playlists) }.buttonStyle(.borderless)
                    }
                    playlistGrid(frequent)
                }
            }
            if (source == .all || (source == .automatic && frequent.isEmpty)) && !model.libraryPlaylists.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("我的歌单").font(.title3.bold())
                    playlistGrid(model.libraryPlaylists)
                }
            }
        case .likes:
            if !recentLikes.isEmpty {
                shelf("最近收藏", tracks: recentLikes, width: width, history: false)
            }
        case .discovery:
            if !discovery.isEmpty {
                shelf("随机发现", tracks: discovery, width: width, history: false, random: true)
            }
        case .additions:
            if !additions.isEmpty {
                shelf("最近添加", tracks: additions, width: width, history: false)
            }
        }
    }

    private var home: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            MusicScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    let visible = visibleHomeSections
                    ForEach(visible) { section in homeSection(section, width: width) }
                    if !model.busy && model.libraryPlaylists.isEmpty && model.tracks.isEmpty && additions.isEmpty && recentLikes.isEmpty && discovery.isEmpty {
                        ContentUnavailableView {
                            Label("开始听歌", systemImage: "music.note")
                        } description: { Text("找一首歌，或把收藏带到这里。") }
                        actions: {
                            Button("搜索歌曲") { model.searchFocusRequest += 1 }
                            Button("导入歌单") { model.showImport = true }
                            Button("添加本地音乐") { model.chooseLocalAudio() }
                        }
                    } else if !model.busy && visible.isEmpty {
                        ContentUnavailableView {
                            Label("当前模块暂无内容", systemImage: "square.grid.2x2")
                        } actions: { Button("调整首页布局") { editingHome = true } }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.bottom, 22)
            }
            .onChange(of: model.player.isPlaying) { _, playing in
                if !playing && (model.player.currentTrack?.duration ?? 0) > 600 { resumeRevision += 1 }
            }
            .onChange(of: model.player.currentTrack?.id) { _, _ in resumeRevision += 1 }
            .task(id: resumeRevision) {
                guard resumeRevision > 0, !model.isRestoringLibrary else { return }
                let db = model.database
                let saved = await Task.detached(priority: .utility) { try? db.listeningShelves(includeDiscovery: false) }.value
                guard !Task.isCancelled, let saved else { return }
                unfinished = saved.unfinished
                resumePositions = saved.resumePositions
            }
            .task(id: model.localPlaylists) {
                guard !model.isRestoringLibrary else { return }
                let db = model.database
                do {
                    let result = try await Task.detached(priority: .utility) { try db.listeningShelves() }.value
                    guard !Task.isCancelled else { return }
                    unfinished = result.unfinished
                    resumePositions = result.resumePositions
                    discovery = result.discovery
                } catch { if !Task.isCancelled { model.notice = "暂时无法读取曲库推荐" } }
            }
            .task(id: discoveryRevision) {
                guard discoveryRevision > 0 else { return }
                let db = model.database
                let next = await Task.detached(priority: .utility) { try? db.discoverTracks() }.value
                if !Task.isCancelled, let next { discovery = next }
            }
            .task {
                do {
                    for try await liked in model.database.recentFavorites() {
                        guard !Task.isCancelled else { return }
                        recentLikes = liked
                    }
                } catch { if !Task.isCancelled { model.notice = "暂时无法读取最近收藏" } }
            }
        }
    }

    private func playDiscovery() {
        guard !discovery.isEmpty, !model.isRestoringLibrary else { return }
        model.player.setQueue(discovery)
    }

    private func listeningBanner(_ track: Track, large: Bool) -> some View {
        HStack(spacing: large ? 24 : 16) {
            Button { model.showPlayer = true } label: {
                Artwork(url: track.coverURL, radius: 13, seed: track.id)
                    .frame(width: large ? 148 : 104, height: large ? 148 : 104)
                    .shadow(color: .black.opacity(0.13), radius: 10, y: 4)
            }.buttonStyle(.plain).accessibilityLabel("打开播放详情")
            VStack(alignment: .leading, spacing: 7) {
                Label(model.player.isPlaying ? "正在播放" : "已暂停", systemImage: "waveform")
                    .font(.caption.weight(.semibold)).foregroundStyle(colors.accent)
                Button { model.showPlayer = true } label: {
                    Text(track.title).font(.system(size: large ? 27 : 20, weight: .bold))
                        .multilineTextAlignment(.leading).lineLimit(2)
                }.buttonStyle(.plain).help(track.title)
                Text(track.artist).lineLimit(1).foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    Button { model.player.toggle() } label: {
                        Label(model.player.isPlaying ? "暂停" : "播放", systemImage: model.player.isPlaying ? "pause.fill" : "play.fill")
                    }.buttonStyle(MDButtonStyle(prominent: true))
                    Button("播放详情") { model.showPlayer = true }.buttonStyle(.borderless)
                }.padding(.top, 3)
            }
            Spacer(minLength: 0)
        }
        .padding(large ? 20 : 14).frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                colors.surface
                if track.coverURL != nil {
                    Artwork(url: track.coverURL).blur(radius: 42).opacity(0.28)
                }
                LinearGradient(colors: [colors.selection, colors.backdrop.opacity(0.85), colors.selection],
                               startPoint: .leading, endPoint: .trailing)
            }.allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    @ViewBuilder private func shelfActions(_ track: Track) -> some View {
        Button("下一首播放") { model.player.enqueue(track, next: true) }
        Button("加入播放队列") { model.player.enqueue(track) }
        Menu("添加到歌单") {
            ForEach(model.localPlaylists) { list in Button(list.title) { model.add(track, to: list) } }
        }.disabled(model.localPlaylists.isEmpty)
    }

    private func shelf(_ title: String, tracks: [Track], width: CGFloat, history: Bool, random: Bool = false) -> some View {
        let columns = max(3, min(7, Int(max(width, 1) / 155)))
        let size = min(178, max(102, floor((width - 40 - 14 * CGFloat(columns - 1)) / CGFloat(columns))))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.title3.bold())
                Spacer()
                if random {
                    Button("换一批") { discoveryRevision += 1 }.buttonStyle(.borderless)
                    Button("播放全部") { playDiscovery() }.buttonStyle(.borderless)
                }
                if history { Button("查看历史") { navigate(.history) }.buttonStyle(.borderless) }
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                        HomeTrackCard(model: model, track: track, width: size, current: model.player.currentTrack?.id == track.id) {
                            guard !model.isRestoringLibrary else { return }
                            model.player.setQueue(tracks, index: index)
                        }
                        .contextMenu { shelfActions(track) }
                    }
                }.padding(.bottom, 6).background { OverlayScroller() }
            }.frame(height: size + 54)
        }
    }

    private var searchOptions: some View {
        HStack(spacing: 4) {
            ForEach([false, true], id: \.self) { local in
                let selected = model.searchLocal == local
                Button {
                    searchFocused = false
                    model.selectSearchSource(local: local)
                } label: {
                    Label(local ? "本地" : "B 站", systemImage: local ? "music.note.list" : "play.rectangle")
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? colors.accent : Color.secondary)
                        .frame(width: 76, height: 30)
                        .background(selected ? colors.selection : .clear, in: Capsule())
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
            if !model.submittedSearch.isEmpty {
                Text("「\(model.submittedSearch)」").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if !model.tracks.isEmpty && searchCategories[searchKey] != .playlists {
                Menu {
                    Picker("时长", selection: $model.searchDuration) {
                        ForEach(SearchDuration.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline)
                    Divider()
                    Picker("已加载结果排序", selection: $model.searchOrder) {
                        ForEach(PlaylistSortOrder.allCases, id: \.self) { order in
                            Text(order == .manual ? "默认顺序" : order.label).tag(order)
                        }
                    }.pickerStyle(.inline)
                    Divider()
                    Button("重置筛选和排序") { resetFilters() }
                } label: {
                    let duration = model.searchDuration
                    let order = model.searchOrder
                    Label(duration != .any ? duration.rawValue : order != .manual ? order.label : "筛选与排序",
                          systemImage: "slider.horizontal.3")
                        .frame(height: 30).padding(.horizontal, 10)
                        .background(duration == .any && order == .manual ? colors.surface : colors.selection, in: Capsule())
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("筛选和排序已加载的搜索结果")
            }
        }
    }

    private func resetFilters() {
        model.searchDuration = .any
        model.searchOrder = .manual
    }

    private func playlistMenu(_ playlist: Playlist) -> AnyView {
        let filtered = model.hasPlaylistFilters
        let partial = playlist.kind == "collection" && model.hasMore
        return AnyView(ActionMenu(title: "歌单操作") {
            Button(filtered ? "筛选结果加入队列" : partial ? "已加载歌曲加入队列" : "全部加入队列") { model.enqueueCollection() }
                .disabled(model.displayedTracks.isEmpty || model.busy)
            if model.canContinueParts { Button("续播分 P") { model.continueParts() }.disabled(model.busy) }
            if model.showingDownloads { Button("管理下载") { navigate(.downloads) } }
            else { Button("刷新") { model.loadSection() } }
            if playlist.kind == "local" { Divider(); playlistActions(playlist) }
        })
    }

    private func playlistGrid(_ playlists: [Playlist]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: gridDensity.size, maximum: gridDensity.size * 1.45), spacing: 16)], alignment: .leading, spacing: 18) {
            ForEach(playlists) { playlist in
                Button {
                    if playlist.kind == "local" || playlist.kind == "downloads" { openLocalPlaylist(playlist) }
                    else { model.open(playlist) }
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        PlaylistMosaic(model: model, playlist: playlist)
                        Text(playlist.title).font(.headline).lineLimit(2)
                        Text("\(playlist.count) 首歌曲").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).id(playlist.id)
                .playlistTrackDrop(model: model, playlist: playlist)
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
                                playlist: model.displayedPlaylist, playlistMenu: model.displayedPlaylist.map(playlistMenu),
                                onCoverVisible: { [id = model.displayedPlaylist?.id] visible in
                if model.displayedPlaylist?.id == id { collapsedCoverID = visible ? nil : id }
            }, onEnd: {
                if model.hasMore && model.searchError == nil && model.paginationError == nil { model.loadMore() }
            }, onVisibleTrack: model.rememberListAnchor)
            if model.displayedTracks.isEmpty && !model.busy {
                Text(model.hasPlaylistFilters ? "没有匹配的歌曲，请修改或清除筛选。" : "歌单里还没有歌曲")
                    .foregroundStyle(.secondary).padding()
            }
            if model.paginationError != nil || model.searchError != nil { moreButton }
        }
    }

    private var selectionScope: String {
        model.section == .search ? "\(model.searchLocal)|\(model.submittedSearch)" : "\(model.playlistQuery)|\(model.playlistSort)|\(model.playlistArtist)|\(model.playlistDuration)|\(model.playlistAdded)"
    }

    @ViewBuilder private var moreButton: some View {
        if let error = model.searchError, model.section == .search, !model.tracks.isEmpty {
            HStack {
                Text(error).lineLimit(2).font(.caption)
                Button("重试") { model.loadSection(restoringPages: model.page) }
            }.padding(10)
        } else if let error = model.paginationError {
            HStack {
                Text(error).lineLimit(2).font(.caption)
                Button("重试") { model.loadMore() }.disabled(model.busy)
            }.padding(10)
        } else if model.hasMore && model.section != .search {
            Button(model.busy ? "加载中…" : "加载更多") { model.loadMore() }
                .disabled(model.busy).padding(10)
        }
    }

    private var emptyContent: some View {
        let title: String
        let message: String
        if model.section == .search {
            if !model.tracks.isEmpty {
                title = "当前时长范围内没有歌曲"
                message = "可在上方重置筛选和排序。"
            } else if model.searchLocal {
                title = model.submittedSearch.isEmpty ? "搜索本地曲库" : "本地曲库没有匹配的歌曲"
                message = "输入歌名或歌手，或切换到 B 站搜索。"
            } else {
                title = model.submittedSearch.isEmpty ? "搜索 B 站" : "B 站没有匹配的歌曲"
                message = "输入歌曲、歌手或粘贴 BV 号、B 站链接。"
            }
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

    private var playerHeader: some View {
        HStack {
            Button { model.goBack() } label: { Label("返回浏览", systemImage: "chevron.left") }
                .keyboardShortcut("[", modifiers: .command)
                .buttonStyle(.borderless)
            Spacer()
            Button {
                searchFocused = false
                model.playbackPanel = nil
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { immersive.toggle() }
            } label: {
                if immersive {
                    Label("退出沉浸", systemImage: "arrow.down.right.and.arrow.up.left")
                } else { ToolIcon(symbol: "arrow.up.left.and.arrow.down.right") }
            }
            .buttonStyle(.plain)
            .help(immersive ? "退出沉浸模式" : "沉浸模式")
            .accessibilityLabel(immersive ? "退出沉浸模式" : "沉浸模式")
            .keyboardShortcut("i", modifiers: [.command, .shift])
            Button { practiceOpen.toggle() } label: { ToolIcon(symbol: "bookmark") }
                .accessibilityLabel("区间循环与书签").help("区间循环与书签")
                .disabled(model.player.currentTrack == nil)
                .popover(isPresented: $practiceOpen) { PracticePanel(player: model.player) }
            PlayerAppearanceMenu(model: model)
            DanmakuControls().fixedSize()
        }
        .overlay { if model.playbackPanel == nil { Text("正在播放").font(.headline) } }
        .padding(.horizontal, 20).padding(.vertical, 6)
    }

    private var nowPlaying: some View {
        let visible = !immersive || voiceOver || revealHeader || pointerAtTop || model.playbackPanel != nil
        return VStack(spacing: 0) {
            playerHeader
                .opacity(visible ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: visible)
            PlayerView(model: model, immersive: immersive)
        }
        .background {
            if immersive && model.playbackPanel == nil {
                Button("退出沉浸模式") { immersive = false }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityHidden(true).frame(width: 0, height: 0).clipped()
            }
        }
        .onExitCommand {
            if let panel = model.playbackPanel { closePanel(panel) }
            else if immersive { immersive = false }
            else { model.goBack() }
        }
    }

    @ViewBuilder private func playbackPanel(_ item: PlaybackPanel) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(item.title).font(.headline)
                Spacer()
                Button { closePanel(item) } label: { ToolIcon(symbol: "xmark") }
                    .focused($drawerFocused).keyboardShortcut(.cancelAction)
                    .buttonStyle(.borderless).help("关闭\(item.title)").accessibilityLabel("关闭\(item.title)")
            }.padding(12)
            Divider()
            switch item {
            case .queue: QueueView(model: model)
            case .lyrics: LyricsPanel(model: model)
            }
        }.background(colors.backdrop).onExitCommand { closePanel(item) }
    }

    private func runSequence(_ input: String) {
        guard let steps = CommandRecipe.parse(input, duration: model.player.duration) else {
            model.message = "请检查组合命令和歌曲时长，未执行任何步骤。"
            return
        }
        for step in steps { applyParameter(step) }
        model.notice = steps.map(\.title).joined(separator: " → ")
    }

    private func applyParameter(_ parameter: PlaybackParameter) {
        switch parameter {
        case .volume(let value): model.adjustVolume(by: Double(value) / 100 - model.player.preferences.volume)
        case .rate(let value): model.player.setRate(value)
        case .sleep(let value): model.player.setSleepTimer(minutes: value == 0 ? nil : Double(value))
        case .seek(let value):
            guard Double(value) < model.player.duration else { return }
            model.player.seek(to: Double(value))
        }
    }

    private func runPendingCommand() {
        guard let command = pendingCommand else { return }
        pendingCommand = nil
        guard !model.isRestoringLibrary else { return }
        switch command {
        case .search, .player, .queue, .closeStage, .playlist, .gallery: model.stageQuery = nil
        default: break
        }
        switch command {
        case .search: model.showPlayer = false; model.searchFocusRequest += 1
        case .player: model.playbackPanel = nil; model.showPlayer = true
        case .queue: model.playbackPanel = .queue
        case .options: optionsOpen = true
        case .wall: wallOpen = true
        case .stage(let query):
            model.stageQuery = query
            return
        case .closeStage: break
        case .filterList(let id, let query):
            guard model.openedPlaylist?.id == id else { return }
            if query.isEmpty { model.clearPlaylistFilters() }
            else { model.playlistQuery = query; model.loadSection() }
        case .filterGrid(let query): gridQuery = query
        case .gallery: galleryOpen = true
        case .recipe(let recipe): runSequence(recipe.input)
        case .sequence(let input): runSequence(input)
        case .parameter(let parameter):
            applyParameter(parameter)
            model.notice = parameter.title
        case .queueTrack(let row):
            let queue = model.player.snapshot.queue
            guard queue.indices.contains(row.index), queue[row.index].id == row.track.id else {
                model.message = "队列已变化，请重新选择。"
                return
            }
            model.player.skip(to: row.index)
        case .playback: model.player.toggle()
        case .previous: model.player.previous()
        case .next: model.player.next()
        case .mute: model.toggleMute()
        case .shuffle: model.togglePlaybackShuffle()
        case .repeatMode: model.cyclePlaybackRepeat()
        case .sleep:
            if model.player.pauseAtTrackEnd { model.player.setSleepTimer(minutes: nil) }
            else { model.player.setPauseAtTrackEnd() }
        case .playlist(let playlist): model.playbackPanel = nil; openLocalPlaylist(playlist)
        case .insights: showMix = true
        case .organize: organizing = true
        case .settings(let topic): model.settingsQuery = topic.rawValue; openSettings()
        }
    }

    private func togglePanel(_ item: PlaybackPanel) {
        if model.playbackPanel == item { closePanel(item) }
        else { searchFocused = false; model.playbackPanel = item }
    }

    private func closePanel(_ item: PlaybackPanel) {
        guard model.playbackPanel == item else { return }
        model.playbackPanel = nil
        panelFocus = item
    }

    private func navigate(_ section: LibrarySection) {
        searchFocused = false
        model.showPlayer = false
        if model.section != section || model.openedPlaylist != nil || model.followedUploader != nil || model.expandedVideo != nil {
            model.navigate(section)
        }
    }

    private func openLocalPlaylist(_ playlist: Playlist) {
        searchFocused = false
        model.showPlayer = false
        model.openLocalPlaylist(playlist)
    }

    @ViewBuilder private func playlistActions(_ playlist: Playlist) -> some View {
        PlaylistOrganizationMenu(model: model, playlist: playlist)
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

private struct HomeTrackCard: View {
    let model: AppModel
    let track: Track
    let width: CGFloat
    let current: Bool
    let play: () -> Void
    @State private var hovered = false
    @Environment(\.playbackColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Artwork(url: track.coverURL, radius: 12, seed: track.id).frame(width: width, height: width)
                .scaleEffect(hovered && !reduceMotion ? 1.04 : 1)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .bottomTrailing) {
                    if hovered || current {
                        Image(systemName: hovered ? "play.fill" : "waveform")
                            .font(.callout.bold()).foregroundStyle(.white)
                            .frame(width: 32, height: 32).background(.black.opacity(0.62), in: Circle())
                            .padding(8).transition(.opacity)
                    }
                }
            Text(track.title).font(.body.weight(.medium)).lineLimit(1)
                .foregroundStyle(current ? colors.accent : Color.primary)
            Text(track.artist).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }.frame(width: width, alignment: .leading).contentShape(Rectangle())
            .onDrag { playlistTrackProvider(model.beginPlaylistTrackDrag(track, additional: [])) }
            .onTapGesture(perform: play)
            .focusable()
            .onKeyPress(.return) { play(); return .handled }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { play() }
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: hovered)
            .help(track.title).accessibilityLabel("播放 " + track.title + " " + track.artist)
    }
}
