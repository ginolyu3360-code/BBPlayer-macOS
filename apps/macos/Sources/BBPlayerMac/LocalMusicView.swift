import BBPlayerCore
import SwiftUI

struct LocalMusicView: View {
    @Bindable var model: AppModel
    @State private var tracks: [Track] = []
    @State private var failure: String?
    @State private var query = ""
    @State private var editing: Track?
    @State private var reviewing = false
    @State private var maintaining = false
    private var filtered: [Track] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return tracks.filter { term.isEmpty || ($0.title + " " + $0.artist).localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let failure {
                ContentUnavailableView {
                    Label("无法读取本地音乐", systemImage: "exclamationmark.triangle")
                } description: { Text(failure) } actions: { Button("重试", action: reload) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if tracks.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "music.note.list").font(.system(size: 32))
                        .foregroundStyle(.tint).frame(width: 76, height: 76)
                        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 22))
                    Text("还没有本地音乐").font(.title2.bold())
                    Text("从 Mac 选择音频文件，添加到曲库。").foregroundStyle(.secondary)
                    Button(action: { model.chooseLocalAudio() }) { Label("添加本地音乐", systemImage: "plus") }
                        .buttonStyle(MDButtonStyle(prominent: true))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("\(filtered.count) 首").monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                    Button("批量维护") { maintaining = true }
                    Button("曲库检查") { reviewing = true }
                    MusicSearchField(placeholder: "筛选本地歌曲", text: $query).frame(maxWidth: 210)
                    Button(action: { model.chooseLocalAudio() }) { Label("添加", systemImage: "plus") }
                        .buttonStyle(MDButtonStyle(prominent: true))
                }.buttonStyle(MDButtonStyle()).padding(.horizontal, 20)
                if filtered.isEmpty {
                    ContentUnavailableView {
                        Label("未找到匹配项", systemImage: "magnifyingglass")
                    } actions: { Button("清除筛选") { query = "" }.buttonStyle(MDButtonStyle()) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    SelectableTrackList(model: model, tracks: filtered, selectionScope: query, play: { track in
                        let queue = filtered
                        guard let index = queue.firstIndex(where: { $0.id == track.id }) else { return }
                        model.player.setQueue(queue, index: index)
                    }, editLocal: { editing = $0 })
                }
            }
        }
        .sheet(isPresented: $maintaining) { LocalMaintenance(model: model, tracks: tracks) }
        .sheet(isPresented: $reviewing) { LocalReviewPanel(model: model, tracks: tracks) }
        .sheet(item: $editing) { track in LocalAudioMetadataEditor(model: model, track: track) }
        .task(id: model.localFilesRevision) { reload() }
    }

    private func reload() {
        do { tracks = try model.database.localTracks(); failure = nil }
        catch { failure = error.localizedDescription }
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
