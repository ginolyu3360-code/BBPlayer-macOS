import BBPlayerCore
import SwiftUI

struct ListeningMix: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var days = 30
    @State private var mode = Mode.frequent
    @State private var result: ListeningWindow?
    @State private var failure: String?
    @State private var message = ""
    @State private var revision = 0
    @State private var rules: [ListeningRule] = []
    @State private var selectedRule: ListeningRule?
    @State private var editing: ListeningRule?
    @State private var confirmDelete = false
    @State private var ruleError: String?

    private var period: Int { selectedRule?.days ?? days }

    private enum Mode: String, CaseIterable {
        case frequent = "常听排行"
        case repeats = "反复听"
        case overlooked = "近期没听"
    }

    private var entries: [ListeningWindow.Entry] {
        guard let result else { return [] }
        if let selectedRule { return selectedRule.entries(in: result) }
        switch mode {
        case .frequent: return result.ranking
        case .repeats: return result.ranking.filter { $0.plays > 1 }.sorted { $0.plays > $1.plays }
        case .overlooked: return []
        }
    }

    var body: some View {
        let ranking = entries
        let songs = selectedRule == nil && mode == .overlooked ? (result?.overlooked ?? []) : ranking.map(\.track)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("智能歌单与听歌洞察").font(.title2.bold())
                Spacer()
                if let selectedRule {
                    Text("近 \(selectedRule.days) 天").foregroundStyle(.secondary)
                } else {
                    Picker("统计时段", selection: $days) {
                        ForEach([7, 30, 90], id: \.self) { Text("近 \($0) 天").tag($0) }
                    }.labelsHidden().frame(width: 110)
                }
                Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("刷新统计")
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let result {
                HStack(spacing: 24) {
                    metric("收听时长", duration(result.seconds))
                    metric("对比此前 \(period) 天", change(result))
                    metric("听过歌曲", "\(result.ranking.count) 首")
                    metric("完整播放", "\(result.completed) 次")
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                ruleControls
                if let ruleError { Text(ruleError).font(.caption).foregroundStyle(.red) }
                List {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, track in
                        HStack {
                            Text("\(index + 1)").monospacedDigit().frame(minWidth: 22)
                            Artwork(url: track.coverURL, radius: 5, seed: track.id, thumbnail: true).frame(width: 34, height: 34)
                            VStack(alignment: .leading) {
                                Text(track.title).lineLimit(1)
                                Text(track.artist).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if ranking.indices.contains(index), let selectedRule {
                                Text("\(ranking[index].plays) 次 · " + duration(ranking[index].seconds)).monospacedDigit()
                                    .help(selectedRule.summary)
                            } else if ranking.indices.contains(index), mode == .frequent {
                                Text(duration(ranking[index].seconds)).monospacedDigit()
                            } else if ranking.indices.contains(index), mode == .repeats {
                                Text("\(ranking[index].plays) 次")
                            }
                        }.padding(.vertical, 3)
                    }
                }.overlay { if songs.isEmpty { Text("这个时段没有符合条件的歌曲").foregroundStyle(.secondary) } }
                HStack {
                    Text(message.isEmpty ? "\(songs.count) 首" : message).font(.callout).lineLimit(1)
                    Spacer()
                    Button("存为普通歌单") {
                        let title = selectedRule?.name ?? "近 \(days) 天 · \(mode.rawValue)"
                        if model.createPlaylist(title, tracks: songs) { message = "已保存 \(songs.count) 首" }
                    }
                    Button("加入队列") { message = "已加入 \(model.player.enqueue(songs)) 首" }
                    Button("播放全部") { model.player.setQueue(songs); dismiss() }.buttonStyle(.borderedProminent)
                }.disabled(songs.isEmpty || model.isRestoringLibrary)
            } else if let failure {
                ContentUnavailableView("读取失败", systemImage: "exclamationmark.circle", description: Text(failure))
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .padding(20).frame(width: 600, height: 500)
        .onChange(of: mode) { _, _ in message = "" }
        .onChange(of: selectedRule) { _, _ in message = "" }
        .onAppear {
            do { rules = try model.database.state([ListeningRule].self, key: ListeningRule.storageKey) ?? [] }
            catch { ruleError = error.localizedDescription }
        }
        .sheet(item: $editing) { draft in
            ListeningRuleEditor(rule: draft) { rule in
                var updated = rules
                if let index = updated.firstIndex(where: { $0.id == rule.id }) { updated[index] = rule }
                else { updated.append(rule) }
                try persist(updated)
                selectedRule = rule
            }
        }
        .alert("删除这条规则？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("删除规则", role: .destructive) {
                do {
                    try persist(rules.filter { $0.id != selectedRule?.id })
                    selectedRule = nil
                } catch { ruleError = error.localizedDescription }
            }
        } message: { Text("不会删除歌曲、收听记录或另存的普通歌单。") }
        .task(id: [period, revision]) {
            result = nil; failure = nil; message = ""
            let database = model.database, interval = period
            do {
                let value = try await Task.detached(priority: .userInitiated) { try database.listeningWindow(days: interval) }.value
                if !Task.isCancelled { result = value }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    private func persist(_ updated: [ListeningRule]) throws {
        guard !model.isRestoringLibrary else { throw APIError.unavailable("资料正在恢复") }
        try model.database.saveState(updated, key: ListeningRule.storageKey)
        rules = updated
        ruleError = nil
    }

    private var ruleControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let selectedRule {
                    Button("返回预设") { self.selectedRule = nil }
                    Text(selectedRule.name).bold().lineLimit(1)
                    Spacer()
                    Button("编辑规则") { editing = selectedRule }
                } else {
                    Picker("智能歌单", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                }
                Menu("我的规则") {
                    Button("新建规则") { editing = ListeningRule(days: period) }
                    Divider()
                    ForEach(rules) { rule in
                        Button("\(rule.name) · \(rule.days) 天") { selectedRule = rule }
                    }
                    if selectedRule != nil {
                        Divider()
                        Button("删除当前规则", role: .destructive) { confirmDelete = true }
                    }
                }.frame(width: 110)
            }
            Text(selectedRule?.summary ?? (mode == .overlooked ? "本地歌单中近 \(days) 天未播放的歌曲，含从未播放的歌曲。" :
                 mode == .repeats ? "近 \(days) 天播放至少两次的歌曲，按次数排列。" : "按近 \(days) 天实际收听时长排列。"))
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.headline.monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func duration(_ seconds: Double) -> String {
        if seconds < 60 { return "\(Int(seconds)) 秒" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟" }
        return String(format: "%.1f 小时", seconds / 3600)
    }

    private func change(_ result: ListeningWindow) -> String {
        guard result.previousSeconds > 0 else { return "暂无基准" }
        return String(format: "%+.1f%%", (result.seconds / result.previousSeconds - 1) * 100)
    }
}
