import BBPlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct QueueRow: Identifiable {
    struct ID: Hashable {
        let source: String
        let occurrence: Int
    }

    let id: ID
    let index: Int
    let track: Track

    static func matches(_ track: Track, terms: [String]) -> Bool {
        terms.allSatisfy({ term in
            track.title.localizedStandardContains(term) || track.artist.localizedStandardContains(term)
                || track.bvid.localizedStandardContains(term)
        })
    }

    static func rows(_ queue: [Track], matching query: String = "") -> [QueueRow] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        var seen: [String: Int] = [:]
        return queue.enumerated().compactMap { index, track in
            let occurrence = seen[track.id, default: 0]
            seen[track.id] = occurrence + 1
            guard matches(track, terms: terms) else { return nil }
            return QueueRow(id: ID(source: track.id, occurrence: occurrence), index: index, track: track)
        }
    }
}

private struct QueuePlaylistForm: View {
    let model: AppModel
    let tracks: [Track]
    let filtering: Bool
    @State private var title: String
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, tracks: [Track], query: String) {
        self.model = model
        self.tracks = tracks
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        filtering = !name.isEmpty
        _title = State(initialValue: name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(filtering ? "将筛选结果存为歌单" : "将播放队列存为歌单").font(.headline)
            Text("共 \(tracks.count) 首，按队列顺序保存，重复歌曲只保留一次。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("歌单名称", text: $title)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    if model.createPlaylist(title, tracks: tracks) { dismiss() }
                }.keyboardShortcut(.defaultAction)
                    .disabled(tracks.isEmpty || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(16).frame(width: 290)
    }
}

struct QueueView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playbackColors) private var colors
    @Bindable var model: AppModel

    var followCurrent = false
    @State private var savingQueue = false
    @State private var showingGallery = false
    @State private var selecting = false
    @State private var selected = IndexSet()
    @State private var duplicates = IndexSet()
    @State private var confirming = false
    @State private var query = ""
    private struct ScrollRequest: Equatable {
        let query: String
        let revision: Int
        let activeIndex: Int?
    }
    @State private var locateRevision = 0
    private var filtering: Bool { query.contains { !$0.isWhitespace } }

    var body: some View {
        let player = model.player
        let queue = player.snapshot.queue
        if queue.isEmpty {
            ContentUnavailableView("播放队列为空", systemImage: "list.bullet",
                                   description: Text("播放歌曲，或从歌曲菜单加入队列。"))
        } else {
            let rows = QueueRow.rows(queue, matching: query)
            VStack(spacing: 8) {
                HStack {
                    MusicSearchField(placeholder: "筛选歌曲、歌手或 BV 号", text: $query)
                    Button(selecting ? "完成" : "多选") {
                        selected = []
                        selecting.toggle()
                    }.buttonStyle(.borderless)
                }
                if selecting {
                    HStack {
                        Button("全选") { selected = IndexSet(rows.map(\.index)) }
                        Button("清空选择") { selected = [] }.disabled(selected.isEmpty)
                        Spacer()
                        Menu("移动 (\(selected.count))") {
                            Button("移到当前歌曲后") { moveSelection(to: player.snapshot.index + 1) }
                                .disabled(selected.contains(player.snapshot.index))
                            Button("移到队尾") { moveSelection(to: queue.count) }
                        }.disabled(selected.isEmpty).fixedSize()
                        Button("去重") {
                            duplicates = player.snapshot.duplicateIndices
                            confirming = true
                        }.disabled(player.snapshot.duplicateIndices.isEmpty)
                    }.buttonStyle(.borderless).font(.callout)
                    .alert("从整个队列移除 \(duplicates.count) 个重复项？", isPresented: $confirming) {
                        Button("取消", role: .cancel) {}
                        Button("移除重复项", role: .destructive) {
                            player.removeDuplicates(expected: duplicates)
                            selected = []
                        }
                    } message: { Text("保留当前播放项，其他歌曲保留首次出现的位置。歌单和文件不受影响。") }
                }
                HStack {
                    Text(filtering ? "匹配 \(rows.count) / \(queue.count) 首" : "当前 \(player.snapshot.index + 1) / \(queue.count) 首")
                        .monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                    if !followCurrent && !selecting {
                        Button { showingGallery = true } label: {
                            Image(systemName: "square.grid.2x2").frame(width: 24, height: 22)
                        }
                        .buttonStyle(.borderless).accessibilityLabel("队列拼贴").help("队列拼贴")
                        .sheet(isPresented: $showingGallery) { QueueGallery(model: model, query: query) }
                    }
                    Button {
                        savingQueue = true
                    } label: {
                        Image(systemName: "text.badge.plus").frame(width: 24, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help(filtering ? "将筛选结果存为歌单" : "将播放队列存为歌单")
                    .accessibilityLabel("存为歌单")
                    .disabled(rows.isEmpty || model.isRestoringLibrary)
                    .popover(isPresented: $savingQueue) {
                        QueuePlaylistForm(model: model, tracks: rows.map(\.track), query: query)
                    }
                    Button {
                        query = ""
                        locateRevision += 1
                    } label: {
                        Label("定位当前", systemImage: "scope")
                    }.buttonStyle(.borderless)
                }.font(.callout)
            }.padding(.horizontal, 12).padding(.vertical, 8)
            ScrollViewReader { proxy in
                List {
                    ForEach(rows) { row in
                        queueItem(row).moveDisabled(filtering || selecting)
                    }.onMove { offsets, destination in
                        guard !filtering, !selecting else { return }
                        player.moveQueue(fromOffsets: offsets, toOffset: destination)
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .onChange(of: query) { selected = [] }
                .onChange(of: queue.map(\.id)) { selected = []; confirming = false }
                .animation(reduceMotion || filtering || rows.count > 300 ? nil : .easeInOut(duration: 0.2), value: rows.map(\.id))
                .overlay {
                    if rows.isEmpty {
                        ContentUnavailableView {
                            Label("队列中没有匹配的歌曲", systemImage: "magnifyingglass")
                        } actions: {
                            Button("清除筛选") { query = "" }
                        }
                    }
                }
                .task(id: ScrollRequest(query: query, revision: locateRevision,
                                        activeIndex: followCurrent && !filtering ? player.snapshot.index : nil)) {
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    if filtering {
                        if let first = rows.first { proxy.scrollTo(first.id, anchor: .top) }
                    } else if rows.indices.contains(player.snapshot.index) {
                        let target = rows[player.snapshot.index].id
                        proxy.scrollTo(target, anchor: .center)
                        // Correct estimated row heights after the drawer's 200 ms transition.
                        try? await Task.sleep(for: .milliseconds(locateRevision == 0 && !reduceMotion ? 280 : 100))
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
            }
        }
    }

    private func toggleSelection(_ index: Int) {
        if selected.contains(index) { selected.remove(index) }
        else { selected.insert(index) }
    }

    private func moveSelection(to destination: Int) {
        model.player.moveQueue(fromOffsets: selected, toOffset: destination)
        selected = []
    }

    private func queueItem(_ row: QueueRow) -> some View {
        let player = model.player
        let index = row.index, track = row.track
        let current = index == player.snapshot.index
        return HStack(spacing: 8) {
            if selecting {
                Button { toggleSelection(index) } label: {
                    Image(systemName: selected.contains(index) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected.contains(index) ? Color.accentColor : Color.secondary)
                }.buttonStyle(.plain).accessibilityLabel("选择第\(index + 1)首")
            } else if filtering && !current {
                Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Image(systemName: current ? "speaker.wave.2.fill" : "line.3.horizontal")
                    .frame(width: 18)
                    .accessibilityLabel(current ? "正在播放" : "拖动调整顺序")
            }
            Artwork(url: track.coverURL, radius: 6, seed: track.id, thumbnail: true)
                .frame(width: 34, height: 34)
            Button {
                if selecting { toggleSelection(index) }
                else { player.skip(to: index) }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).lineLimit(1)
                    Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain).help(track.title + " · " + track.artist)
            if !selecting { queueMenu(player, index: index, current: current) }
        }.padding(.vertical, 5)
        .listRowBackground(current ? colors.selection : Color.clear)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: current)
        .background { if index == 0 { OverlayScroller() } }
    }

    private func queueMenu(_ player: NativePlaybackEngine, index: Int, current: Bool) -> some View {
        ActionMenu(title: "队列操作") {
            Button("移到当前歌曲后") {
                player.moveQueue(fromOffsets: IndexSet(integer: index), toOffset: player.snapshot.index + 1)
            }.disabled(current || index == player.snapshot.index + 1)
            Button("移到队尾") {
                player.moveQueue(fromOffsets: IndexSet(integer: index), toOffset: player.snapshot.queue.count)
            }.disabled(index + 1 >= player.snapshot.queue.count)
            if !filtering {
                Divider()
                Button("上移") { player.moveQueue(from: index, to: index - 1) }.disabled(index == 0)
                Button("下移") { player.moveQueue(from: index, to: index + 1) }.disabled(index + 1 >= player.snapshot.queue.count)
            }
            Divider()
            Button("从队列移除", role: .destructive) { player.removeFromQueue(at: index) }
        }
    }
}

private extension DownloadJob {
    var sizeDescription: String {
        let size = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        if status == .completed { return size }
        return ByteCountFormatter.string(fromByteCount: received, countStyle: .file) + " / " + size
    }
}

struct DownloadProgressDetails: View {
    let job: DownloadJob
    let speed: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(job.total > 0 ? "正在下载  \(Int(min(job.fraction, 1) * 100))%" : "正在连接…")
                Spacer()
                if let speed {
                    Text(speed == 0 ? "0 KB/s" : ByteCountFormatter.string(fromByteCount: speed, countStyle: .file) + "/s")
                        .foregroundStyle(.tint)
                }
            }.font(.caption.monospacedDigit())
            if job.total > 0 {
                ProgressView(value: min(job.fraction, 1)).accessibilityLabel("下载进度")
                Text(job.sizeDescription).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct DownloadsView: View {
    @Bindable var model: AppModel
    var body: some View {
        if model.downloads.jobs.isEmpty { ContentUnavailableView("还没有下载", systemImage: "arrow.down.circle", description: Text("在歌曲菜单中选择「下载离线音频」。")) }
        else {
            MusicScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(DownloadManager.displayOrder(model.downloads.jobs)) { job in
                        HStack(spacing: 15) {
                            Artwork(url: job.track.coverURL).frame(width: 56, height: 56)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(job.track.title).font(.headline).lineLimit(1).help(job.track.title)
                                if job.status == .downloading {
                                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                                        DownloadProgressDetails(job: job, speed: model.downloads.bytesPerSecond(for: job.id))
                                    }
                                } else {
                                    Text(label(job.status))
                                        .font(.caption).foregroundStyle(job.status == .failed ? Color.red : .secondary)
                                    if let error = job.error, job.status == .failed {
                                        Text(error).lineLimit(2).help(error).font(.caption2).foregroundStyle(.secondary)
                                    } else if job.total > 0 {
                                        Text(job.sizeDescription).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Spacer()
                            if job.status == .completed { Button("播放") { model.play(job.track) } }
                            else if job.status == .downloading || job.status == .queued { Button("暂停") { model.downloads.pause(job.id) } }
                            else { Button(job.status == .failed ? "重试" : "继续") { model.downloads.resume(job.id) } }
                            ActionMenu(title: "下载操作") {
                                Button("加入播放队列") { model.player.enqueue(job.track) }
                                Divider()
                                Button(job.status == .completed ? "删除下载文件" : "移除任务并清理未完成的下载", role: .destructive) {
                                    model.downloads.remove(job.id)
                                }
                            }
                        }.padding(14).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 15))
                    }
                    if let error = model.downloads.errorMessage { Text(error).foregroundStyle(.red) }
                }.padding(.horizontal, 20).padding(.vertical, 12)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    Text("已完成 \(model.downloads.jobs.filter { $0.status == .completed }.count) / \(model.downloads.jobs.count)")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    let failures = model.downloads.jobs.filter { $0.status == .failed }.count
                    if failures > 0 {
                        Text("失败 \(failures)").font(.callout.monospacedDigit()).foregroundStyle(.red)
                    }
                    Spacer()
                    Button("全部暂停", systemImage: "pause") { model.downloads.pauseAll() }
                        .disabled(!model.downloads.jobs.contains { $0.status == .queued || $0.status == .downloading })
                    Button("继续全部", systemImage: "play") { model.downloads.resumeAll() }
                        .disabled(!model.downloads.jobs.contains { $0.canResume })
                        .help("继续已暂停的下载，并重试所有失败任务")
                }
                .padding(.horizontal, 20).padding(.vertical, 6)
            }
        }
    }
    private func label(_ status: DownloadStatus) -> String { switch status { case .queued: "等待下载"; case .downloading: "正在下载"; case .paused: "已暂停"; case .completed: "可离线播放"; case .failed: "下载失败" } }
}
struct HistoryView: View {
    @State private var query = ""
    private func changeDay(_ delta: Int) {
        if let day = Calendar.current.date(byAdding: .day, value: delta, to: model.historyDate ?? Date()) {
            model.selectHistoryDate(day)
        }
    }
    @Bindable var model: AppModel
    @State private var showAnnualListening = false
    @State private var showMix = false
    var body: some View {
        MusicScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Button("听歌洞察", systemImage: "chart.line.uptrend.xyaxis") { showMix = true }
                    Button("年度听歌报告", systemImage: "chart.bar") { showAnnualListening = true }
                }
                if let summary = model.summary {
                    HStack(spacing: 35) {
                        metric("累计收听", value: String(format: "%.1f 小时", summary.seconds / 3600))
                        metric("完整播放", value: "\(summary.completed) 次")
                        metric("收听天数", value: "\(summary.days.count) 天")
                    }
                    Text("收听热力图 · 最近一年").font(.headline)
                    Heatmap(days: summary.days, selectedDate: model.historyDate) { model.selectHistoryDate($0) }.frame(height: 110)
                    if model.section == .profile {
                        Text("常听排行榜").font(.title3.bold())
                        ForEach(Array(summary.ranking.enumerated()), id: \.offset) { index, entry in
                            HStack { TrackRow(model: model, track: entry.track, index: index + 1); Text(String(format: "%.0f 分钟", entry.seconds / 60)).font(.caption).foregroundStyle(.secondary).frame(width: 70) }
                        }
                    }
                }
                HStack {
                    Text(model.historyDate.map { $0.formatted(date: .abbreviated, time: .omitted) + " · 收听明细" } ?? "最近播放").font(.title3.bold())
                    Spacer()
                    Button { changeDay(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("前一天")
                    DatePicker("查看日期", selection: Binding(get: { model.historyDate ?? Date() }, set: { model.selectHistoryDate($0) }), displayedComponents: .date).labelsHidden().frame(width: 140)
                    Button { changeDay(1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("后一天").disabled(model.historyDate.map { Calendar.current.startOfDay(for: $0) >= Calendar.current.startOfDay(for: Date()) } ?? true)
                    if model.historyDate != nil { Button("返回最近播放") { model.selectHistoryDate(nil) } }
                }
                MusicSearchField(placeholder: model.historyDate == nil ? "搜索全部历史 · 歌名、歌手或 BV 号" : "搜索当天记录", text: $query)
                let searching = query.contains { !$0.isWhitespace }
                if searching {
                    HistoryMatches(model: model, date: model.historyDate, query: query).id(model.historyDate)
                } else if model.historyDate != nil {
                    if model.historyEvents.isEmpty && !model.busy { Text("这一天还没有收听记录。").foregroundStyle(.secondary) }
                    LazyVStack(alignment: .leading, spacing: 12) { ForEach(model.historyEvents) { event in
                        HStack {
                            Text(event.started, style: .time).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 70)
                            VStack(alignment: .leading) { Text(event.track.title); Text(event.track.artist).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text("收听 \(Int(event.seconds / 60)) 分 \(Int(event.seconds) % 60) 秒").font(.caption)
                            Button("播放") { model.player.setQueue([event.track]) }
                            Button("加入队列") {
                                model.notice = model.player.enqueue([event.track]) > 0 ? "已加入队列" : "歌曲已在队列中"
                            }
                        }
                    } }
                } else {
                    LazyVStack { ForEach(Array(model.tracks.enumerated()), id: \.element.id) { index, track in TrackRow(model: model, track: track, index: index + 1) } }
                }
                if model.hasMore && !searching {
                    HStack {
                        if let error = model.paginationError {
                            Label("后续记录加载失败", systemImage: "exclamationmark.circle")
                                .foregroundStyle(.secondary).help(error).accessibilityHint(error)
                        }
                        Button(model.busy ? "加载中…" : model.paginationError == nil ? "加载更多" : "重试") {
                            model.loadMore()
                        }.buttonStyle(MDButtonStyle()).disabled(model.busy)
                    }
                }
            }.padding(28)
        }
        .sheet(isPresented: $showMix) { ListeningMix(model: model) }
        .sheet(isPresented: $showAnnualListening) { AnnualListeningView(database: model.database) }
    }
    private func metric(_ label: String, value: String) -> some View { VStack(alignment: .leading, spacing: 7) { Text(value).font(.title.bold()); Text(label).font(.caption).foregroundStyle(.secondary) } }
}
struct Heatmap: View {
    @Environment(\.playbackColors) private var colors
    let days: [String: Double]
    var selectedDate: Date?
    var select: (Date) -> Void = { _ in }
    private var dayFormatter: DateFormatter {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd"; formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }
    var body: some View {
        GeometryReader { geometry in
            let formatter = dayFormatter
            let calendar = Calendar.current, end = calendar.startOfDay(for: Date())
            let start = calendar.date(byAdding: .day, value: -364, to: end)!
            let leading = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
            let columns = (leading + 365 + 6) / 7
            let width = max(2, min(12, geometry.size.width / CGFloat(columns) - 2))
            HStack(alignment: .top, spacing: 2) {
                ForEach(0..<columns, id: \.self) { week in
                    VStack(spacing: 3) {
                        ForEach(0..<7, id: \.self) { weekday in
                            let index = week * 7 + weekday - leading
                            if (0..<365).contains(index), let date = calendar.date(byAdding: .day, value: index, to: start) {
                                let seconds = days[formatter.string(from: date)] ?? 0
                                let color = seconds > 0 ? colors.accent.opacity(0.25 + min(0.75, seconds / 7200)) : Color.secondary.opacity(0.12)
                                Button { select(date) } label: {
                                    RoundedRectangle(cornerRadius: 2).fill(color)
                                        .overlay { if let selectedDate, calendar.isDate(date, inSameDayAs: selectedDate) { RoundedRectangle(cornerRadius: 2).stroke(colors.accent, lineWidth: 2) } }
                                }.buttonStyle(.plain).frame(width: width, height: 10)
                                    .help("\(formatter.string(from: date)) · 收听 \(Int(seconds / 60)) 分钟")
                                    .accessibilityLabel("\(formatter.string(from: date))，收听 \(Int(seconds / 60)) 分钟")
                            } else { Color.clear.frame(width: width, height: 10) }
                        }
                    }
                }
            }
        }.accessibilityLabel("最近一年收听热力图")
    }
}
struct ImportView: View {
    @Bindable var model: AppModel
    @State private var input = ""
    @State private var source = "netease"
    @State private var editing: Int?
    @State private var onlyIssues = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("导入外部歌单").font(.title2.bold()); Spacer(); Button("完成") { model.player.endPreview(); dismiss() } }
            HStack { Picker("来源", selection: $source) { Text("网易云音乐").tag("netease"); Text("QQ 音乐").tag("qq") }.frame(width: 170); MusicSearchField(placeholder: "歌单链接或 ID", text: $input); Button("读取") { Task { await model.beginImport(input: input, source: source) } }.disabled(model.importRunning || model.busy || input.isEmpty) }
            Text("自动搜索请求至少间隔 4 秒；连续 5 首无结果会暂停 5 分钟。退出保留进度，重试失败项会保留已有结果。").font(.caption).foregroundStyle(.secondary)
            if let job = model.importJob {
                HStack { Text("\(job.title) · \(job.cursor) / \(job.matches.count)").font(.headline); Spacer(); Toggle("只看待检查", isOn: $onlyIssues).toggleStyle(.checkbox); Button(model.importRunning ? "暂停" : "继续匹配") { model.importRunning ? model.pauseImport() : model.resumeImport() }.disabled(job.cursor >= job.matches.count); Button("保存歌单") { model.saveImport() }.disabled(model.importRunning || job.saved) }
                HStack {
                    Button("重试失败项") { model.retryFailedImport() }.disabled(model.importRunning || job.saved || !job.hasRetryableFailures)
                    if let reason = job.pauseReason { Text(reason).font(.caption).foregroundStyle(.orange) }
                }
                if let until = job.cooldownUntil, job.pauseReason != nil {
                    Text("可在 " + until.formatted(date: .omitted, time: .standard) + " 后继续或重试；不会自动重新发起请求。").font(.caption).foregroundStyle(.secondary)
                }
                ProgressView(value: Double(job.cursor), total: Double(max(1, job.matches.count)))
                MusicScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(job.matches.enumerated()), id: \.element.id) { index, match in
                            if !onlyIssues || (!match.reviewed && (match.score < 0.72 || match.track == nil)) {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack { Text("\(index + 1). \(match.song.title)").bold(); Text(match.song.artist).foregroundStyle(.secondary); Spacer(); Text(match.reviewed ? "已确认" : "\(Int(match.score * 100))% 匹配").foregroundStyle(match.score >= 0.72 || match.reviewed ? Color.secondary : .orange) }
                                    if let track = match.track { Text("→ \(track.title) · \(track.artist)").font(.caption).lineLimit(2) }
                                    else { Text(match.error ?? "等待匹配").font(.caption).foregroundStyle(.orange) }
                                    HStack {
                                        if let track = match.track { Button("试听") { model.player.preview(track) } }
                                        Menu("候选结果") { ForEach(Array(match.candidates.enumerated()), id: \.offset) { selected, track in Button(track.title) { model.importJob?.matches[index].selected = selected; model.importJob?.matches[index].reviewed = true; model.persistImport() } } }
                                        Button("重新搜索") { editing = index }
                                        Button("确认") { model.importJob?.matches[index].reviewed = true; model.persistImport() }.disabled(match.track == nil)
                                        Button("跳过") { model.importJob?.matches[index].selected = nil; model.importJob?.matches[index].reviewed = true; model.persistImport() }
                                    }.font(.caption).disabled(model.importRunning && index >= job.cursor)
                                }.padding(14).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                }
            } else { Spacer(); ContentUnavailableView("导入并检查匹配结果", systemImage: "square.and.arrow.down", description: Text("歌曲会匹配到 B 站音频，检查后保存到本地歌单。")); Spacer() }
        }.padding(24).frame(width: 790, height: 620).buttonStyle(MDButtonStyle())
            .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                if let editing, let job = model.importJob, job.matches.indices.contains(editing) {
                    ImportSearchView(api: model.api, song: job.matches[editing].song) { track in
                        if model.selectImportTrack(track, at: editing, jobID: job.id) {
                            self.editing = nil
                        }
                    } preview: { model.player.preview($0) }
                    .id(editing)
                }
            }.onDisappear { model.player.endPreview() }
    }
}


