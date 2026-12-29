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
    @AppStorage("queue-mosaic") private var mosaic = true
    @AppStorage("playback-plain-background") private var plain = false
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
                    if !plain && !opaque && colors.tinted {
                        PlaybackBackdrop(url: model.player.currentTrack?.coverURL,
                                         animated: model.mainWindowVisible && model.player.isPlaying && model.player.preferences.fluidBackground,
                                         immersive: true)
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
                if expanded {
                    Button { mosaic.toggle() } label: {
                        Image(systemName: mosaic ? "square.grid.3x3" : "rectangle.grid.1x2")
                    }.help(mosaic ? "等大排列" : "大小拼贴").accessibilityLabel(mosaic ? "等大排列" : "大小拼贴")
                }
                if let commands {
                    Button(action: commands) { Image(systemName: "command") }
                        .keyboardShortcut("k", modifiers: .command).accessibilityLabel("命令面板")
                }
                if !expanded {
                    Button("沉浸拼贴") { dismiss(); model.stageQuery = query }
                }
                Button(dense ? "大封面" : "紧凑排列") { dense.toggle() }
                Button { query = ""; locate += 1 } label: {
                    Label("定位当前", systemImage: "scope").fixedSize()
                }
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

    @ViewBuilder private func grid(_ request: QueueGallerySearch, current: Int, width: CGFloat) -> some View {
        let visible = results
        if expanded && mosaic && width >= 480 {
            mosaicGrid(request, visible: visible, current: current)
        } else {
            ScrollViewReader { proxy in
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
    }

    private func mosaicGrid(_ request: QueueGallerySearch, visible: [Int], current: Int) -> some View {
        GeometryReader { geometry in
            let layout = MosaicLayout(width: geometry.size.width - 16, dense: dense, count: visible.count)
            let focus = visible.firstIndex(of: current)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(0..<layout.rows, id: \.self) { row in
                            let offsets = layout.items(row, focus: focus)
                            HStack(alignment: .top, spacing: 10) {
                                if let first = offsets.first {
                                    tile(first, request, visible: visible, current: current, large: true)
                                        .frame(width: layout.side * 2 + 10)
                                }
                                LazyVGrid(columns: Array(repeating: GridItem(.fixed(layout.side), spacing: 10),
                                                         count: layout.columns - 2), spacing: 8) {
                                    ForEach(offsets.dropFirst(), id: \.self) { i in
                                        tile(i, request, visible: visible, current: current, large: false)
                                    }
                                }
                            }
                            .frame(height: layout.side * 2 + 54, alignment: .top)
                            .id(row)
                        }
                    }.padding(4)
                }
                .task(id: layout.side) {
                    let target = selection
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(target / layout.capacity, anchor: .center)
                    // Correct the initial estimate once lazy rows have their final height.
                    try? await Task.sleep(for: .milliseconds(170))
                    guard !Task.isCancelled, selection == target else { return }
                    proxy.scrollTo(target / layout.capacity, anchor: .center)
                }
                .onChange(of: selection) { proxy.scrollTo(selection / layout.capacity) }
                .onChange(of: locate) {
                    selection = focus ?? 0
                    proxy.scrollTo(selection / layout.capacity, anchor: .center)
                }
                .onChange(of: current) {
                    if query.isEmpty, let focus { selection = focus }
                }
            }
        }
    }

    private func tile(_ i: Int, _ request: QueueGallerySearch, visible: [Int], current: Int, large: Bool) -> some View {
        let index = visible[i]
        let track = request.queue[index]
        return Button { play(i, request) } label: {
            GalleryTile(track: track, number: index + 1, current: current == index,
                        selected: selection == i, dense: !large, large: large)
        }.buttonStyle(.plain).help("\(index + 1) · \(track.title) · \(track.artist)")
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

struct MosaicLayout {
    let columns: Int
    let count: Int
    let side: CGFloat
    var capacity: Int { 2 * columns - 3 }
    var rows: Int { (count + capacity - 1) / capacity }

    init(width: CGFloat, dense: Bool, count: Int) {
        self.count = count
        columns = max(4, Int(width / (dense ? 90 : 117)))
        side = max(1, (width - 8 - CGFloat(columns - 1) * 10) / CGFloat(columns))
    }

    func items(_ row: Int, focus: Int?) -> [Int] {
        guard row >= 0, row < rows else { return [] }
        let start = row * capacity
        let range = start..<min(count, start + capacity)
        guard let focus, range.contains(focus) else { return Array(range) }
        return [focus] + range.filter { $0 != focus }
    }
}

private struct GalleryTile: View {
    let track: Track
    let number: Int
    let current: Bool
    let selected: Bool
    let dense: Bool
    var large = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { Artwork(url: track.coverURL, radius: 9, seed: track.id, thumbnail: !large) }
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
