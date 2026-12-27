import BBPlayerCore
import SwiftUI

struct SourceReplacementView: View {
    @Bindable var model: AppModel
    let songID: UUID
    let original: Track
    @Environment(\.dismiss) private var dismiss
    @Environment(\.playbackColors) private var colors
    @State private var current: Track?
    @State private var searching = false
    @State private var video: Track?
    @State private var partRequest = 0
    @State private var parts: [Track] = []
    @State private var candidate: Track?
    @State private var loadingParts = false
    @State private var saving = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("替换音乐来源", systemImage: "arrow.triangle.2.circlepath").font(.title2.bold())
            VStack(alignment: .leading, spacing: 5) {
                Text("歌单位置和累计收听记录会保留，历史详情仍显示当时的来源。")
                Text("当前队列继续播放旧来源。已下载的音频、歌词和进度保留在旧来源下。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            sourceCard("当前来源", track: current ?? original, preview: false)
            HStack {
                Button { startSearch() } label: {
                    Label("搜索或粘贴 B 站链接 / BV 号", systemImage: "magnifyingglass")
                }.disabled(saving)
                if loadingParts { ProgressView().controlSize(.small); Text("正在读取分 P…").font(.caption) }
                if video != nil, !loadingParts, parts.isEmpty, errorMessage != nil {
                    Button("重试读取分 P") { requestParts() }
                }
            }
            if parts.count > 1 {
                Text("选择准确的分 P").font(.headline)
                MusicScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(parts) { part in
                            let selected = candidate?.id == part.id
                            Button { candidate = part } label: {
                                HStack {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(colors.accent)
                                    Text(part.title).lineLimit(2)
                                    Spacer()
                                    Text(MD.time(part.duration)).font(.caption.monospacedDigit())
                                }.padding(8)
                                    .background(selected ? colors.selection : .clear, in: RoundedRectangle(cornerRadius: 8))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }.padding(.trailing, 8)
                }.frame(height: 110).disabled(saving)
            }
            if let candidate { sourceCard("新来源", track: candidate, preview: true) }
            if let errorMessage { Text(errorMessage).foregroundStyle(.red).textSelection(.enabled) }
            Divider()
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
                Spacer()
                if saving { ProgressView().controlSize(.small); Text("正在保护并保存资料…").font(.caption) }
                Button("确认替换") { save() }.buttonStyle(MDButtonStyle(prominent: true))
                    .disabled(candidate == nil || loadingParts || saving || candidate?.id == current?.id)
            }
        }.padding(24).frame(width: 650).fixedSize(horizontal: false, vertical: true)
            .background(colors.backdrop).buttonStyle(MDButtonStyle())
            .interactiveDismissDisabled(saving)
            .sheet(isPresented: $searching, onDismiss: { model.player.endPreview() }) {
                let track = current ?? original
                ImportSearchView(api: model.api, song: ExternalSong(id: songID.uuidString, title: track.title, artist: track.artist, duration: track.duration, source: track.source)) { selected in
                    video = selected
                    requestParts()
                    searching = false
                } preview: { model.player.preview($0) }
            }
            .task {
                do { current = try model.database.activeSource(songID: songID) }
                catch { errorMessage = "无法读取当前来源：" + error.localizedDescription }
            }
            .task(id: partRequest) { [request = partRequest] in await loadParts(request) }
            .onDisappear { model.player.endPreview() }
    }

    private func sourceCard(_ title: String, track: Track, preview: Bool) -> some View {
        HStack(spacing: 14) {
            Artwork(url: track.coverURL, radius: 10).frame(width: 68, height: 68)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(colors.accent)
                Text(track.title).font(.headline).lineLimit(2).help(track.title)
                Text(track.artist).lineLimit(1)
                Text("\(track.bvid) · 分 P \(track.cid.map(String.init) ?? "待选择") · \(MD.time(track.duration))")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if preview {
                Button { model.player.preview(track) } label: { Label("试听", systemImage: "play.fill") }
                    .disabled(saving)
            }
        }.padding(14).background(preview ? colors.selection : colors.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func startSearch() {
        if loadingParts {
            partRequest += 1
            video = nil
            loadingParts = false
        }
        searching = true
    }

    private func requestParts() {
        candidate = nil
        parts = []
        errorMessage = nil
        loadingParts = true
        partRequest += 1
    }

    private func loadParts(_ request: Int) async {
        guard let video, loadingParts, request == partRequest, !Task.isCancelled else { return }
        do {
            let resolved = try await model.api.pages(video)
            try Task.checkCancellation()
            guard request == partRequest else { return }
            guard !resolved.isEmpty, resolved.allSatisfy({ ($0.cid ?? 0) > 0 }) else { throw APIError.unavailable("该视频没有可用的分 P，请选择其他来源。") }
            parts = resolved
            if resolved.count == 1, let cid = resolved[0].cid {
                candidate = video.withPage(cid: cid, title: nil, duration: resolved[0].duration)
            } else {
                candidate = resolved.first { $0.id == video.id }
            }
            loadingParts = false
        } catch {
            guard request == partRequest, !Task.isCancelled else { return }
            loadingParts = false
            errorMessage = "读取来源失败：" + error.localizedDescription
        }
    }

    private func save() {
        guard let candidate, !saving else { return }
        saving = true; errorMessage = nil
        // Finish a user-requested audition before committing; do not enqueue the candidate.
        model.player.endPreview()
        let database = model.database
        Task {
            do {
                try await Task.detached { try database.replaceSource(songID: songID, with: candidate) }.value
                model.summary = try? database.summary()
                model.loadSection()
                model.message = "已替换音乐来源，歌单位置和累计记录已保留。当前播放队列保持原来源。"
                saving = false
                dismiss()
            } catch {
                saving = false
                switch error as? SongSourceReplacementError {
                case .candidateAlreadyInLibrary:
                    errorMessage = "该来源已属于资料库中的另一首歌，不能自动合并。请选择其他来源；如要保留两个版本，可直接将它加入歌单。"
                case .unknownSong:
                    errorMessage = "这首歌已不在资料库中。请关闭窗口，刷新歌单后重试。"
                default:
                    errorMessage = "替换未保存，原来源和歌单保持不变。请检查资料目录的写入权限及可用空间后重试。\n" + error.localizedDescription
                }
            }
        }
    }
}