struct ImportSearchView: View {
    @Environment(\.playbackColors) private var colors
    let api: BilibiliClient
    let song: ExternalSong
    var select: (Track) -> Void
    var preview: (Track) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var submitted = ""
    @State private var generation = 0
    @State private var waitingUntil: ContinuousClock.Instant?
    @State private var searching = false
    @State private var searched = false
    @State private var candidates: [Track] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("重新搜索").font(.title2.bold())
                Text(song.title).foregroundStyle(.secondary).lineLimit(1).help(song.title)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.borderless)
            }
            HStack {
                MusicSearchField(placeholder: "歌名、歌手、B 站链接或 BV 号", text: $query).onSubmit { search() }
                Button("搜索") { search() }.buttonStyle(MDButtonStyle(prominent: true))
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack {
                Button("只搜歌名") { query = song.title; search() }
                Button("歌名和歌手") { query = song.title + " " + song.artist; search() }
                Spacer()
                if searching {
                    ProgressView().controlSize(.small)
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        if let waitingUntil, waitingUntil > .now {
                            let remaining = ContinuousClock.now.duration(to: waitingUntil)
                            Text("等待 \(remaining.components.seconds + 1) 秒后搜索")
                        } else {
                            Text("正在搜索…")
                        }
                    }.font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    Button("取消搜索") {
                        generation += 1
                        waitingUntil = nil
                        searching = false
                        searched = false
                    }.buttonStyle(.borderless)
                } else if !candidates.isEmpty { Text("\(candidates.count) 个结果").foregroundStyle(.secondary) }
            }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            if searched && !searching && error == nil && candidates.isEmpty {
                ContentUnavailableView("没有搜索结果", systemImage: "magnifyingglass", description: Text("尝试只搜歌名、减少关键词，或直接粘贴已找到的 B 站视频链接。"))
            } else {
                SourceCandidateList(candidates: candidates, select: select, preview: preview, song: song)
            }
        }.padding(22).frame(width: 690, height: 500)
            .buttonStyle(MDButtonStyle()).background(colors.backdrop)
            .onAppear { query = song.title + " " + song.artist; search() }
            .task(id: generation) { [request = generation] in
                guard searching, request == generation, !Task.isCancelled else { return }
                do {
                    let results = try await api.searchForImport(submitted) { deadline in
                        if request == generation && !Task.isCancelled { waitingUntil = deadline }
                    }
                    try Task.checkCancellation()
                    guard request == generation else { return }
                    candidates = results
                    searched = true
                    searching = false
                } catch {
                    guard !Task.isCancelled, request == generation else { return }
                    self.error = "搜索失败：" + error.localizedDescription
                    searched = true
                    searching = false
                }
            }
    }
    private func search() {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !searching || submitted != input else { return }
        waitingUntil = nil
        searched = false
        submitted = input
        candidates = []
        error = nil
        searching = true
        generation += 1
    }
}

