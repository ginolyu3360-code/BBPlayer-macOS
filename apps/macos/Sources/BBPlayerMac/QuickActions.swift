import BBPlayerCore
import SwiftUI

enum SettingsTopic: String, CaseIterable {
    case audio = "播放与音质"
    case shortcuts = "自定义快捷键"
    case equalizer = "均衡器"
    case lyrics = "歌词"
    case visuals = "外观与播放页"
    case updates = "更新"
    case downloads = "下载"
    case cache = "音频缓存"
    case account = "账号"
    case sync = "同步"
    case backup = "备份"

    var aliases: String {
        switch self {
        case .audio: "播放与下载音轨 音量 响度 音频诊断 自动播放 启动 恢复 队列 AAC 无损 quality autoplay yinzhi"
        case .shortcuts: "按键 键盘 热键 快捷方式 shortcut hotkey"
        case .equalizer: "EQ 音效 频段 增益 equalizer"
        case .lyrics: "逐字高亮 歌词切换动画 平滑 舒展 即时 高亮 聚光 主题色 桌面悬浮歌词 桌面歌词 浮窗 锁定并点击穿透 显示翻译 显示罗马音 字体 字号 颜色 全局歌词偏移 延迟 蓝牙 时间 lyrics geci"
        case .visuals: "视觉 深色 浅色 主题 暗色 夜间 封面 唱片 纯色背景 背景动效 流光 潮汐 环流 控制区保持明亮 实时频谱 波形 进度条 theme dark waiguan"
        case .updates: "检查 版本 启动 update"
        case .downloads: "离线 download"
        case .cache: "临时 容量 上限 清空 预取 下一首 cache huancun"
        case .account: "登录 Bilibili B站 退出 本机数据 login"
        case .sync: "局域网 配对 设备 同步服务 冲突 sync tongbu"
        case .backup: "恢复 导入 导出 资料库 合并 backup"
        }
    }
}

struct QuickAction: Identifiable {
    enum Target {
        case parameter(PlaybackParameter)
        case options, wall, gallery, recipe(CommandRecipe), sequence(String)
        case stage(String), closeStage, filterList(String, String), filterGrid(String)
        case queueTrack(QueueRow)
        case search, queue, player, playback, next, previous, mute, shuffle, repeatMode, sleep
        case insights, organize, settings(SettingsTopic), playlist(Playlist)
    }
    let title: String
    let symbol: String
    let keywords: String
    let target: Target
    var id: String {
        switch target {
        case .queueTrack(let row): return "queue-row-\(row.index)"
        case .playlist(let playlist): return "playlist-" + playlist.id
        case .recipe(let item): return item.id.uuidString
        case .mute: return "mute"
        case .playback: return "playback"
        case .sleep: return "sleep"
        default: return title
        }
    }

    init(_ title: String, _ symbol: String, _ keywords: String, _ target: Target) {
        self.title = title
        self.symbol = symbol
        self.keywords = keywords
        self.target = target
    }

