import BBPlayerCore
import SwiftUI

struct LocalMusicView: View {
    @Bindable var model: AppModel
    @State private var tracks: [Track] = []
    @State private var query = ""
    @State private var editing: Track?
    private var filtered: [Track] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return tracks.filter { term.isEmpty || ($0.title + " " + $0.artist).localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("添加本地音乐…") { model.chooseLocalAudio() }
                Spacer()
                TextField("过滤本地音乐", text: $query).frame(maxWidth: 260)
            }.padding(.horizontal, 20)
            if filtered.isEmpty {
                ContentUnavailableView(tracks.isEmpty ? "还没有本地音乐" : "未找到匹配项", systemImage: "music.note")
            } else {
                SelectableTrackList(model: model, tracks: filtered, selectionScope: query, play: { track in
                    let queue = filtered
                    guard let index = queue.firstIndex(where: { $0.id == track.id }) else { return }
                    model.player.setQueue(queue, index: index)
                }, editLocal: { editing = $0 })
            }
        }
        .sheet(item: $editing) { track in LocalAudioMetadataEditor(model: model, track: track) }
        .task(id: model.localFilesRevision) {
            do { tracks = try model.database.localTracks() }
            catch { model.message = error.localizedDescription }
        }
    }
}

private struct LocalAudioMetadataEditor: View {
    @Bindable var model: AppModel
    let track: Track
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var artist: String
    init(model: AppModel, track: Track) { self.model = model; self.track = track; _title = State(initialValue: track.title); _artist = State(initialValue: track.artist) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("编辑歌曲资料").font(.headline)
            TextField("歌名", text: $title)
            TextField("歌手", text: $artist)
            Text("只修改资料库，不改写音频标签或原文件。").font(.caption).foregroundStyle(.secondary)
            HStack { Button("取消") { dismiss() }; Spacer(); Button("保存") { var edited = track; edited.title = title.trimmingCharacters(in: .whitespacesAndNewlines); edited.artist = artist; if model.editLocalAudio(edited) { dismiss() } }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }.padding(24).frame(width: 450).disabled(model.isRestoringLibrary)
    }
}