struct SourceCandidateList: View {
    let candidates: [Track]
    let select: (Track) -> Void
    let preview: (Track) -> Void
    var song: ExternalSong? = nil

    var body: some View {
        MusicScrollView {
            LazyVStack(spacing: 2) {
                ForEach(candidates) { track in
                    HStack(spacing: 12) {
                        Artwork(url: track.coverURL, radius: 8).frame(width: 56, height: 42)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title).font(.body.weight(.medium)).lineLimit(2).help(track.title)
                            Text(track.artist).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if let song { SearchMatchBadge(song: song, track: track) }
                        if track.duration > 0 {
                            Text(MD.time(track.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Button { preview(track) } label: {
                            Label("试听", systemImage: "play.fill")
                        }.buttonStyle(.borderless)
                        Button("选择") { select(track) }
                    }.padding(.vertical, 8).padding(.trailing, 10)
                }
            }
        }.buttonStyle(MDButtonStyle())
    }
}

struct SelectableTrackList: View {
    private var menuOptions = TrackMenuOptions()
    @Bindable var model: AppModel
    let tracks: [Track]
    var selectionScope = ""
    let play: (Track) -> Void
    var editLocal: ((Track) -> Void)?
    var playlist: Playlist?
    var playlistMenu: AnyView? = nil
    var onCoverVisible: ((Bool) -> Void)?
    var onEnd: (() -> Void)?
    var onVisibleTrack: ((String) -> Void)? = nil
    @State private var firstVisibleID: String?
    @State private var coverVisible: Bool?
    @State private var durationSummary: (request: DurationRequest, value: PlaylistDuration)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: Set<String> = []
    @State private var replacement: TrackReplacement?

    var body: some View {
        let durationRequest = durationRequest
        VStack(spacing: 0) {
            if !selection.isEmpty {
                HStack {
                    Text("已选 \(selection.count) 首").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Menu("所选操作") { actions(selected(selection)) }
                        .menuStyle(.borderlessButton).fixedSize()
                }.padding(.horizontal, 20).padding(.vertical, 6)
            }
            List(selection: $selection) {
                if let playlist {
                    PlaylistCover(playlist: playlist, fallback: tracks.first?.coverURL, model: model,
                                  playlistMenu: playlistMenu, tracks: tracks,
                                  fullDuration: durationSummary?.request == durationRequest ? durationSummary?.value : nil)
                        .selectionDisabled().listRowSeparator(.hidden)
                        .id(VisibleSongFrames.coverID(playlist.id))
                        .background {
                            OverlayScroller()
                            rowPosition(VisibleSongFrames.coverID(playlist.id))
                        }
                }
                ForEach(IndexedSongs(tracks: tracks), id: \.track.id) { index, track in
                    MusicListRow(model: model, track: track, index: index + 1, play: { play(track) }) {
                        actions([track])
                    }
                    .modifier(PlaylistTrackReorder(model: model, target: track))
                    .onDrag {
                        let selectedTracks = selection.contains(track.id) && selection.count > 1 ? selected(selection) : []
                        return playlistTrackProvider(model.beginPlaylistTrackDrag(track, additional: selectedTracks))
                    }
                    .tag(track.id).id(track.id)
                    .background {
                        if index == 0 && playlist == nil { OverlayScroller() }
                        if onVisibleTrack != nil || onCoverVisible != nil || onEnd != nil { rowPosition(track.id) }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .coordinateSpace(name: "songListViewport")
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: VisibleSongFrames.self, value: [
                        VisibleSongFrames.viewportID: CGRect(origin: .zero, size: proxy.size)
                    ])
                }.allowsHitTesting(false)
            }
            .onPreferenceChange(VisibleSongFrames.self) { frames in
                // List may keep an offscreen cover alive. Use its actual bounds, not its lifecycle.
                guard let viewport = frames[VisibleSongFrames.viewportID] else { return }
                if let onEnd, model.hasMore, !model.busy,
                   VisibleSongFrames.nearEnd(of: tracks, frames: frames, height: viewport.height) { onEnd() }
                guard let id = VisibleSongFrames.first(in: frames, height: viewport.height), id != firstVisibleID else { return }
                firstVisibleID = id
                if let playlist {
                    let visible = id == VisibleSongFrames.coverID(playlist.id)
                    if coverVisible != visible {
                        coverVisible = visible
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { onCoverVisible?(visible) }
                    }
                }
                onVisibleTrack?(id)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                actions(selected(ids))
            } primaryAction: { ids in
                if ids.count == 1, let track = selected(ids).first { play(track) }
            }
        }
        .onChange(of: selectionScope) { _, _ in selection = [] }
        .onChange(of: tracks) { _, current in
            if !selection.isEmpty { selection.formIntersection(Set(current.lazy.map(\.id))) }
        }
        .task(id: durationRequest) {
            guard let durationRequest else { return }
            do {
                for try await summary in model.database.playlistDurations(playlistID: durationRequest.playlistID,
                                                                           filter: durationRequest.filter) {
                    guard !Task.isCancelled else { return }
                    durationSummary = (durationRequest, summary)
                }
            } catch {
                if !Task.isCancelled { durationSummary = nil }
            }
        }
        .sheet(item: $replacement, onDismiss: { model.player.endPreview() }) { value in
            SourceReplacementView(model: model, songID: value.id, original: value.track)
        }
    }

    private struct DurationRequest: Equatable {
        let playlistID: String
        let filter: PlaylistTrackFilter
    }

    private var durationRequest: DurationRequest? {
        guard let playlist, playlist.kind == "local" else { return nil }
        return DurationRequest(playlistID: playlist.id, filter: model.playlistFilter)
    }

    private func rowPosition(_ id: String) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(key: VisibleSongFrames.self,
                                   value: [id: proxy.frame(in: .named("songListViewport"))])
        }.allowsHitTesting(false)
    }

