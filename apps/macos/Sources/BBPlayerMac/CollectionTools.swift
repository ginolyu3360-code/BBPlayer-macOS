import BBPlayerCore
import SwiftUI

struct LocalReview: Sendable {
    var missing: [Track] = []
    var similar: [Track] = []
    var retained: [Track] = []

    init(_ tracks: [Track]) {
        var groups: [String: [Track]] = [:]
        for track in tracks {
            guard let url = try? LocalMusic.resolve(track), url.isFileURL else { missing.append(track); continue }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard FileManager.default.isReadableFile(atPath: url.path),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                missing.append(track)
                continue
            }
            let key = [track.title, track.artist].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.joined(separator: "\n")
            let group = groups[key, default: []]
            if let first = group.first(where: { abs($0.duration - track.duration) <= 2 }) {
                if !similar.contains(where: { $0.id == first.id }) { similar.append(first) }
                similar.append(track)
            } else {
                groups[key, default: []].append(track)
                retained.append(track)
            }
        }
    }
}

struct LocalReviewPanel: View {
    let model: AppModel
    let tracks: [Track]
    @State private var review: LocalReview?
    @State private var name = "本地音乐精选"
    @State private var selected = Set<String>()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("检查本地音乐").font(.title2.bold())
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let review {
                Text("无法访问 \(review.missing.count) 首 · 疑似重复 \(review.similar.count) 首 · 已选 \(selected.count) 首")
                Text("同名、同歌手且时长相差不超过两秒时，默认选第一首。仅创建歌单，原文件和曲库记录不变。")
                    .font(.caption).foregroundStyle(.secondary)
                List {
                    if !review.missing.isEmpty {
                        Section("无法访问") {
                            ForEach(review.missing) { track in
                                HStack {
                                    Text(track.title).lineLimit(1)
                                    Spacer()
                                    Button("重新关联") { dismiss(); model.chooseLocalAudio(relinking: track) }
                                }
                            }
                        }
                    }
                    if !review.similar.isEmpty { Section("疑似重复") { rows(review.similar) } }
                    Section("其他可用歌曲") {
                        let ids = Set(review.similar.map(\.id))
                        rows(review.retained.filter { !ids.contains($0.id) })
                    }
                }
                HStack {
                    TextField("新歌单名称", text: $name)
                    Button("另存为歌单") {
                        if model.createPlaylist(name, tracks: tracks.filter { selected.contains($0.id) }) { dismiss() }
                    }.disabled(selected.isEmpty || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isRestoringLibrary)
                }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.padding(20).frame(width: 525, height: 450)
        .task {
            let input = tracks
            let result = await Task.detached { LocalReview(input) }.value
            selected = Set(result.retained.map(\.id))
            review = result
        }
    }

    private func rows(_ items: [Track]) -> some View {
        ForEach(items) { track in
            Toggle(isOn: Binding(get: { selected.contains(track.id) }, set: { enabled in
                if enabled { selected.insert(track.id) } else { selected.remove(track.id) }
            })) {
                VStack(alignment: .leading) {
                    Text(track.title + " · " + track.artist).lineLimit(1)
                    Text(MD.time(track.duration) + "  " + (track.localFileURL?.lastPathComponent ?? ""))
                        .foregroundStyle(.secondary).font(.caption)
                }
            }.toggleStyle(.checkbox).help(track.localFileURL?.path ?? track.title)
        }
    }
}

struct WallIndex: Sendable {
    let artists: [String]
    let all: [Track]
    private let byArtist: [String: [Track]]

    init(_ tracks: [Track]) {
        var unique = Set<URL>()
        var grouped: [String: [Track]] = [:]
        var artistCovers: [String: Set<URL>] = [:]
        var result: [Track] = []
        for track in tracks {
            guard let url = track.coverURL else { continue }
            if unique.insert(url).inserted { result.append(track) }
            if !track.artist.isEmpty, artistCovers[track.artist, default: []].insert(url).inserted {
                grouped[track.artist, default: []].append(track)
            }
        }
        artists = grouped.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        all = result
        byArtist = grouped
    }

    func songs(for artist: String) -> [Track] { artist.isEmpty ? all : byArtist[artist] ?? [] }

    static func destination(_ index: Int, delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(count - 1, max(0, index + delta))
    }
}

