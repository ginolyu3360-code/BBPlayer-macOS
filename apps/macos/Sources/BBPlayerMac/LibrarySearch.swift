import BBPlayerCore
import SwiftUI

enum PlaylistGridOrder: String, CaseIterable {
    case original = "默认顺序"
    case name = "标题"
    case largest = "歌曲最多"
    case smallest = "歌曲最少"
    case reverseName = "标题倒序"

    func results(_ lists: [Playlist], matching query: String) -> [Playlist] {
        let filtered = lists.filter { QuickAction.matches(query, in: $0.title + " " + ($0.summary ?? "")) }
        switch self {
        case .original: return filtered
        case .name: return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .largest: return filtered.sorted { $0.count > $1.count }
        case .smallest: return filtered.sorted { $0.count < $1.count }
        case .reverseName: return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedDescending }
        }
    }
}

struct LyricFinder: View {
    let lines: [LyricLine]
    let select: (LyricLine) -> Void
    @State private var query = ""
    @FocusState private var focused: Bool
    @State private var cursor = 0

    static func matches(_ lines: [LyricLine], query: String) -> [Int] {
        lines.indices.filter { i in
            let line = lines[i]
            return QuickAction.matches(query, in: [line.text, line.translation, line.romanization].compactMap { $0 }.joined(separator: " "))
        }
    }

    var body: some View {
        let hits = Self.matches(lines, query: query)
        VStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("查找原文、翻译或罗马音", text: $query)
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { if hits.indices.contains(cursor) { select(lines[hits[cursor]]) } }
                Text(hits.isEmpty ? "0 句" : "\(cursor + 1) / \(hits.count) 句").monospacedDigit().foregroundStyle(.secondary)
            }.searchSurface(focused: focused)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(hits.indices, id: \.self) { offset in
                            let i = hits[offset]
                            let line = lines[i]
                            Button { select(line) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(MD.time(line.start)).monospacedDigit().foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading) {
                                        Text(line.text)
                                        if let translation = line.translation { Text(translation).foregroundStyle(.secondary) }
                                        if let romanization = line.romanization { Text(romanization).foregroundStyle(.secondary) }
                                    }
                                    Spacer()
                                }.padding(8).contentShape(Rectangle())
                                    .background(offset == cursor ? Color.accentColor.opacity(0.14) : .clear,
                                                in: RoundedRectangle(cornerRadius: 8))
                            }.buttonStyle(.plain).id(offset)
                                .accessibilityAddTraits(offset == cursor ? .isSelected : [])
                        }
                    }
                }.id(query)
                .overlay { if hits.isEmpty { Text("没有匹配的歌词").foregroundStyle(.secondary) } }
                .onChange(of: hits) { cursor = 0 }
                .onChange(of: cursor) { proxy.scrollTo(cursor) }
            }
            Text("↑ ↓ 选择 · 回车或点击跳转并跟随歌词").font(.caption).foregroundStyle(.secondary)
        }.padding(14).frame(width: 350, height: 320)
        .onAppear { focused = true }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard !hits.isEmpty, (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return .ignored }
            cursor = WallIndex.destination(cursor, delta: press.key == .upArrow ? -1 : 1, count: hits.count)
            return .handled
        }
    }
}