    private func selected(_ ids: Set<String>) -> [Track] {
        tracks.filter { ids.contains($0.id) }
    }

    @ViewBuilder private func actions(_ selected: [Track]) -> some View {
        if !selected.isEmpty {
            if selected.count == 1, let track = selected.first {
                Button("播放") { play(track) }
            }
            if menuOptions.next { Button("下一首播放") {
                if model.player.snapshot.queue.isEmpty { model.player.setQueue(selected) }
                else { for track in selected.reversed() { model.player.enqueue(track, next: true) } }
            } }
            if menuOptions.queue { Button("加入播放队列") { model.player.enqueue(selected) } }
            Menu("添加到歌单") {
                ForEach(model.localPlaylists) { playlist in
                    Button(playlist.title) { model.add(selected, to: playlist) }
                }
            }.disabled(model.localPlaylists.isEmpty)
            let downloadable = selected.filter { $0.source == "bilibili" }
            if menuOptions.download && !downloadable.isEmpty && !model.showingDownloads {
                Button("下载离线音频") { model.download(downloadable) }
            }
            if selected.count == 1, let track = selected.first { trackActions(track) }
        }
    }

    @ViewBuilder private func trackActions(_ track: Track) -> some View {
        if track.source == "bilibili" {
            let liked = (try? model.database.isLiked(trackID: track.id)) ?? false
            Button(liked ? "取消喜欢" : "标记喜欢") {
                do { try model.database.setLiked(!liked, track: track) }
                catch { model.message = error.localizedDescription }
            }
            if menuOptions.pages { Button("展开分 P") { model.expandPages(track) } }
            if let song = try? model.database.songIdentity(sourceID: track.id) {
                Button("替换音乐来源…") { replacement = TrackReplacement(id: song.id, track: track) }
            }
            if let url = URL(string: "https://www.bilibili.com/video/" + track.bvid) {
                Link("在 B 站打开", destination: url)
            }
        } else if track.source == "local" {
            if let editLocal { Button("编辑资料…") { editLocal(track) } }
            Button("重新关联原文件…") { model.chooseLocalAudio(relinking: track) }
        }
        if let playlist = model.openedPlaylist, playlist.kind == "local" {
            Divider()
            if model.canReorderPlaylist {
                Button("在歌单中上移") { move(track, in: playlist, forward: false) }
                Button("在歌单中下移") { move(track, in: playlist, forward: true) }
            }
            Button("从歌单移除", role: .destructive) { model.remove(track, from: playlist) }
        }
    }

