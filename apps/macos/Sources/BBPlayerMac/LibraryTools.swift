import BBPlayerCore
import SwiftUI

struct PlaylistComparison: Sendable {
    var songs: [Track] = []
    var sources: [String: [String]] = [:]
    var shared: [Track] { songs.filter { (sources[$0.id]?.count ?? 0) > 1 } }

    init(lists: [Playlist], database: LibraryDatabase) throws {
        for list in lists {
            var seen = Set<String>()
            for track in try database.playlistTracks(playlistID: list.id) where seen.insert(track.id).inserted {
                if sources[track.id] == nil { songs.append(track) }
                sources[track.id, default: []].append(list.title)
            }
        }
    }
}

struct PlaylistComparisonView: View {
    let model: AppModel
    let lists: [Playlist]
    let finish: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var comparison: PlaylistComparison?
    @State private var name = "合并歌单"
    @State private var prefix = ""
    @State private var errorText = ""
    @State private var rename = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("整理 \(lists.count) 张歌单").font(.title2.bold())
                Spacer()
                Button("返回") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("操作", selection: $rename) {
                Text("查重与合并").tag(false)
                Text("批量改名").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if rename {
                TextField("在每个歌单名称前添加文字", text: $prefix)
                List(lists) { list in
                    HStack { Text(list.title); Image(systemName: "arrow.right"); Text(prefix + list.title).bold() }
                }
                Button("应用到全部所选歌单") {
                    do {
                        try model.database.prefixPlaylistTitles(lists, prefix: prefix)
                        model.localPlaylists = try model.database.playlists()
                        model.notice = "已更新 \(lists.count) 张歌单"
                        finish()
                    } catch { errorText = error.localizedDescription }
                }.disabled(prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isRestoringLibrary)
            } else if let comparison {
                let shared = comparison.shared
                Text("去重后 \(comparison.songs.count) 首 · 其中 \(shared.count) 首出现在多张歌单")
                List(shared) { track in
                    VStack(alignment: .leading) {
                        Text(track.title).lineLimit(1)
                        Text((comparison.sources[track.id] ?? []).joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.overlay { if shared.isEmpty { Text("没有重复歌曲").foregroundStyle(.secondary) } }
                Text("按歌单列表顺序保留每首歌首次出现的位置，来源歌单不变。").font(.caption)
                HStack {
                    TextField("新歌单名称", text: $name)
                    Button("合并为新歌单") {
                        if model.createPlaylist(name, tracks: comparison.songs) { finish() }
                        else { errorText = model.message ?? "无法创建歌单" }
                    }.disabled(comparison.songs.isEmpty || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isRestoringLibrary)
                }
            } else if errorText.isEmpty { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            if !errorText.isEmpty { Text(errorText).foregroundStyle(.red) }
        }
        .padding(20).frame(width: 500, height: 410)
        .task {
            let db = model.database, input = lists
            do { comparison = try await Task.detached { try PlaylistComparison(lists: input, database: db) }.value }
            catch { errorText = error.localizedDescription }
        }
    }
}

struct HistoryMatches: View {
    let model: AppModel
    let date: Date?
    let query: String
    @State private var library: [Track] = []
    @State private var tracks: [Track] = []
    @State private var loading = true
    @State private var failure: String?

    nonisolated static func find(in tracks: [Track], query: String) -> [Track] {
        var seen = Set<String>()
        return tracks.filter { track in
            seen.insert(track.id).inserted && QuickAction.matches(query, in: track.title + " " + track.artist + " " + track.bvid)
        }
    }

    var body: some View {
        VStack(alignment: .leading) {
            if loading { ProgressView() }
            else if let failure { Text(failure).foregroundStyle(.secondary) }
            else if tracks.isEmpty { Text("没有匹配的收听记录").foregroundStyle(.secondary) }
            else {
                HStack {
                    Text("匹配 \(tracks.count) 首").foregroundStyle(.secondary)
                    Spacer()
                    Button("全部加入队列") { enqueue(tracks) }
                }
                LazyVStack {
                    ForEach(tracks) { track in
                        HStack {
                            Artwork(url: track.coverURL, radius: 5, seed: track.id, thumbnail: true).frame(width: 36, height: 36)
                            VStack(alignment: .leading) {
                                Text(track.title).lineLimit(1)
                                Text(track.artist).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("加入队列") { enqueue([track]) }
                        }
                    }
                }
            }
        }
        .task(id: query) {
            loading = true
            failure = nil
            let db = model.database, term = query, day = date, cached = library
            do {
                try await Task.sleep(for: .milliseconds(200))
                let result = try await Task.detached {
                    let all: [Track]
                    if !cached.isEmpty { all = cached }
                    else if let day { all = try db.listeningEvents(on: day, limit: Int.max).map(\.track) }
                    else { all = try db.recentTracks(limit: Int.max) }
                    return (all, Self.find(in: all, query: term))
                }.value
                try Task.checkCancellation()
                library = result.0
                tracks = result.1
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { failure = error.localizedDescription } }
            if !Task.isCancelled { loading = false }
        }
    }

    private func enqueue(_ songs: [Track]) {
        let count = model.player.enqueue(songs)
        model.notice = count > 0 ? "已加入 \(count) 首" : "歌曲已在队列中"
    }
}