struct CoverWall: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var catalog = WallIndex([])
    @State private var errorText: String?
    @State private var loading = true
    @State private var playlist = ""
    @State private var artist = ""
    @State private var cursor = 0
    @State private var reload = 0
    @FocusState private var focused: Bool
    @AppStorage("wall-tile-width") private var size = 118.0

    nonisolated static func representatives(_ songs: [Track], artist: String) -> [Track] {
        WallIndex(songs).songs(for: artist)
    }

    var body: some View {
        let visible = catalog.songs(for: artist)
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Text("封面墙").font(.title2.bold())
                Text("\(visible.count) 张").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(MDButtonStyle())
            }
            HStack(spacing: 12) {
                Picker("歌单", selection: $playlist) {
                    Text("全部歌单与曲库").tag("")
                    ForEach(model.localPlaylists) { Text($0.title).tag($0.id) }
                }
                Picker("歌手", selection: $artist) {
                    Text("全部歌手").tag("")
                    ForEach(catalog.artists, id: \.self) { Text($0).tag($0) }
                }
                Image(systemName: "square.grid.3x3").foregroundStyle(.secondary)
                Slider(value: $size, in: 85...190).frame(width: 105).accessibilityLabel("封面大小")
            }
            if loading {
                ProgressView("正在整理封面").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                ContentUnavailableView {
                    Label(errorText == nil ? "暂无封面" : "封面加载失败", systemImage: "photo.on.rectangle")
                } description: {
                    Text(errorText ?? "可切换歌单，或在本地音乐的批量维护中添加封面。")
                } actions: {
                    if errorText != nil { Button("重试") { reload += 1 } }
                    else if !playlist.isEmpty { Button("查看全部") { playlist = "" } }
                }
            } else {
                grid(visible)
                Divider()
                if visible.indices.contains(cursor) {
                    let track = visible[cursor]
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title).font(.headline).lineLimit(1)
                            Text(track.artist).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button("加入队列") { append(track) }.buttonStyle(MDButtonStyle())
                        Button("下一首播放") { queue(track) }.buttonStyle(MDButtonStyle())
                        Button("播放", systemImage: "play.fill") { play(visible, cursor) }
                            .buttonStyle(MDButtonStyle(prominent: true)).help("从这里播放筛选后的封面墙")
                    }.frame(height: 44)
                }
            }
            Text("方向键选择 · 回车播放 · 点击封面设为下一首 · 右键查看更多操作")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(20).frame(width: 700, height: 500)
        .onChange(of: artist) { cursor = 0; focused = true }
        .task(id: [playlist, String(reload)]) {
            let db = model.database, selected = playlist
            loading = true; artist = ""; cursor = 0; errorText = nil
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try WallIndex(selected.isEmpty ? db.search("", limit: Int.max) : db.playlistTracks(playlistID: selected))
                }.value
                try Task.checkCancellation()
                catalog = result
            } catch { if !Task.isCancelled { catalog = WallIndex([]); errorText = error.localizedDescription } }
            if !Task.isCancelled { loading = false }
        }
    }

    private func grid(_ songs: [Track]) -> some View {
        GeometryReader { geometry in
            let columns = max(1, Int((geometry.size.width + 2) / (size + 10)))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                        ForEach(songs.indices, id: \.self) { i in
                            let track = songs[i]
                            WallTile(track: track, selected: cursor == i, hover: { cursor = i },
                                     play: { play(songs, i) }, next: { queue(track) }, append: { append(track) })
                                .id(i)
                        }
                    }.padding(4)
                }
                .focusable().focusEffectDisabled().focused($focused)
                .onAppear { focused = true }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return]) { key in
                    guard songs.indices.contains(cursor) else { return .ignored }
                    if key.key == .return { play(songs, cursor); return .handled }
                    let delta = key.key == .leftArrow ? -1 : key.key == .rightArrow ? 1 : key.key == .upArrow ? -columns : columns
                    cursor = WallIndex.destination(cursor, delta: delta, count: songs.count)
                    proxy.scrollTo(cursor)
                    return .handled
                }
                .onChange(of: artist) { proxy.scrollTo(0, anchor: .top) }
            }
        }
    }

    private func play(_ songs: [Track], _ index: Int) {
        guard !model.isRestoringLibrary, songs.indices.contains(index) else { return }
        model.player.setQueue(songs, index: index)
        dismiss()
    }

    private func append(_ track: Track) {
        model.notice = model.player.enqueue([track]) > 0 ? "已加入队列" : "歌曲已在队列中"
        dismiss()
    }

    private func queue(_ track: Track) {
        model.player.enqueue(track, next: true)
        model.notice = model.player.currentTrack?.id == track.id ? "正在播放" : "已设为下一首"
        dismiss()
    }
}

private struct WallTile: View {
    let track: Track
    let selected: Bool
    let hover: () -> Void
    let play: () -> Void
    let next: () -> Void
    let append: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hovered = false

    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay { Artwork(url: track.coverURL, radius: 12) }.contentShape(Rectangle()).onTapGesture(perform: next)
            .overlay(alignment: .bottom) {
                if hovered {
                    HStack(spacing: 10) {
                        Button(action: play) { Image(systemName: "play.fill") }.help("播放封面墙")
                        Button(action: next) { Image(systemName: "forward.end.fill") }.help("下一首播放")
                        Button(action: append) { Image(systemName: "plus") }.help("加入队列")
                    }.buttonStyle(.plain).foregroundStyle(.white).padding(.vertical, 9)
                        .frame(maxWidth: .infinity).background(.black.opacity(0.68))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0).padding(-3).allowsHitTesting(false) }
            .onHover { over in hovered = over; if over { hover() } }
            .animation(reduced ? nil : .easeOut(duration: 0.14), value: hovered)
            .contextMenu {
                Button("从这里播放", action: play)
                Button("下一首播放", action: next)
                Button("加入队列", action: append)
            }
            .accessibilityLabel(track.title + " · 下一首播放").accessibilityAction { next() }
    }
}
