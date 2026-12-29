import SwiftUI

enum HomeSection: String, CaseIterable, Codable, Identifiable {
    case current, resume, recent, playlists, likes, discovery, additions
    var id: String { rawValue }
    var title: String {
        switch self {
        case .current: "当前播放"
        case .resume: "继续收听"
        case .recent: "最近播放"
        case .playlists: "歌单"
        case .likes: "最近收藏"
        case .discovery: "随机发现"
        case .additions: "最近添加"
        }
    }
}

struct HomeLayout: Codable {
    static let key = "music-home-layout-v1"
    var order = HomeSection.allCases
    var hidden = Set<HomeSection>()
    var playlistSource: HomePlaylistSource?

    init() {}
    init(data: Data) {
        guard let saved = try? JSONDecoder().decode(Self.self, from: data) else { return }
        var seen = Set<HomeSection>()
        order = (saved.order + HomeSection.allCases).filter { seen.insert($0).inserted }
        playlistSource = saved.playlistSource
        hidden = saved.hidden.count == order.count ? [] : saved.hidden
    }
    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
}

enum HomePlaylistSource: String, Codable, CaseIterable {
    case automatic = "优先常听"
    case pinned = "仅置顶"
    case all = "全部歌单"
}

enum GridDensity: String, CaseIterable {
    case small = "紧凑"
    case medium = "标准"
    case large = "宽松"
    static let key = "playlist-density"
    var size: CGFloat {
        switch self {
        case .small: 112
        case .medium: 140
        case .large: 184
        }
    }
}

struct HomeLayoutEditor: View {
    @Binding var data: Data
    @Environment(\.dismiss) private var dismiss
    @State private var layout = HomeLayout()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("首页布局").font(.title2.bold())
            Text("拖动排序，取消勾选可隐藏。没有内容的模块会自动收起。")
                .foregroundStyle(.secondary).font(.callout)
            List {
                ForEach(layout.order) { section in
                    let index = layout.order.firstIndex(of: section) ?? 0
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                        Toggle(section.title, isOn: Binding(
                            get: { !layout.hidden.contains(section) },
                            set: { enabled in
                                if enabled { layout.hidden.remove(section) }
                                else { layout.hidden.insert(section) }
                            }))
                            .toggleStyle(.checkbox)
                            .disabled(!layout.hidden.contains(section) && layout.hidden.count == layout.order.count - 1)
                        Spacer()
                        Button { move(section, by: -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(index == 0).accessibilityLabel("上移" + section.title)
                        Button { move(section, by: 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(index == layout.order.count - 1).accessibilityLabel("下移" + section.title)
                    }.padding(.vertical, 5).buttonStyle(.borderless)
                }.onMove { layout.order.move(fromOffsets: $0, toOffset: $1) }
            }
            Picker("首页歌单", selection: Binding(
                get: { layout.playlistSource ?? .automatic },
                set: { layout.playlistSource = $0 }
            )) {
                ForEach(HomePlaylistSource.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).disabled(layout.hidden.contains(.playlists))
            HStack {
                Button("恢复默认") { layout = HomeLayout() }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存布局") { data = layout.data; dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 430, height: 470)
        .onAppear { layout = HomeLayout(data: data) }
    }

    private func move(_ section: HomeSection, by delta: Int) {
        guard let index = layout.order.firstIndex(of: section), layout.order.indices.contains(index + delta) else { return }
        layout.order.swapAt(index, index + delta)
    }
}