    static func matches(_ query: String, in text: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedStandardContains(String($0)) }
    }

    var transient: Bool {
        switch target {
        case .filterList, .filterGrid, .closeStage: return true
        case .stage(let query): return !query.isEmpty
        default: break
        }
        if case .sequence = target { return true }
        if case .parameter = target { return true }
        if case .queueTrack = target { return true }
        return false
    }

    static func queueTerm(_ query: String) -> String? {
        let parts = query.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard parts.count == 2, ["队列", "queue"].contains(parts[0].lowercased()),
              parts[1].contains(where: { !$0.isWhitespace }) else { return nil }
        return String(parts[1])
    }

    static func queueResults(_ query: String, queue: [Track]) -> [QuickAction]? {
        guard let term = queueTerm(query) else { return nil }
        return QueueRow.rows(queue, matching: term).map { row in
            let track = row.track
            let detail = track.artist.isEmpty ? track.title : track.title + " · " + track.artist
            return QuickAction("\(row.index + 1)  \(detail)", "play.fill", "", .queueTrack(row))
        }
    }

    static func filterTerm(_ query: String) -> String? {
        let parts = query.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard parts.count == 2, ["筛选", "filter"].contains(parts[0].lowercased()) else { return nil }
        let term = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? nil : term
    }

    @MainActor static func results(_ query: String, model: AppModel, history: ActionHistory = ActionHistory()) -> [QuickAction] {
        let player = model.player
        if let term = filterTerm(query) {
            if model.stageQuery == nil && !model.showPlayer && model.playbackPanel == nil {
                if let list = model.openedPlaylist, list.kind == "local" || model.showingDownloads {
                    return [.init("筛选「" + list.title + "」中的歌曲 · " + term, "line.3.horizontal.decrease", "", .filterList(list.id, term))]
                }
                if model.section == .playlists && model.openedPlaylist == nil {
                    return [.init("筛选歌单 · " + term, "line.3.horizontal.decrease", "", .filterGrid(term))]
                }
            }
            return player.snapshot.queue.isEmpty ? [] : [.init("筛选播放队列 · " + term, "square.grid.2x2", "", .stage(term))]
        }
        if query.contains(";") || query.contains("；") {
            guard let steps = CommandRecipe.parse(query, duration: player.duration) else { return [] }
            return [.init(steps.map(\.title).joined(separator: " → "), "bolt", "", .sequence(query))]
        }
        if let parameter = PlaybackParameter.parse(query, duration: player.duration) {
            return [.init(parameter.title, "slider.horizontal.3", "", .parameter(parameter))]
        }
        if let matches = queueResults(query, queue: player.snapshot.queue) { return matches }
        var actions = [
            QuickAction("搜索歌曲", "magnifyingglass", "查找 search", .search),
            QuickAction("智能歌单与听歌洞察", "chart.bar", "历史 统计 反复听 常听排行 近期没听", .insights),
            QuickAction("播放队列", "list.bullet", "queue 列表", .queue),
            QuickAction("正在播放", "music.note", "播放详情 播放页 封面", .player)
        ]
        actions.append(.init("外观与快捷操作", "slider.horizontal.3", "预设 主题色 组合命令 右键菜单", .options))
        if !player.snapshot.queue.isEmpty {
            if model.stageQuery != nil {
                actions.insert(.init("退出沉浸拼贴", "arrow.down.right.and.arrow.up.left", "关闭", .closeStage), at: 0)
            } else {
                actions.append(.init("沉浸拼贴", "rectangle.expand.vertical", "全窗口 舞台 stage", .stage("")))
            }
            actions.append(.init("队列拼贴", "square.grid.2x2", "队列封面 拼贴播放 gallery", .gallery))
        }
        actions.append(.init("封面墙", "square.grid.3x3", "海报墙", .wall))
        if model.stageQuery == nil && !model.showPlayer && model.playbackPanel == nil,
           let list = model.openedPlaylist, list.kind == "local" || model.showingDownloads, model.hasPlaylistFilters {
            actions.insert(.init("清除当前歌单筛选", "xmark.circle", "", .filterList(list.id, "")), at: 0)
        }
        for recipe in history.recipes ?? [] {
            actions.append(.init(recipe.name, "bolt", "组合命令", .recipe(recipe)))
        }
        if !model.localPlaylists.isEmpty {
            actions.append(.init("批量整理歌单", "folder", "置顶 文件夹 移动 管理", .organize))
        }
        if player.currentTrack != nil {
            actions += [
                .init(player.isPlaybackRequested ? "暂停" : "继续播放", "playpause", "播放 暂停 play pause", .playback),
                .init("下一首", "forward.end", "切歌 next", .next),
                .init("上一首", "backward.end", "切歌 previous", .previous),
                .init("切换随机播放", "shuffle", "shuffle", .shuffle),
                .init("切换循环模式", "repeat", "repeat", .repeatMode)
            ]
            if player.canPauseAtTrackEnd {
                actions.append(.init(player.pauseAtTrackEnd ? "取消播完本首暂停" : "播完本首暂停", "moon.zzz", "定时 睡眠 sleep", .sleep))
            }
        }
        actions.append(.init(player.preferences.volume == 0 ? "恢复音量" : "静音", "speaker.slash", "静音 mute 音量", .mute))
        actions += SettingsTopic.allCases.map { .init("设置 · " + $0.rawValue, "gearshape", $0.aliases, .settings($0)) }
        actions += model.localPlaylists.map { .init("歌单 · " + $0.title, "music.note.list", "", .playlist($0)) }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var scored: [(level: Int, rank: Int, index: Int)] = []
        for (index, action) in actions.enumerated() {
            let alias = history.aliases?[action.id] ?? ""
            let exactAlias = !term.isEmpty && alias.localizedCaseInsensitiveCompare(term) == .orderedSame
            guard let level = exactAlias ? -1 : ActionHistory.matchLevel(term, title: action.title, aliases: action.keywords + " " + alias) else { continue }
            scored.append((level, history.rank(action.id), index))
        }
        return scored.sorted {
            if $0.level != $1.level { return $0.level < $1.level }
            if $0.rank != $1.rank { return $0.rank > $1.rank }
            return $0.index < $1.index
        }.map { actions[$0.index] }
    }
}