    private func move(_ track: Track, in playlist: Playlist, forward: Bool) {
        do { try model.database.moveTrack(track.id, in: playlist.id, forward: forward); model.loadSection(restoringPages: model.page) }
        catch { model.message = error.localizedDescription }
    }
}

private struct TrackReplacement: Identifiable {
    let id: UUID
    let track: Track
}
// Keep identity tied to the track when sorted, without copying all tracks on every scroll.
private struct IndexedSongs: RandomAccessCollection {
    let tracks: [Track]
    var startIndex: Int { tracks.startIndex }
    var endIndex: Int { tracks.endIndex }
    subscript(position: Int) -> (index: Int, track: Track) { (position, tracks[position]) }
}

struct VisibleSongFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static let viewportID = "playlist-viewport"
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }

    static func coverID(_ playlistID: String) -> String { "playlist-cover:" + playlistID }

    // AppKit can materialize every row for accessibility while the scroll position stays at zero.
    static func nearEnd(of tracks: [Track], frames: [String: CGRect], height: CGFloat) -> Bool {
        guard height > 0 else { return false }
        return tracks.suffix(5).contains { track in
            guard let frame = frames[track.id] else { return false }
            return frame.height > 0 && frame.maxY > 0 && frame.minY < height
        }
    }

    static func first(in frames: [String: CGRect], height: CGFloat = .infinity) -> String? {
        guard height > 0 else { return nil }
        return frames.lazy.filter {
            $0.key != viewportID && $0.value.maxY > 0 && $0.value.minY < height && $0.value.height > 0
        }
            .min { $0.value.minY < $1.value.minY }?.key
    }
}

