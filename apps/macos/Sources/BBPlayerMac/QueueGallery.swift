import BBPlayerCore
import SwiftUI

struct QueueGallerySearch: Equatable, Sendable {
    let queue: [Track]
    let query: String

    func matches() -> [Int] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return Array(queue.indices) }
        var indices: [Int] = []
        for index in queue.indices {
            if Task.isCancelled { return [] }
            if QueueRow.matches(queue[index], terms: terms) { indices.append(index) }
        }
        return indices
    }

    func destination(_ selection: Int, in results: [Int], live: [Track]) -> Int? {
        guard results.indices.contains(selection) else { return nil }
        let index = results[selection]
        guard queue.indices.contains(index), live.indices.contains(index),
              live[index].id == queue[index].id else { return nil }
        return index
    }
}

struct QueueGallery: View {
    let model: AppModel
    @State var query = ""
    @State private var results: [Int] = []
    @State private var displayed: QueueGallerySearch?
    @State private var selection = 0
    @State private var locate = 0
    @FocusState private var searching: Bool
    @Environment(\.dismiss) private var dismiss
    @AppStorage("queue-gallery-dense") private var dense = false

    var body: some View {
        let player = model.player
        let request = QueueGallerySearch(queue: player.snapshot.queue, query: query)
        VStack(spacing: 12) {
            HStack {
                Text("队列拼贴").font(.title2.bold())
                Text("\(results.count) / \(request.queue.count) 首").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button(dense ? "大封面" : "紧凑排列") { dense.toggle() }
                Button("定位当前", systemImage: "scope") { query = ""; locate += 1 }
                    .disabled(request.queue.isEmpty)
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }.buttonStyle(MDButtonStyle())
            GalleryPlaying(model: model)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("筛选队列中的歌曲、歌手或 BV 号", text: $query)
                    .textFieldStyle(.plain).focused($searching)
                    .onSubmit { play(selection, request) }
                if !query.isEmpty {
                    Button { query = ""; searching = true } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("清除筛选")
                }
            }.searchSurface(focused: searching)
            if request != displayed {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                ContentUnavailableView(request.queue.isEmpty ? "播放队列为空" : "队列中没有匹配的歌曲",
                                       systemImage: "music.note.list")
            } else {
                grid(request, current: player.snapshot.index)
            }
            HStack(spacing: 12) {
                if displayed == request, results.indices.contains(selection) {
                    let index = results[selection]
                    let track = request.queue[index]
                    Text("\(index + 1) · \(track.title)  \(track.artist)")
                        .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                        .help(track.title + " · " + track.artist)
                }
                Spacer(minLength: 0)
                Text("↑ ↓ 逐首选择 · 回车或点击跳转")
                    .font(.caption).foregroundStyle(.secondary).fixedSize()
            }.frame(height: 18)
        }
        .frame(width: 620, height: 464).padding(18)
        .onAppear { searching = true }
        .task(id: request) {
            if !request.query.isEmpty {
                try? await Task.sleep(for: .milliseconds(110))
                guard !Task.isCancelled else { return }
            }
            let search = Task.detached(priority: .userInitiated) { request.matches() }
            let next = await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
            guard !Task.isCancelled else { return }
            results = next
            selection = request.query.isEmpty ? next.firstIndex(of: player.snapshot.index) ?? 0 : 0
            displayed = request
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard request == displayed, !results.isEmpty,
                  (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return .ignored }
            selection = WallIndex.destination(selection, delta: press.key == .upArrow ? -1 : 1, count: results.count)
            return .handled
        }
    }

    private func grid(_ request: QueueGallerySearch, current: Int) -> some View {
        let visible = results
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: dense ? 7 : 5), spacing: 12) {
                    ForEach(visible.indices, id: \.self) { i in
                        let index = visible[i]
                        let track = request.queue[index]
                        Button { play(i, request) } label: {
                            GalleryTile(track: track, number: index + 1, current: current == index,
                                        selected: selection == i, dense: dense)
                        }
                        .buttonStyle(.plain)
                        .help("\(index + 1) · \(track.title) · \(track.artist)")
                        .id(i)
                    }
                }.padding(4)
            }
            .onChange(of: locate) {
                selection = results.firstIndex(of: current) ?? 0
                proxy.scrollTo(selection, anchor: .center)
            }
            .onChange(of: selection) { proxy.scrollTo(selection) }
            .task(id: dense) {
                await Task.yield()
                if !Task.isCancelled { proxy.scrollTo(selection, anchor: .center) }
            }
        }
    }

    private func play(_ offset: Int, _ request: QueueGallerySearch) {
        let player = model.player
        guard !model.isRestoringLibrary, displayed == request,
              let index = request.destination(offset, in: results, live: player.snapshot.queue) else { return }
        if index != player.snapshot.index { player.skip(to: index) }
        else if !player.isPlaying && !player.isLoading { player.toggle() }
        dismiss()
    }
}

private struct GalleryTile: View {
    let track: Track
    let number: Int
    let current: Bool
    let selected: Bool
    let dense: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { Artwork(url: track.coverURL, radius: 9, seed: track.id, thumbnail: true) }
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 3) {
                        if current { Image(systemName: "speaker.wave.2.fill") }
                        Text(String(number)).monospacedDigit()
                    }.font(.caption.bold()).foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 3)
                        .background(current ? Color.accentColor : .black.opacity(0.64), in: Capsule()).padding(5)
                }
                .overlay {
                    if hovered && !current {
                        Image(systemName: "play.fill").foregroundStyle(.white).padding(10)
                            .background(.black.opacity(0.65), in: Circle())
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0).padding(-3)
                }
            Text(track.title).font(.callout.weight(.medium)).lineLimit(1)
            if !dense { Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }.contentShape(Rectangle()).onHover { hovered = $0 }
            .animation(reduced ? nil : .easeOut(duration: 0.12), value: hovered)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct GalleryPlaying: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let player = model.player
        if let track = player.currentTrack {
            let subtitle = caption(track)
            HStack(spacing: 12) {
                Artwork(url: track.coverURL, radius: 9, seed: track.id).frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(player.snapshot.index + 1) · \(track.title)").font(.headline)
                    Text(subtitle).foregroundStyle(.secondary)
                        .contentTransition(reduced ? .identity : .opacity)
                        .animation(reduced ? nil : .easeInOut(duration: 0.16), value: subtitle)
                }.lineLimit(1)
                Spacer()
                Button { player.toggle() } label: { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill") }
                    .accessibilityLabel(player.isPlaying ? "暂停" : "播放").buttonStyle(MDButtonStyle(prominent: true))
            }.padding(8).background(Color.accentColor.opacity(0.085), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func caption(_ track: Track) -> String {
        let player = model.player
        let position = player.position + player.preferences.lyricOffset
        if !player.awaitingInitialPlayback, let i = player.lyrics.index(at: position),
           !player.lyrics.isInInterlude(at: position) { return player.lyrics.lines[i].text }
        return track.artist
    }
}
