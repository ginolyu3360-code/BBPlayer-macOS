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
    var expanded = false
    var commands: (() -> Void)?
    @Environment(\.playbackColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var results: [Int] = []
    @State private var displayed: QueueGallerySearch?
    @State private var selection = 0
    @State private var locate = 0
    @FocusState private var searching: Bool
    @Environment(\.dismiss) private var dismiss
    @AppStorage("queue-gallery-dense") private var dense = false

    @ViewBuilder var body: some View {
        if expanded {
            GeometryReader { geometry in
                let wide = geometry.size.width >= 900 && geometry.size.height >= 540
                HStack(spacing: 28) {
                    if wide {
                        StagePlaying(model: model, side: min(geometry.size.width * 0.31, geometry.size.height * 0.50))
                    }
                    browser(showHeader: !wide, width: geometry.size.width * (wide ? 0.6 : 0.94))
                }
                .padding(22)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    colors.backdrop
                    if !opaque && colors.tinted {
                        LinearGradient(colors: [colors.accent.opacity(0.22), .clear, colors.accent.opacity(0.07)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                            .animation(reduced ? nil : .easeInOut(duration: 0.35), value: colors)
                    }
                }
            }
        } else {
            browser(showHeader: true, width: 620).frame(width: 620, height: 464).padding(18)
        }
    }

    private func browser(showHeader: Bool, width: CGFloat) -> some View {
        let player = model.player
        let request = QueueGallerySearch(queue: player.snapshot.queue, query: query)
        return VStack(spacing: 12) {
            HStack {
                Text(expanded ? "沉浸拼贴" : "队列拼贴").font(.title2.bold()).fixedSize()
                Text("\(results.count) / \(request.queue.count) 首").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                if let commands {
                    Button(action: commands) { Image(systemName: "command") }
                        .keyboardShortcut("k", modifiers: .command).accessibilityLabel("命令面板")
                }
                if !expanded {
                    Button("沉浸拼贴") { dismiss(); model.stageQuery = query }
                }
                Button(dense ? "大封面" : "紧凑排列") { dense.toggle() }
                Button("定位当前", systemImage: "scope") { query = ""; locate += 1 }
                    .disabled(request.queue.isEmpty)
                Button(expanded ? "退出拼贴" : "关闭") {
                    if expanded { model.stageQuery = nil } else { dismiss() }
                }.keyboardShortcut(.cancelAction)
            }.buttonStyle(MDButtonStyle())
            if showHeader { GalleryPlaying(model: model) }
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
                grid(request, current: player.snapshot.index, width: width)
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
        .task {
            // Allow the command sheet to finish restoring the window's first responder.
            if expanded { try? await Task.sleep(for: .milliseconds(180)) }
            if !Task.isCancelled { searching = true }
        }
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

    private func grid(_ request: QueueGallerySearch, current: Int, width: CGFloat) -> some View {
        let visible = results
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: max(3, Int(width / (dense ? 87 : 122)))), spacing: 12) {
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
            .onChange(of: current) {
                guard expanded, query.isEmpty, let i = visible.firstIndex(of: current) else { return }
                selection = i
                proxy.scrollTo(i, anchor: .center)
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
        if expanded { selection = offset } else { dismiss() }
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

private struct StagePlaying: View {
    let model: AppModel
    let side: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.playbackColors) private var colors

    var body: some View {
        let player = model.player
        let track = player.currentTrack
        let position = player.position + player.preferences.lyricOffset
        VStack(spacing: 14) {
            Artwork(url: track?.coverURL, radius: 20, seed: track?.id)
                .frame(width: side, height: side)
                .shadow(color: colors.accent.opacity(0.24), radius: 18, y: 10)
                .id(track?.id).transition(.opacity)
                .animation(reduced ? nil : .easeInOut(duration: 0.24), value: track?.id)
            VStack(spacing: 5) {
                Text(track?.title ?? "队列为空").font(.title2.bold())
                Text(track?.artist ?? "").foregroundStyle(.secondary)
            }.lineLimit(1)
            Group {
                if player.awaitingInitialPlayback {
                    Text("正在准备播放")
                } else if let seconds = player.lyrics.interludeSeconds(at: position) {
                    Text("间奏 · \(seconds) 秒").monospacedDigit()
                } else if let index = player.lyrics.index(at: position) {
                    let line = player.lyrics.lines[index]
                    WordLine(line: line, active: true, moving: model.mainWindowVisible && player.isPlaying && !reduced) {
                        player.renderPosition + player.lyrics.offset + player.preferences.lyricOffset
                    }.id(line.id).transition(.opacity)
                } else {
                    Text(MD.time(player.position)).monospacedDigit()
                }
            }
            .font(.title3.weight(.semibold)).foregroundStyle(colors.accent)
            .multilineTextAlignment(.center).lineLimit(2).frame(height: 50)
            .animation(reduced ? nil : .easeInOut(duration: 0.18), value: player.lyrics.index(at: position))
            HStack(spacing: 24) {
                Button { player.previous() } label: { Image(systemName: "backward.fill") }.accessibilityLabel("上一首")
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaybackRequested ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44).foregroundStyle(colors.ink).background(colors.accent, in: Circle())
                }.accessibilityLabel(player.isPlaybackRequested ? "暂停" : "播放")
                Button { player.next() } label: { Image(systemName: "forward.fill") }.accessibilityLabel("下一首")
            }.buttonStyle(.plain).font(.title2).disabled(track == nil)
        }.frame(width: side)
    }
}