enum SongRowPlaybackStatus: Equatable {
    case other, paused, starting, playing

    init(trackID: String, currentID: String?, playing: Bool, requested: Bool) {
        if currentID != trackID { self = .other }
        else if playing { self = .playing }
        else if requested { self = .starting }
        else { self = .paused }
    }

    var canPause: Bool { self == .playing || self == .starting }

    var indicator: (symbol: String, label: String)? {
        switch self {
        case .other: nil
        case .paused: ("speaker.fill", "当前歌曲，已暂停")
        case .starting: ("ellipsis", "正在准备播放")
        case .playing: ("waveform", "正在播放")
        }
    }
}

private struct MusicListRow<Actions: View>: View {
    @Bindable var model: AppModel
    let track: Track
    let index: Int
    let play: () -> Void
    @ViewBuilder let actions: () -> Actions
    @Environment(\.playbackColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var liked = false

    var body: some View {
        let status = SongRowPlaybackStatus(trackID: track.id, currentID: model.player.currentTrack?.id,
                                           playing: model.player.isPlaying, requested: model.player.isPlaybackRequested)
        let current = status != .other
        HStack(spacing: 9) {
            Group {
                if let indicator = status.indicator {
                    Image(systemName: indicator.symbol)
                        .foregroundStyle(colors.accent)
                        .symbolEffect(.variableColor.iterative, isActive: status == .playing && !reduceMotion)
                        .accessibilityLabel(indicator.label)
                } else {
                    Text(String(index)).font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.65)
                }
            }.frame(width: 29)
            Artwork(url: track.coverURL, radius: 7, seed: track.id, thumbnail: true).frame(width: 38, height: 38)
                .overlay {
                    if hovered {
                        Button {
                            if current { model.player.toggle() } else { play() }
                        } label: {
                            Image(systemName: status.canPause ? "pause.fill" : "play.fill")
                                .foregroundStyle(.white).frame(width: 38, height: 38)
                                .background(.black.opacity(0.48), in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(.plain).accessibilityLabel(status.canPause ? "暂停" : "播放")
                            .help(status.canPause ? "暂停" : "播放")
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.body.weight(.medium))
                    .foregroundStyle(current ? colors.accent : Color.primary)
                    .lineLimit(1).help(track.title)
                Text(track.artist.nonEmpty ?? track.bvid).font(.caption)
                    .foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                if hovered {
                    Button { model.player.enqueue(track, next: true) } label: {
                        ToolIcon(symbol: "text.line.first.and.arrowtriangle.forward")
                    }.disabled(current).accessibilityLabel("下一首播放").help("下一首播放")
                    if track.source == "bilibili" {
                        Button {
                            do {
                                let next = try !model.database.isLiked(trackID: track.id)
                                try model.database.setLiked(next, track: track)
                                liked = next
                            } catch { model.message = error.localizedDescription }
                        } label: {
                            ToolIcon(symbol: liked ? "heart.fill" : "heart")
                                .foregroundStyle(liked ? colors.accent : Color.primary)
                        }.accessibilityLabel(liked ? "取消喜欢" : "标记喜欢").help(liked ? "取消喜欢" : "标记喜欢")
                    } else if !model.localPlaylists.isEmpty {
                        Menu {
                            ForEach(model.localPlaylists) { playlist in
                                Button(playlist.title) { model.add(track, to: playlist) }
                            }
                        } label: { ToolIcon(symbol: "plus") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden)
                            .accessibilityLabel("添加到歌单").help("添加到歌单")
                    }
                }
            }.buttonStyle(.plain).frame(width: 58)
            Text(track.duration > 0 && track.duration < Double(Int.max) ? MD.time(track.duration) : "–:––")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            ActionMenu(title: "歌曲操作", content: actions)
        }.padding(.horizontal, 5).padding(.vertical, 5)
            .background(hovered ? Color.primary.opacity(0.055) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
            .onHover { inside in
                hovered = inside
                if inside, track.source == "bilibili" {
                    liked = (try? model.database.isLiked(trackID: track.id)) ?? false
                }
            }
    }
}

struct TrackRow: View {
    private var menuOptions = TrackMenuOptions()
    @Bindable var model: AppModel
    let track: Track
    let index: Int
    @State private var replacementSongID: UUID?
    var body: some View {
        MusicListRow(model: model, track: track, index: index, play: { model.play(track) }) { actions }
            .onDrag { playlistTrackProvider(model.beginPlaylistTrackDrag(track, additional: [])) }
            .onTapGesture(count: 2) { model.play(track) }.contextMenu { actions }
            .sheet(isPresented: Binding(get: { replacementSongID != nil }, set: { if !$0 { replacementSongID = nil } }), onDismiss: { model.player.endPreview() }) {
                if let replacementSongID { SourceReplacementView(model: model, songID: replacementSongID, original: track) }
            }
    }
    private func move(in playlist: Playlist, forward: Bool) { do { try model.database.moveTrack(track.id, in: playlist.id, forward: forward); model.loadSection() } catch { model.message = error.localizedDescription } }
    @ViewBuilder private var actions: some View {
        Button("播放") { model.play(track) }
        if menuOptions.next { Button("下一首播放") { model.player.enqueue(track, next: true) } }
        if menuOptions.queue { Button("加入播放队列") { model.player.enqueue(track) } }
        Menu("添加到歌单") { ForEach(model.localPlaylists) { playlist in Button(playlist.title) { model.add(track, to: playlist) } } }
        if track.source == "bilibili" {
            if menuOptions.download { Button("下载离线音频") { model.download([track]) } }
            let liked = (try? model.database.isLiked(trackID: track.id)) ?? false
            Button(liked ? "取消喜欢" : "标记喜欢") {
                do { try model.database.setLiked(!liked, track: track) }
                catch { model.message = error.localizedDescription }
            }
            if menuOptions.pages { Button("展开分 P") { model.expandPages(track) } }
        } else if track.source == "local" { Button("重新关联原文件…") { model.chooseLocalAudio(relinking: track) } }
        if track.source == "bilibili", let song = try? model.database.songIdentity(sourceID: track.id) {
            Button("替换音乐来源…") { replacementSongID = song.id }
        }
        if track.source == "bilibili", let url = URL(string: "https://www.bilibili.com/video/" + track.bvid) { Link("在 B 站打开", destination: url) }
        if let playlist = model.openedPlaylist, playlist.kind == "local" { Divider()
            Button("在歌单中上移") { move(in: playlist, forward: false) }
            Button("在歌单中下移") { move(in: playlist, forward: true) }
            Button("从歌单移除", role: .destructive) { model.remove(track, from: playlist) } }
    }
}

struct PlaylistControls: View {
    @Bindable var model: AppModel
    let playlist: Playlist
    var playlistMenu: AnyView? = nil

    private var filtered: Bool {
        (playlist.kind == "local" || model.showingDownloads) && model.hasPlaylistFilters
    }
    private var whole: Bool {
        playlist.kind == "local" || model.showingDownloads || playlist.kind == "favorite"
            || (!model.hasMore && model.tracks.count >= playlist.count)
    }
    private var playTitle: String { filtered ? "播放筛选结果" : whole ? "播放全部" : "播放已加载" }
    private var downloadTitle: String {
        model.showingDownloads ? "管理下载" : filtered ? "下载筛选结果" : whole ? "下载全部" : "下载已加载歌曲"
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            controls(compact: false).fixedSize()
            controls(compact: true)
        }
    }

    private func controls(compact: Bool) -> some View {
        let playbackDisabled = model.busy || model.displayedTracks.isEmpty
        return HStack(spacing: compact ? 4 : 8) {
            Group {
                Button { model.playCollection() } label: {
                    if compact { Image(systemName: "play.fill") }
                    else { Label(playTitle, systemImage: "play.fill") }
                }.buttonStyle(MDButtonStyle(prominent: true))
                    .help(playTitle).accessibilityLabel(playTitle)
                Button { shuffle() } label: { ToolIcon(symbol: "shuffle") }
                    .buttonStyle(.plain)
                    .help(whole ? "随机播放" : "随机播放已加载歌曲")
                    .accessibilityLabel(whole ? "随机播放" : "随机播放已加载歌曲")
            }.disabled(playbackDisabled)
            Button {
                if model.showingDownloads { model.navigate(.downloads) }
                else { download() }
            } label: {
                ToolIcon(symbol: model.showingDownloads ? "arrow.down.circle.fill" : "arrow.down.circle")
            }.buttonStyle(.plain).help(downloadTitle).accessibilityLabel(downloadTitle)
                .disabled(!model.showingDownloads && playbackDisabled)
            playlistMenu
        }
    }

    private func shuffle() {
        do {
            let tracks = try model.collectionTracks()
            guard let first = tracks.indices.randomElement() else { return }
            if !model.player.snapshot.shuffled { model.player.toggleShuffle() }
            model.player.setQueue(tracks, index: first)
        } catch { model.message = error.localizedDescription }
    }

    private func download() {
        do {
            let tracks = try model.collectionTracks().filter { $0.source == "bilibili" }
            guard !tracks.isEmpty else { model.notice = "没有可下载的在线歌曲"; return }
            let before = model.downloads.jobs.count
            model.download(tracks)
            let count = model.downloads.jobs.count - before
            model.notice = count > 0 ? "已添加 \(count) 首到下载列表" : "这些歌曲已在下载列表中"
        } catch { model.message = error.localizedDescription }
    }
}

enum PlaylistTimeSummary {
    static func text(count: Int, tracks: [Track], hasMore: Bool, filtered: Bool,
                     fullDuration: PlaylistDuration? = nil) -> String {
        if let fullDuration {
            let prefix = filtered ? "筛选结果 " : ""
            return prefix + "\(fullDuration.trackCount) 首" + durationText(
                count: fullDuration.trackCount, knownCount: fullDuration.knownCount, seconds: fullDuration.seconds, partial: false
            )
        }

        let partial = hasMore || (!filtered && tracks.count < count)
        let prefix = filtered ? "筛选结果 " : partial ? "已加载 " : ""
        let countText = prefix + "\(tracks.count) 首" + (partial && !filtered && count > tracks.count ? " / 共 \(count) 首" : "")
        let known = tracks.reduce(into: (count: 0, seconds: 0.0)) { result, track in
            guard track.duration.isFinite, track.duration > 0 else { return }
            result.count += 1
            result.seconds += track.duration
        }
        return countText + durationText(count: tracks.count, knownCount: known.count, seconds: known.seconds, partial: partial)
    }

    private static func durationText(count: Int, knownCount: Int, seconds: Double, partial: Bool) -> String {
        guard count > 0 else { return "" }
        guard knownCount > 0, seconds < Double(Int.max) else { return " · 时长未知" }
        let duration = MD.time(seconds)
        if knownCount < count { return " · 已知时长 " + duration }
        return (partial ? " · 已加载时长 " : " · 总时长 ") + duration
    }
}

struct PlaylistCover: View {
    let playlist: Playlist
    var fallback: URL?
    var model: AppModel? = nil
    var playlistMenu: AnyView? = nil
    var tracks: [Track] = []
    var fullDuration: PlaylistDuration? = nil
    @Environment(\.playbackColors) private var colors
    @State private var expanded = false

    var body: some View {
        let compact = model?.playbackPanel != nil
        let side: CGFloat = compact ? 78 : 108
        HStack(spacing: compact ? 12 : 18) {
            PlaylistArtwork(model: model, playlist: playlist, fallback: fallback, radius: 14)
                .frame(width: side, height: side).shadow(color: .black.opacity(0.12), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 8) {
                if !compact {
                    Text(playlist.kind == "downloads" ? "离线音乐" : playlist.kind == "local" ? "我的歌单" : "B 站")
                        .font(.subheadline.bold()).foregroundStyle(colors.accent)
                }
                Text(playlist.title).font(compact ? .title3.bold() : .title.bold()).lineLimit(2).help(playlist.title)
                if let text = playlist.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    Button { expanded.toggle() } label: {
                        Text(text).lineLimit(expanded ? nil : 2).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                    }.buttonStyle(.plain).help(expanded ? "收起简介" : "展开简介")
                }
                if let model {
                    let filtered = model.hasPlaylistFilters
                    Text(PlaylistTimeSummary.text(count: playlist.count, tracks: tracks, hasMore: model.hasMore,
                                                  filtered: filtered, fullDuration: fullDuration))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    PlaylistControls(model: model, playlist: playlist, playlistMenu: playlistMenu)
                } else {
                    Text("\(playlist.count) 首").font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(compact ? 10 : 14).background(LinearGradient(colors: [colors.selection, colors.surface.opacity(0.5)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing),
                                  in: RoundedRectangle(cornerRadius: 19))
        .padding(.horizontal, 8).padding(.bottom, 10)
    }
}

struct PlaylistArtwork: View {
    let model: AppModel?
    let playlist: Playlist
    var fallback: URL? = nil
    var radius: CGFloat = 10

    var body: some View {
        if let image = model?.playlistCover(for: playlist) {
            Color.clear
                .overlay {
                    Image(nsImage: image).resizable().scaledToFill()
                }
                .clipShape(RoundedRectangle(cornerRadius: radius))
                .accessibilityHidden(true)
        } else {
            Artwork(url: playlist.coverURL ?? fallback, radius: radius, seed: playlist.id)
        }
    }
}

struct PlaylistOrganizationMenu: View {
    let model: AppModel
    let playlist: Playlist

    var body: some View {
        Button(model.playlistOrganization.pinned.contains(playlist.id) ? "取消置顶" : "置顶歌单") {
            model.togglePin(for: playlist)
        }
        if !model.playlistFolders.isEmpty {
            let folderID = model.playlistOrganization.folderAssignments[playlist.id]
            Menu("移动到文件夹") {
                Button("未分组") { model.placePlaylist(playlist, in: nil) }.disabled(folderID == nil)
                ForEach(model.playlistFolders) { folder in
                    Button(folder.name) { model.placePlaylist(playlist, in: folder) }.disabled(folderID == folder.id)
                }
            }
        }
        Divider()
        Button("更换封面…") { model.choosePlaylistCover(for: playlist) }
        if model.playlistOrganization.coverFiles[playlist.id] != nil {
            Button("恢复默认封面") { model.resetPlaylistCover(for: playlist) }
        }
    }
}

struct PlaylistFilterMenu: View {
    let model: AppModel
    @State private var presented = false
    @State private var artist = ""
    @State private var duration: PlaylistTrackFilter.Duration = .any
    @State private var added: PlaylistAddedFilter = .any

    var body: some View {
        let active = !model.playlistArtist.isEmpty || model.playlistDuration != .any || model.playlistAdded != .any
        Button {
            artist = model.playlistArtist
            duration = model.playlistDuration
            added = model.playlistAdded
            presented = true
        } label: {
            Label("筛选", systemImage: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .buttonStyle(.borderless)
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 14) {
                TextField("歌手", text: $artist, prompt: Text("输入歌手名称"))
                    .onSubmit(apply)
                Picker("时长", selection: $duration) {
                    ForEach(PlaylistTrackFilter.Duration.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if !model.showingDownloads {
                    Picker("加入日期", selection: $added) {
                        ForEach(PlaylistAddedFilter.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
                HStack {
                    Button("清除筛选") { model.clearPlaylistFilters(); presented = false }
                        .disabled(!model.hasPlaylistFilters)
                    Spacer()
                    Button("应用", action: apply).keyboardShortcut(.defaultAction)
                }
            }.padding(16).frame(width: 280)
        }
    }

    private func apply() {
        model.setPlaylistFilters(artist: artist, duration: duration, added: added)
        presented = false
    }
}

private let playlistTrackDragType = UTType(exportedAs: "com.bbplayer.macos.playlist-track", conformingTo: .data)

func playlistTrackProvider(_ id: UUID) -> NSItemProvider {
    let provider = NSItemProvider()
    let data = Data(id.uuidString.utf8)
    provider.registerDataRepresentation(forTypeIdentifier: playlistTrackDragType.identifier, visibility: .ownProcess) { completion in
        completion(data, nil)
        return nil
    }
    return provider
}

private func receivePlaylistTrack(_ providers: [NSItemProvider], perform: @escaping @MainActor (UUID) -> Void) -> Bool {
    guard let provider = providers.first, providers.count == 1,
          provider.hasItemConformingToTypeIdentifier(playlistTrackDragType.identifier) else { return false }
    provider.loadDataRepresentation(forTypeIdentifier: playlistTrackDragType.identifier) { data, _ in
        guard let data, data.count == 36, let text = String(data: data, encoding: .utf8),
              let id = UUID(uuidString: text) else { return }
        Task { @MainActor in perform(id) }
    }
    return true
}

extension View {
    func playlistTrackDrop(model: AppModel, playlist: Playlist) -> some View {
        modifier(PlaylistSidebarDrop(model: model, playlist: playlist))
    }
}

private struct PlaylistSidebarDrop: ViewModifier {
    let model: AppModel
    let playlist: Playlist
    @State private var targeted = false

    @ViewBuilder func body(content: Content) -> some View {
        if playlist.kind == "local" {
            content
                .overlay {
                    if targeted {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    PlaylistDropTarget(model: model, playlist: playlist, targeted: $targeted)
                }
        } else {
            content
        }
    }
}

private struct PlaylistDropTarget: NSViewRepresentable {
    let model: AppModel
    let playlist: Playlist
    @Binding var targeted: Bool

    func makeNSView(context: Context) -> Target {
        let view = Target()
        view.registerForDraggedTypes([Target.type])
        return view
    }

    func updateNSView(_ view: Target, context: Context) {
        view.accepts = { model.canDropPlaylistTrack(on: playlist) }
        view.highlight = { targeted = $0 }
        view.receive = { model.addDraggedTracks($0, to: playlist) }
    }

    final class Target: NSView {
        static let type = NSPasteboard.PasteboardType(playlistTrackDragType.identifier)
        var accepts: () -> Bool = { false }
        var highlight: (Bool) -> Void = { _ in }
        var receive: (UUID) -> Void = { _ in }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard sender.draggingSource != nil, accepts() else { return [] }
            highlight(true)
            return .copy
        }

        override func draggingExited(_ sender: NSDraggingInfo?) { highlight(false) }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            defer { highlight(false) }
            guard sender.draggingSource != nil, accepts(),
                  let data = sender.draggingPasteboard.data(forType: Self.type), data.count == 36,
                  let id = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { return false }
            receive(id)
            return true
        }
    }
}

private struct PlaylistTrackReorder: ViewModifier {
    let model: AppModel
    let target: Track
    @State private var side: Bool?

    @ViewBuilder func body(content: Content) -> some View {
        if model.canReorderPlaylist {
            content
                .overlay(alignment: side == true ? .bottom : .top) {
                    if side != nil {
                        Capsule().fill(Color.accentColor).frame(height: 2)
                            .allowsHitTesting(false)
                    }
                }
                .onDrop(of: [playlistTrackDragType], delegate: ReorderDrop(
                    model: model, target: target, side: $side
                ))
        } else {
            content
        }
    }
}

private struct ReorderDrop: DropDelegate {
    let model: AppModel
    let target: Track
    // MusicListRow uses 38 pt artwork and 5 pt vertical insets.
    private let rowHeight: CGFloat = 48
    @Binding var side: Bool?

    func validateDrop(info: DropInfo) -> Bool { model.canReorderPlaylistTrack(relativeTo: target) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let after = info.location.y >= rowHeight / 2
        if side != after { side = after }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { side = nil }

    func performDrop(info: DropInfo) -> Bool {
        side = nil
        let after = info.location.y >= rowHeight / 2
        return receivePlaylistTrack(info.itemProviders(for: [playlistTrackDragType])) {
            model.reorderDraggedTrack($0, relativeTo: target, after: after)
        }
    }
}
