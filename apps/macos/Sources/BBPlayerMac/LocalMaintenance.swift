import SwiftUI
import BBPlayerCore
import UniformTypeIdentifiers

struct LocalMaintenance: View {
    let model: AppModel
    let tracks: [Track]
    @State private var edits: [String: Track] = [:]
    @State private var selected = Set<String>()
    @State private var message = ""
    @State private var busy = false
    @State private var missingOnly = false
    @State private var cover: URL?
    @Environment(\.dismiss) private var dismiss

    nonisolated static func correction(_ track: Track) -> Track {
        var edited = track
        let file = track.localFileURL?.deletingPathExtension().lastPathComponent ?? ""
        let parts = file.components(separatedBy: " - ")
        let split = parts.count >= 2
        let name = (split ? parts.dropFirst().joined(separator: " - ") : file).trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { edited.title = name }
        if split, let artist = parts.first, !artist.isEmpty {
            edited.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return edited
    }

    nonisolated static func matches(_ tracks: [Track], files: [URL]) -> [(Track, URL)] {
        let originals = Dictionary(grouping: tracks) { $0.localFileURL?.lastPathComponent.lowercased() ?? "" }
        let candidates = Dictionary(grouping: files) { $0.lastPathComponent.lowercased() }
        return tracks.compactMap { track in
            guard let key = track.localFileURL?.lastPathComponent.lowercased(), originals[key]?.count == 1,
                  let urls = candidates[key], urls.count == 1 else { return nil }
            return (track, urls[0])
        }
    }

    private var visible: [Track] { tracks.filter { !missingOnly || $0.coverURL == nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("批量维护").font(.title2.bold())
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Toggle("仅缺封面", isOn: $missingOnly).toggleStyle(.checkbox)
                Button("全选当前结果") { selected = Set(visible.map(\.id)) }
                Button("取消选择") { selected.removeAll() }
                Spacer()
                Text("已选 \(selected.count) 首")
            }
            List(visible) { track in
                Toggle(isOn: Binding(get: { selected.contains(track.id) }, set: { on in
                    if on { selected.insert(track.id) } else { selected.remove(track.id) }
                })) {
                    HStack {
                        Artwork(url: edits[track.id]?.coverURL ?? track.coverURL, radius: 4, seed: track.id).frame(width: 34, height: 34)
                        VStack(alignment: .leading) {
                            Text(track.artist + " · " + track.title).lineLimit(1)
                            if let edit = edits[track.id] {
                                Text(edit.localFileURL != track.localFileURL ? (edit.localFileURL?.path ?? "") : edit.artist + " · " + edit.title)
                                    .foregroundStyle(Color.accentColor).lineLimit(1).truncationMode(.middle)
                            } else { Text(track.localFileURL?.lastPathComponent ?? "").foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }
                }.toggleStyle(.checkbox)
            }
            HStack {
                Button("重新关联文件") { relink() }
                Button("从文件名修正资料") {
                    preview(targets.map(Self.correction))
                }
                Button("选择封面") { pickCover() }
            }.disabled(selected.isEmpty)
            Text(message.isEmpty ? "先勾选歌曲，再预览一项操作。支持「歌手 - 歌名」文件名。不会改写音频文件。" : message)
                .font(.caption).foregroundStyle(.secondary).lineLimit(3)
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("保存 \(edits.count) 项更改") { save() }.disabled(edits.isEmpty || model.isRestoringLibrary)
            }
        }.padding(18).frame(width: 560, height: 475)
        .disabled(busy).interactiveDismissDisabled(busy)
        .onChange(of: selected) { edits = [:]; cover = nil; message = "" }
        .onChange(of: missingOnly) { selected.removeAll() }
    }

    private var targets: [Track] { tracks.filter { selected.contains($0.id) } }

    private func preview(_ results: [Track]) {
        cover = nil
        let originals = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        edits = Dictionary(uniqueKeysWithValues: results.filter { $0 != originals[$0.id] }.map { ($0.id, $0) })
        message = "预览 \(edits.count) 项更改，未匹配或无变化的记录会跳过。"
    }

    private func pickCover() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        preview(targets.map { var edited = $0; edited.coverURL = url; return edited })
        cover = url
    }

    private func relink() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio]
        guard panel.runModal() == .OK else { return }
        let pairs = Self.matches(targets, files: panel.urls)
        busy = true
        Task {
            var results: [Track] = []
            for (track, url) in pairs {
                if let edited = try? await LocalMusic.read(url, replacing: track),
                   track.duration <= 0 || abs(edited.duration - track.duration) <= 2 { results.append(edited) }
            }
            preview(results)
            message = "可重新关联 \(edits.count) 首，跳过重名、名称不符、无法读取或时长相差超过两秒的文件。"
            busy = false
        }
    }

    private func save() {
        do {
            let stored = try cover.map { try model.database.localCover($0) }
            let changes: [(original: Track, edited: Track)] = tracks.compactMap { original in
                guard var edited = edits[original.id] else { return nil }
                if let stored { edited.coverURL = stored }
                return (original, edited)
            }
            try model.database.applyLocalChanges(changes)
            model.localFilesRevision += 1
            model.notice = "已更新 \(changes.count) 首本地歌曲"
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