struct QuickActionPanel: View {
    let model: AppModel
    let select: (QuickAction.Target) -> Void
    @State private var query = ""
    @State private var index = 0
    @State private var editingAlias: QuickAction?
    @AppStorage(ActionHistory.key) private var historyData = Data()

    private func update(_ change: (inout ActionHistory) -> Void) {
        var history = ActionHistory(data: historyData)
        change(&history)
        historyData = history.data
    }

    private func run(_ action: QuickAction) {
        if !action.transient { update { $0.record(action.id) } }
        select(action.target)
    }

    private func pinButton(_ action: QuickAction, history: ActionHistory) -> some View {
        let pinned = history.pins.contains(action.id)
        return Button {
            update { $0.togglePin(action.id) }
            index = 0
            focused = true
        } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .foregroundStyle(pinned ? Color.accentColor : Color.secondary)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).help(pinned ? "取消固定" : "固定命令")
            .accessibilityLabel((pinned ? "取消固定" : "固定") + action.title)
    }

    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let history = ActionHistory(data: historyData)
        let actions = QuickAction.results(query, model: model, history: history)
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "command").foregroundStyle(.secondary)
                TextField("搜索命令、歌单，或输入「队列 关键词」", text: $query)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    .onSubmit { if actions.indices.contains(index) { run(actions[index]) } }
                Button { select(.options) } label: { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(.plain).help("外观与快捷操作").accessibilityLabel("外观与快捷操作")
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(actions.enumerated()), id: \.element.id) { offset, action in
                            HStack(spacing: 6) {
                                Button { run(action) } label: {
                                    HStack {
                                        Image(systemName: action.symbol).frame(width: 24)
                                        Text(action.title).lineLimit(action.transient ? 2 : 1).help(action.title)
                                        if let alias = history.aliases?[action.id] {
                                            Text(alias).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                        if let badge = history.badge(action.id) {
                                            Text(badge).font(.caption).foregroundStyle(.secondary)
                                        }
                                        if offset == index { Image(systemName: "return") }
                                    }.padding(9).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                if !action.transient {
                                    Button { editingAlias = action } label: {
                                        Image(systemName: "pencil").frame(width: 22, height: 26)
                                    }.buttonStyle(.plain).help("编辑别名").accessibilityLabel("编辑别名" + action.title)
                                    pinButton(action, history: history)
                                }
                            }
                            .padding(.trailing, 5)
                            .background(offset == index ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .id(action.id)
                        }
                    }.padding(8)
                }
                .overlay {
                    if actions.isEmpty {
                        ContentUnavailableView(query.contains(";") || query.contains("；") ? "请检查组合命令和参数" :
                                               (QuickAction.queueTerm(query) == nil ? "没有匹配的操作" : "队列中没有匹配的歌曲"),
                                               systemImage: "magnifyingglass")
                    }
                }
                .onChange(of: query) { _, _ in index = 0; if let first = actions.first { proxy.scrollTo(first.id, anchor: .top) } }
                .onChange(of: index) { _, value in if actions.indices.contains(value) { proxy.scrollTo(actions[value].id) } }
            }
            Divider()
            Text("筛选 关键词   ·   音量 60   ·   倍速 1.25   ·   跳转 1:20")
                .font(.caption).foregroundStyle(.secondary).padding(.top, 7)
            HStack {
                Text("↑ ↓ 选择     ↩ 执行     Esc 关闭").foregroundStyle(.secondary)
                Spacer()
                Button("清除使用记录") {
                    update { $0.uses = [] }
                    index = 0
                    focused = true
                }.buttonStyle(.borderless).disabled(history.uses.isEmpty)
                    .help("清除最近与常用记录，保留固定命令")
            }.font(.caption).padding(12)
        }
        .frame(width: 510, height: 398)
        .sheet(item: $editingAlias, onDismiss: { focused = true; index = 0 }) { action in
            ActionAliasEditor(action: action, data: $historyData)
        }
        .onAppear { focused = true }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard !actions.isEmpty, (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return .ignored }
            index = min(actions.count - 1, max(0, index + (press.key == .upArrow ? -1 : 1)))
            return .handled
        }
    }
}

enum PlaylistBatchAction {
    case pin(Bool), move(String?)
}

