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

    private enum Mode: String, CaseIterable {
        case frequent = "常听排行"
        case repeats = "反复听"
        case overlooked = "近期没听"
    }

    private var entries: [ListeningWindow.Entry] {
        guard let result else { return [] }
        switch mode {
        case .frequent: return result.ranking
        case .repeats: return result.ranking.filter { $0.plays > 1 }.sorted { $0.plays > $1.plays }
        case .overlooked: return []
        }
    }

    var body: some View {
        let ranking = entries
        let songs = mode == .overlooked ? (result?.overlooked ?? []) : ranking.map(\.track)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("智能歌单与听歌洞察").font(.title2.bold())
                Spacer()
                Picker("统计时段", selection: $days) {
                    ForEach([7, 30, 90], id: \.self) { Text("近 \($0) 天").tag($0) }
                }.labelsHidden().frame(width: 110)
                Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("刷新统计")
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let result {
                HStack(spacing: 24) {
                    metric("收听时长", duration(result.seconds))
                    metric("对比此前 \(days) 天", change(result))
                    metric("听过歌曲", "\(result.ranking.count) 首")
                    metric("完整播放", "\(result.completed) 次")
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                Picker("智能歌单", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                Text(mode == .overlooked ? "本地歌单中近 \(days) 天未播放的歌曲，含从未播放的歌曲。" :
                     mode == .repeats ? "近 \(days) 天播放至少两次的歌曲，按次数排列。" : "按近 \(days) 天实际收听时长排列。")
                    .font(.callout).foregroundStyle(.secondary)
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
                            if mode == .frequent {
                                Text(duration(ranking[index].seconds)).monospacedDigit()
                            } else if mode == .repeats {
                                Text("\(ranking[index].plays) 次")
                            }
                        }.padding(.vertical, 3)
                    }
                }.overlay { if songs.isEmpty { Text("这个时段没有符合条件的歌曲").foregroundStyle(.secondary) } }
                HStack {
                    Text(message.isEmpty ? "\(songs.count) 首" : message).font(.callout).lineLimit(1)
                    Spacer()
                    Button("存为普通歌单") {
                        let title = "近 \(days) 天 · \(mode.rawValue)"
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
        .task(id: [days, revision]) {
            result = nil; failure = nil; message = ""
            let database = model.database, period = days
            do {
                let value = try await Task.detached(priority: .userInitiated) { try database.listeningWindow(days: period) }.value
                if !Task.isCancelled { result = value }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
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
