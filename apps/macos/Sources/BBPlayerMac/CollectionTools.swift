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
    var body: some View {
        VStack {
            HStack {
                Text("封面墙").font(.title2.bold())
                Text("每张封面展示一首代表歌曲").foregroundStyle(.secondary)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(14)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 6)], spacing: 6) {
                    ForEach(tracks) { track in
                        Button {
                            model.player.enqueue(track, next: true)
                            model.notice = model.player.currentTrack?.id == track.id ? "正在播放" : "已设为下一首"
                            dismiss()
                        } label: {
                            Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                                Artwork(url: track.coverURL, radius: 7)
                            }.clipped()
                        }.buttonStyle(.plain).help(track.title + " · 下一首播放").accessibilityLabel("下一首播放" + track.title)
                    }
                }.padding(.horizontal, 12)
            }.overlay {
                if loading { ProgressView() }
                else if tracks.isEmpty { Text(errorText ?? "曲库中暂无封面") }
            }
        }.frame(width: 660, height: 456)
        .task {
            let db = model.database
            do {
                tracks = try await Task.detached {
                    var seen = Set<URL>()
                    return try db.search("", limit: Int.max).filter { song in
                        guard let url = song.coverURL else { return false }
                        return seen.insert(url).inserted
                    }
                }.value
            } catch { errorText = error.localizedDescription }
            loading = false
        }
    }
}