struct PlaylistOrganizer: View {
    @State private var comparisonLists: [Playlist] = []
    let model: AppModel
    @State private var selected: Set<String> = []
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let lists = model.localPlaylists.filter { $0.kind == "local" && QuickAction.matches(query, in: $0.title) }
        let visible = Set(lists.map(\.id))
        let allSelected = visible.isSubset(of: selected)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("批量整理歌单").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            MusicSearchField(placeholder: "筛选本地歌单", text: $query)
            HStack {
                Text("已选 \(selected.count) 张").monospacedDigit()
                Spacer()
                Button(allSelected && !visible.isEmpty ? "取消选择当前结果" : "全选当前结果") {
                    if allSelected { selected.subtract(visible) } else { selected.formUnion(visible) }
                }.disabled(visible.isEmpty)
                Button("清空选择") { selected.removeAll() }.disabled(selected.isEmpty)
            }
            List(lists) { playlist in
                Toggle(isOn: Binding(get: { selected.contains(playlist.id) }, set: { checked in
                    if checked { selected.insert(playlist.id) } else { selected.remove(playlist.id) }
                })) {
                    HStack {
                        Text(playlist.title).lineLimit(1)
                        if model.playlistOrganization.pinned.contains(playlist.id) { Image(systemName: "pin.fill").foregroundStyle(Color.accentColor) }
                        Spacer()
                        Text(model.playlistFolders.first { $0.id == model.playlistOrganization.folderAssignments[playlist.id] }?.name ?? "未分组")
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }.toggleStyle(.checkbox).padding(.vertical, 4)
            }.overlay { if lists.isEmpty { Text("没有匹配的本地歌单").foregroundStyle(.secondary) } }
            Text("操作应用于全部已选歌单，包括筛选后隐藏的歌单。移动后保留置顶状态。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("置顶") { apply(.pin(true)) }
                Button("取消置顶") { apply(.pin(false)) }
                Button("查重与编辑") {
                    comparisonLists = model.localPlaylists.filter { selected.contains($0.id) && $0.kind == "local" }
                }
                Spacer()
                Menu("移动到") {
                    Button("未分组") { apply(.move(nil)) }
                    ForEach(model.playlistFolders) { folder in Button(folder.name) { apply(.move(folder.id)) } }
                }.frame(width: 150)
            }.disabled(selected.isEmpty)
        }.padding(20).frame(width: 510, height: 460)
        .sheet(isPresented: Binding(get: { !comparisonLists.isEmpty }, set: { if !$0 { comparisonLists = [] } })) {
            PlaylistComparisonView(model: model, lists: comparisonLists) {
                comparisonLists = []
                selected = []
            }
        }
        .onChange(of: model.localPlaylists) { _, lists in selected.formIntersection(lists.map(\.id)) }
    }

    private func apply(_ action: PlaylistBatchAction) {
        if model.organizePlaylists(selected, action: action) { selected.removeAll() }
    }
}

struct PlayerAppearanceMenu: View {
    @AppStorage("player-cover-percent") private var coverPercent = 49
    @AppStorage("player-background-blur") private var blur = 0
    @Bindable var model: AppModel
    @AppStorage("lyrics-character-highlight") private var characterHighlight = true
    @AppStorage("playback-disc-artwork") private var disc = false
    @AppStorage("playback-plain-background") private var plain = false
    @AppStorage("playback-always-show-controls") private var keepVisible = false

    var body: some View {
        Menu {
            Picker("宽屏布局", selection: $coverPercent) {
                Text("歌词优先").tag(38)
                Text("均衡").tag(49)
                Text("封面优先").tag(56)
            }.pickerStyle(.menu)
            Picker("歌词对齐", selection: Binding(
                get: { model.player.preferences.lyricPresentation?.alignment ?? .leading },
                set: { value in
                    var presentation = model.player.preferences.lyricPresentation ?? LyricPresentation()
                    presentation.alignment = value
                    model.player.preferences.lyricPresentation = presentation
                })) {
                Text("左对齐").tag(LyricPresentation.Alignment.leading)
                Text("居中").tag(LyricPresentation.Alignment.center)
                Text("右对齐").tag(LyricPresentation.Alignment.trailing)
            }.pickerStyle(.menu)
            Picker("背景封面模糊", selection: $blur) {
                Text("不叠加封面").tag(0)
                Text("轻柔").tag(12)
                Text("朦胧").tag(32)
                Text("深度模糊").tag(60)
            }.pickerStyle(.menu).disabled(plain)
            LyricFocusPicker()
            LyricMotionPicker()
            Toggle("逐字高亮", isOn: $characterHighlight)
            Divider()
            Toggle("唱片封面", isOn: $disc)
            Toggle("纯色背景", isOn: $plain)
            Toggle("流光动画", isOn: $model.player.preferences.fluidBackground).disabled(plain)
            BackdropMotionPicker().disabled(plain || !model.player.preferences.fluidBackground)
            Toggle("实时频谱", isOn: $model.player.preferences.spectrum)
            Toggle("控制区保持明亮", isOn: $keepVisible)
        } label: { ToolIcon(symbol: "paintpalette") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("播放页外观").accessibilityLabel("播放页外观")
    }
}
