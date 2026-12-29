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

struct CoverWall: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var tracks: [Track] = []
    @State private var errorText: String?
    @State private var loading = true
    @State private var playlist = ""
    @State private var artist = ""
    @State private var hovered: String?
    @AppStorage("wall-tile-width") private var size = 118.0

    nonisolated static func representatives(_ songs: [Track], artist: String) -> [Track] {
        var seen = Set<URL>()
        return songs.filter { song in
            guard artist.isEmpty || song.artist == artist, let url = song.coverURL else { return false }
            return seen.insert(url).inserted
        }
    }

    var body: some View {
        let artists = Set(tracks.map(\.artist).filter { !$0.isEmpty }).sorted()
        let visible = Self.representatives(tracks, artist: artist)
        VStack {
            HStack {
                Text("封面墙").font(.title2.bold())
                Text("\(visible.count) 张").foregroundStyle(.secondary)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Picker("歌单", selection: $playlist) {
                    Text("全部歌单与曲库").tag("")
                    ForEach(model.localPlaylists) { Text($0.title).tag($0.id) }
                }
                Picker("歌手", selection: $artist) {
                    Text("全部歌手").tag("")
                    ForEach(artists, id: \.self) { Text($0).tag($0) }
                }
                Image(systemName: "square.grid.3x3")
                Slider(value: $size, in: 85...190, step: 1).frame(width: 108).accessibilityLabel("封面大小")
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: size), spacing: 7)], spacing: 7) {
                    ForEach(visible) { track in
                        Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                            Artwork(url: track.coverURL, radius: 7)
                        }
                        .contentShape(Rectangle()).onTapGesture { queue(track) }
                        .overlay(alignment: .bottom) {
                            if hovered == track.id {
                                VStack(spacing: 4) {
                                    Text(track.title).lineLimit(1).font(.caption)
                                    HStack(spacing: 14) {
                                        Button { model.player.setQueue(visible, index: visible.firstIndex(of: track) ?? 0); dismiss() }
                                            label: { Image(systemName: "play.fill") }.help("播放封面墙")
                                        Button { queue(track) } label: { Image(systemName: "text.line.first.and.arrowtriangle.forward") }.help("下一首播放")
                                        Button { model.player.enqueue(track); dismiss() } label: { Image(systemName: "plus") }.help("加入队列")
                                    }
                                }.buttonStyle(.plain).foregroundStyle(.white).padding(.vertical, 7)
                                .frame(maxWidth: .infinity).background(.black.opacity(0.72))
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle()).onHover { over in
                            if over { hovered = track.id } else if hovered == track.id { hovered = nil }
                        }
                        .accessibilityLabel(track.title + " · 下一首播放").accessibilityAction { queue(track) }
                    }
                }
            }.overlay {
                if loading { ProgressView() }
                else if visible.isEmpty { Text(errorText ?? "暂无封面") }
            }
            Text("每张封面展示一首代表歌曲，点击封面设为下一首。").font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(width: 690, height: 470)
        .task(id: playlist) {
            let db = model.database, selected = playlist
            loading = true; artist = ""; tracks = []; errorText = nil
            do {
                let result = try await Task.detached {
                    try selected.isEmpty ? db.search("", limit: Int.max) : db.playlistTracks(playlistID: selected)
                }.value
                try Task.checkCancellation()
                tracks = result
            } catch { if !Task.isCancelled { errorText = error.localizedDescription } }
            if !Task.isCancelled { loading = false }
        }
    }

    private func queue(_ track: Track) {
        model.player.enqueue(track, next: true)
        model.notice = model.player.currentTrack?.id == track.id ? "正在播放" : "已设为下一首"
        dismiss()
    }
}
