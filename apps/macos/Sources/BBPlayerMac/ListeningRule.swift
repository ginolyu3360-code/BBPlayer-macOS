import BBPlayerCore
import SwiftUI

struct ListeningRule: Codable, Equatable, Identifiable {
    enum Order: String, Codable, CaseIterable {
        case time = "收听时长"
        case plays = "播放次数"
        case title = "歌曲名称"
    }

    static let storageKey = "listening-rules-v1"
    var id = UUID()
    var name = ""
    var days = 30
    var keyword = ""
    var minimumPlays = 1
    var minimumSeconds = 0
    var order = Order.time
    var limit = 0

    func matches(_ entry: ListeningWindow.Entry) -> Bool {
        entry.plays >= minimumPlays && entry.seconds >= Double(minimumSeconds)
            && QuickAction.matches(keyword, in: entry.track.title + " " + entry.track.artist)
    }

    func entries(in window: ListeningWindow) -> [ListeningWindow.Entry] {
        let rows = window.ranking.filter(matches).sorted { a, b in
            switch order {
            case .time: return a.seconds > b.seconds
            case .plays: return a.plays > b.plays
            case .title: return a.track.title.localizedStandardCompare(b.track.title) == .orderedAscending
            }
        }
        return limit > 0 ? Array(rows.prefix(limit)) : rows
    }

    var summary: String {
        var parts = ["至少 \(minimumPlays) 次"]
        if !keyword.isEmpty { parts.append(keyword) }
        if minimumSeconds > 0 { parts.append("累计 ≥ \(minimumSeconds) 秒") }
        parts.append("按" + order.rawValue)
        if limit > 0 { parts.append("前 \(limit) 首") }
        return parts.joined(separator: " · ")
    }
}

struct ListeningRuleEditor: View {
    @State var rule: ListeningRule
    let save: (ListeningRule) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("智能歌单规则").font(.title2.bold())
            Text("每次打开或刷新时，从所选时段的收听记录中找出同时满足以下条件的歌曲。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("规则名称", text: $rule.name, prompt: Text("例如：本月通勤"))
                TextField("歌名或歌手", text: $rule.keyword, prompt: Text("可选，多个关键词用空格分开"))
                Picker("统计范围", selection: $rule.days) {
                    ForEach([7, 30, 90], id: \.self) { Text("近 \($0) 天").tag($0) }
                }
                Stepper("至少播放 \(rule.minimumPlays) 次", value: $rule.minimumPlays, in: 1...100)
                Picker("累计收听", selection: $rule.minimumSeconds) {
                    Text("不限").tag(0)
                    ForEach([30, 60, 180, 300, 600, 1800], id: \.self) { Text("至少 \($0) 秒").tag($0) }
                }
                Picker("排序", selection: $rule.order) {
                    ForEach(ListeningRule.Order.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("数量", selection: $rule.limit) {
                    Text("全部").tag(0)
                    ForEach([10, 25, 50, 100], id: \.self) { Text("前 \($0) 首").tag($0) }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存规则") {
                    rule.name = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    rule.keyword = rule.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
                    do { try save(rule); dismiss() }
                    catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
                    .disabled(rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(22).frame(width: 410)
    }
}
