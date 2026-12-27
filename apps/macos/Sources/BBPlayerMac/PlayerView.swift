import AppKit
import BBPlayerCore
import SwiftUI

struct PlayerView: View {
    @Bindable var model: AppModel
    @State private var showPlaybackStatus = false
    @Environment(\.isFocused) private var focused
    @State private var idle = false
    @State private var lastMotion: TimeInterval = 0
    @State private var playbackControlsHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppStorage("playback-disc-artwork") private var disc = false
    private var quiet: Bool {
        idle && !focused && model.player.isPlaying && !showPlaybackStatus && !voiceOver && contrast == .standard
    }

    private var trackTitle: String { model.player.currentTrack?.title ?? "选择一首歌" }
    private var artist: String { model.player.currentTrack?.artist ?? "BBPlayer" }

    private var cover: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { disc.toggle() }
        } label: {
            RecordArtwork(url: model.player.currentTrack?.coverURL, disc: disc,
                          spinning: disc && model.mainWindowVisible && model.player.isPlaying && !reduceMotion)
        }
        .buttonStyle(.plain)
        .disabled(model.player.currentTrack == nil)
        .accessibilityLabel(disc ? "切换为方形封面" : "切换为唱片封面")
        .help(disc ? "切换为方形封面" : "切换为唱片封面")
    }
    @AppStorage("danmaku-enabled") private var danmakuEnabled = false
    @Environment(\.playbackColors) private var colors
    var body: some View {
        GeometryReader { geo in
            ZStack {
                PlaybackBackdrop(url: model.player.currentTrack?.coverURL,
                                 animated: model.player.preferences.fluidBackground && model.mainWindowVisible && model.player.isPlaying)
                let compact = geo.size.width < 660 || geo.size.height < 340
                let layout = compact ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 30))
                layout {
                    VStack(spacing: compact ? 4 : 10) {
                        if compact {
                            compactTrackHeader
                        } else {
                            let side = min(260, max(90, min(geo.size.width * 0.35, geo.size.height - 200)))
                            cover.frame(width: side, height: side)
                                .shadow(color: .black.opacity(0.12), radius: 20, y: 10)
                            trackDescription(compact: false)
                            playbackControls
                        }
                        if model.player.preferences.spectrum && !compact {
                            spectrum
                        }
                        if let message = model.player.errorMessage {
                            Text(message).font(.caption).foregroundStyle(.red).lineLimit(compact ? 2 : 3)
                                .help(message)
                        }
                    }.frame(width: compact ? nil : min(350, geo.size.width * 0.46))
                    LyricsPanel(model: model, spacious: !compact, subdued: quiet)
                        .frame(maxWidth: .infinity)
                }.padding(.horizontal, 18).padding(.vertical, 12)
                if danmakuEnabled && model.mainWindowVisible { DanmakuOverlay(model: model) }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active = phase {
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - lastMotion > 0.5 || idle {
                        lastMotion = now
                        idle = false
                    }
                }
            }
            .task(id: lastMotion) {
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                idle = true
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: quiet)
        }
    }

    private var compactTrackHeader: some View {
        HStack(spacing: 12) {
            cover.frame(width: 56, height: 56)
            trackDescription(compact: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            playbackControls
        }
    }

    private func trackDescription(compact: Bool) -> some View {
        VStack(alignment: compact ? .leading : .center, spacing: compact ? 2 : 5) {
            Text(trackTitle).font(compact ? .headline : .title3.bold()).lineLimit(2).help(trackTitle)
            Text(artist).foregroundStyle(.secondary).lineLimit(1).help(artist)
            if let info = model.player.streamInfo {
                Text(info.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .help(info.summary)
            }
        }
        .multilineTextAlignment(compact ? .leading : .center)
    }

    private var playbackControls: some View {
        HStack(spacing: 6) {
            if model.player.currentTrack != nil {
                Button {
                    showPlaybackStatus = true
                } label: {
                    ToolIcon(symbol: "waveform")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("播放状态")
                .help("播放状态")
                .popover(isPresented: $showPlaybackStatus) {
                    Form { AudioDiagnosticsDetails(model: model) }
                        .formStyle(.grouped)
                        .frame(width: 370, height: 310)
                }
            }
            Menu("\(model.player.snapshot.rate, specifier: "%.3g")×") {
                ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3], id: \.self) { rate in
                    Button("\(rate, specifier: "%.3g")×") { model.player.setRate(rate) }
                }
            }
            .help("播放速度")
            Menu {
                Button("取消定时") { model.player.setSleepTimer(minutes: nil) }
                ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                    Button("\(minutes) 分钟后停止") { model.player.setSleepTimer(minutes: Double(minutes)) }
                }
            } label: {
                Label(model.player.sleepEnd == nil ? "定时" : "已定时", systemImage: "moon.zzz")
            }
            if !model.player.chapters.isEmpty {
                Menu("章节") {
                    ForEach(Array(model.player.chapters.enumerated()), id: \.offset) { _, chapter in
                        Button(chapter.title) { model.player.seek(to: chapter.start) }
                    }
                }
            }
        }
        .menuStyle(.borderlessButton).fixedSize()
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(colors.surface, in: Capsule())
        .onHover { playbackControlsHovered = $0 }
        .opacity(quiet && !playbackControlsHovered && model.player.sleepEnd == nil ? 0.68 : 1)
    }

    private var spectrum: some View {
        Canvas { context, size in
            let bars = model.player.spectrum
            guard !bars.isEmpty else { return }
            let width = size.width / CGFloat(bars.count)
            for index in bars.indices {
                let height = max(2, CGFloat(bars[index]) * size.height)
                let bar = CGRect(x: CGFloat(index) * width, y: size.height - height,
                                 width: max(1, width - 2), height: height)
                context.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(colors.accent.opacity(0.75)))
            }
        }
        .frame(height: 24)
        .accessibilityLabel("实时音频频谱")
    }
}

private struct RecordArtwork: View {
    let url: URL?
    let disc: Bool
    let spinning: Bool
    @State private var elapsed: TimeInterval = 0
    @State private var started: TimeInterval?
    @State private var hovered = false

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                if disc {
                    Circle().fill(AngularGradient(colors: [.black, Color(white: 0.28), .black,
                                                          Color(white: 0.22), .black], center: .center))
                    ForEach(0..<5, id: \.self) { index in
                        Circle().inset(by: CGFloat(index + 1) * side * 0.014)
                            .stroke(.white.opacity(0.12), lineWidth: 0.7)
                    }
                    TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !spinning)) { _ in
                        let now = ProcessInfo.processInfo.systemUptime
                        let seconds = elapsed + (started.map { max(0, now - $0) } ?? 0)
                        Artwork(url: url, radius: 0)
                            .clipShape(Circle())
                            .rotationEffect(.degrees(360 * seconds / 30))
                            .padding(side * 0.09)
                    }
                    Circle().fill(.black).frame(width: side * 0.05, height: side * 0.05)
                        .overlay(Circle().strokeBorder(.white.opacity(0.5)))
                } else {
                    Artwork(url: url, radius: min(22, side * 0.16))
                }
                if hovered {
                    Image(systemName: disc ? "photo" : "opticaldisc")
                        .foregroundStyle(.white).padding(7).background(.black.opacity(0.55), in: Circle())
                        .accessibilityHidden(true)
                }
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
        }
        .onChange(of: spinning, initial: true) { _, value in
            let now = ProcessInfo.processInfo.systemUptime
            if let started { elapsed += max(0, now - started) }
            started = value ? now : nil
        }
    }
}

struct LyricsPanel: View {
    @Bindable var model: AppModel
    var spacious = false
    var subdued = false
    @State private var lyricSearch = ""
    @State private var manualText = ""
    @State private var showMatch = false
    @State private var controlsHovered = false
    @State private var lyricSearchTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            LyricScrollView(model: model, spacious: spacious)
            HStack(spacing: 7) {
                Button("匹配歌词") {
                    lyricSearch = model.player.currentTrack?.title ?? ""
                    manualText = ""
                    model.lyricCandidates = []
                    showMatch = true
                }.disabled(model.player.currentTrack == nil)
                Spacer()
                HStack(spacing: 2) {
                    Button { model.adjustLyricOffset(-0.1) } label: { ToolIcon(symbol: "minus") }
                        .help("歌词偏移减 0.1 秒").accessibilityLabel("歌词偏移减 0.1 秒")
                    Text("\(model.player.lyrics.offset + model.player.preferences.lyricOffset, specifier: "%+.1f")s")
                        .font(.caption.monospacedDigit())
                    Button { model.adjustLyricOffset(0.1) } label: { ToolIcon(symbol: "plus") }
                        .help("歌词偏移加 0.1 秒").accessibilityLabel("歌词偏移加 0.1 秒")
                }.background(.primary.opacity(0.06), in: Capsule())
            }
            .buttonStyle(.borderless).padding(10)
            .onHover { controlsHovered = $0 }
            .opacity(subdued && !showMatch && !controlsHovered ? 0.68 : 1)
            .disabled(model.player.currentTrack == nil)
        }
        .sheet(isPresented: $showMatch, onDismiss: { lyricSearchTask?.cancel() }) { matchSheet }
        .onChange(of: model.player.currentTrack?.id) { _, _ in
            lyricSearchTask?.cancel()
            showMatch = false
        }
    }

    private var matchSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("手动匹配歌词").font(.title2.bold()); Spacer(); Button("完成") { showMatch = false } }
            HStack {
                Picker("来源", selection: $model.lyricSource) {
                    Text("网易云").tag("netease")
                    Text("QQ").tag("qqmusic")
                    Text("酷狗").tag("kugou")
                }.frame(width: 140)
                MusicSearchField(placeholder: "歌名 / 歌手", text: $lyricSearch).onSubmit(searchLyrics)
                Button("搜索", action: searchLyrics)
            }
            List(model.lyricCandidates) { candidate in Button { Task { await model.chooseLyrics(candidate); showMatch = false } } label: { HStack { Text(candidate.title); Spacer(); Text(candidate.artist).foregroundStyle(.secondary); Text(MD.time(candidate.duration)) } }.buttonStyle(.plain) }.listStyle(.plain).scrollContentBackground(.hidden).frame(height: 200)
            Text("或粘贴 LRC / SPL 歌词").font(.headline)
            TextEditor(text: $manualText).font(.system(.body, design: .monospaced)).frame(height: 160)
            Button("应用粘贴的歌词") { do { let parsed = LyricsParser.parse(manualText); guard !parsed.lines.isEmpty else { model.message = "没有识别到带时间戳的歌词。"; return }; try model.applyLyrics(parsed); showMatch = false } catch { model.message = error.localizedDescription } }.disabled(manualText.isEmpty)
        }.padding(24).frame(width: 650).buttonStyle(MDButtonStyle())
    }

    private func searchLyrics() {
        let query = lyricSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        lyricSearchTask?.cancel()
        model.lyricCandidates = []
        lyricSearchTask = Task { await model.searchLyrics(query) }
    }
}
struct LyricScrollView: View {
    @Bindable var model: AppModel
    var spacious = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var following = true
    private var presentation: LyricPresentation { (model.player.preferences.lyricPresentation ?? LyricPresentation()).normalized }
    private var position: Double { model.player.position + model.player.preferences.lyricOffset }
    private var index: Int? { model.player.lyrics.index(at: position) }

    var body: some View {
        let lines = model.player.lyrics.lines
        let activeIndex = index
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if !lines.isEmpty {
                    HStack {
                        if following && model.player.lyrics.isInInterlude(at: position) {
                            Label("间奏", systemImage: "music.note").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(following ? "自由浏览" : "回到当前歌词") {
                            following.toggle()
                            if following { scroll(proxy, to: activeIndex ?? 0, animated: true) }
                        }.buttonStyle(.borderless)
                    }.font(.caption).padding(.horizontal, 12)
                }
                GeometryReader { geometry in
                    observeUserScroll(MusicScrollView {
                        if lines.isEmpty {
                            ContentUnavailableView("暂无歌词", systemImage: "text.quote",
                                                   description: Text(model.lyricMessage ?? "选择歌曲后可手动匹配歌词。"))
                                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                        } else {
                            LazyVStack(alignment: .leading, spacing: spacious ? presentation.spacing : min(10, presentation.spacing)) {
                                ForEach(lines.indices, id: \.self) { i in
                                    let line = lines[i]
                                    let active = i == activeIndex
                                    Button {
                                        seek(line)
                                        following = true
                                        scroll(proxy, to: i, animated: true)
                                    } label: { lyric(line, active: active) }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(active ? .isSelected : [])
                                    .id(i)
                                }
                            }
                            .padding(.vertical, max(12, (geometry.size.height - fontSize * 2) / 2))
                            .padding(.horizontal, 12)
                            .background {
                                if #unavailable(macOS 15) {
                                    LyricScrollObserver { following = false }
                                }
                            }
                        }
                    })
                    .mask { lyricMask }
                }
            }
            .onChange(of: activeIndex, initial: true) { _, value in
                if following, let value { scroll(proxy, to: value, animated: true) }
            }
            .onChange(of: model.player.currentTrack?.id) { _, _ in
                following = true
                scroll(proxy, to: activeIndex ?? 0, animated: false)
            }
        }
    }

    @ViewBuilder
    private func observeUserScroll<Content: View>(_ content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollPhaseChange { _, phase in
                if phase == .interacting { following = false }
            }
        } else {
            content
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, to index: Int, animated: Bool) {
        if animated && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.22)) { proxy.scrollTo(index, anchor: .center) }
        } else {
            proxy.scrollTo(index, anchor: .center)
        }
    }

    private var fontSize: Double { spacious ? presentation.fontSize : min(18, presentation.fontSize) }

    private func lyric(_ line: LyricLine, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            WordLine(line: line, position: position + model.player.lyrics.offset, active: active, accent: presentation.accent)
                .font(.system(size: fontSize * (active ? 1 : 0.85), weight: active ? .bold : .medium))
            if model.player.preferences.showRomanization, let roman = line.romanization {
                Text(roman).font(.system(size: fontSize * presentation.translationRatio))
                    .foregroundStyle(.secondary)
            }
            if model.player.preferences.showTranslation, let translation = line.translation {
                Text(translation).font(.system(size: fontSize * presentation.translationRatio))
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.leading)
        .allowsTightening(false)
        .lineSpacing(max(2, fontSize * 0.14))
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var lyricMask: some View {
        if presentation.edgeMask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 16)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
            }
        } else {
            Color.black
        }
    }

    private func seek(_ line: LyricLine) {
        model.player.seek(to: max(0, line.start - model.player.lyrics.offset - model.player.preferences.lyricOffset))
    }
}

// The native notification distinguishes user scrolling from ScrollViewReader updates on macOS 14.
private struct LyricScrollObserver: NSViewRepresentable {
    let onUserScroll: () -> Void

    final class Anchor: NSView {
        var onUserScroll: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard window != nil, let scrollView = enclosingScrollView else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(userScrolled(_:)),
                                                   name: NSScrollView.willStartLiveScrollNotification,
                                                   object: scrollView)
        }

        @objc private func userScrolled(_ notification: Notification) { onUserScroll?() }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.onUserScroll = onUserScroll }
}

struct WordLine: View {
    @Environment(\.playbackColors) private var colors
    let line: LyricLine
    let position: Double
    let active: Bool
    var accent = true
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        if line.words.isEmpty || !active {
            Text(line.text).foregroundStyle(Color.primary.opacity(active || contrast == .increased ? 1 : 0.50))
        }
        else {
            line.words.reduce(Text("")) { result, word in
                let fraction = max(0, min(1, (position - word.start) / max(0.01, word.end - word.start)))
                return result + Text(word.text).foregroundColor(wordColor(fraction))
            }
        }
    }
    private func wordColor(_ fraction: Double) -> Color {
        if fraction >= 1 { return .primary }
        let pending = Color.primary.opacity(contrast == .increased ? 0.88 : 0.64)
        if fraction <= 0 { return pending }
        let highlight = accent ? colors.accent : Color.primary
        if #available(macOS 15, *) { return pending.mix(with: highlight, by: fraction) }
        return highlight.opacity(0.55 + 0.45 * fraction)
    }
}

enum PlaybackPanel: Hashable {
    case queue, lyrics

    var title: String { self == .queue ? "播放队列" : "歌词" }
    var symbol: String { self == .queue ? "list.bullet" : "quote.bubble" }
}

struct PlaybackBar: View {
    @Bindable var model: AppModel
    let panel: PlaybackPanel?
    @Environment(\.playbackColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let centerWidth: CGFloat
    let panelFocus: FocusState<PlaybackPanel?>.Binding
    let toggle: (PlaybackPanel) -> Void

    var body: some View {
        let player = model.player
        let volume = PlaybackAdjustment.volume(player.preferences.volume, delta: 0, precise: false)
        HStack(spacing: 12) {
            Button { model.showPlayer.toggle() } label: {
                HStack(spacing: 10) {
                    Artwork(url: player.currentTrack?.coverURL, radius: 6).frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(player.currentTrack?.title ?? "还没有播放歌曲").font(.headline).lineLimit(1)
                        Text(player.currentTrack?.artist ?? "双击歌曲开始播放").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 174, maxWidth: .infinity, alignment: .leading)
            .help(player.currentTrack.map { "\($0.title) · \($0.artist)" } ?? "正在播放")
            .accessibilityLabel("正在播放：\(player.currentTrack?.title ?? "无歌曲")")

            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    CircleControl(symbol: "shuffle", label: "随机播放", active: player.snapshot.shuffled) {
                        player.toggleShuffle()
                        model.notice = player.snapshot.shuffled ? "随机播放已开启" : "随机播放已关闭"
                    }
                    CircleControl(symbol: "backward.end.fill", label: "上一首") { player.previous() }
                    CircleControl(symbol: player.isPlaybackRequested ? "pause.fill" : "play.fill", label: player.isPlaybackRequested ? "暂停" : "播放", prominent: true) { player.toggle() }
                    CircleControl(symbol: "forward.end.fill", label: "下一首") { player.next() }
                    CircleControl(symbol: player.snapshot.repeatMode == .track ? "repeat.1" : "repeat", label: repeatLabel, active: player.snapshot.repeatMode != .off) {
                        switch player.snapshot.repeatMode {
                        case .off: player.setRepeat(.queue)
                        case .queue: player.setRepeat(.track)
                        case .track: player.setRepeat(.off)
                        }
                        model.notice = repeatLabel
                    }
                }.disabled(player.currentTrack == nil)
                PlaybackTimeline(model: model, previewBelow: true)
            }.frame(width: centerWidth)

            HStack(spacing: 6) {
                Image(systemName: volume == 0 ? "speaker.slash" : "speaker.wave.2")
                    .frame(width: 22)
                    .foregroundStyle(.secondary).accessibilityHidden(true)
                VolumeSlider(value: $model.player.preferences.volume)
                    .frame(width: 68, height: 24)
                    .help("滚轮调节播放器音量 · \(Int((volume * 100).rounded()))%")
                panelButton(.lyrics).disabled(model.showPlayer)
                panelButton(.queue)
            }.fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 174, maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 14).padding(.vertical, 8)
        .background {
            Capsule().fill(.regularMaterial)
                .overlay(Capsule().fill(colors.surface.opacity(opaque ? 1 : 0.68)))
                .overlay(Capsule().strokeBorder(.primary.opacity(0.09)))
                .shadow(color: .black.opacity(0.065), radius: 6, y: 2)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    private var repeatLabel: String {
        switch model.player.snapshot.repeatMode {
        case .off: "循环关闭"
        case .queue: "列表循环"
        case .track: "单曲循环"
        }
    }

    private func panelButton(_ item: PlaybackPanel) -> some View {
        CircleControl(symbol: item.symbol, label: item.title, active: panel == item) {
            toggle(item)
        }
        .focused(panelFocus, equals: item)
    }
}

enum PlaybackAdjustment {
    static func volume(_ current: Double, delta: Double, precise: Bool) -> Double {
        guard current.isFinite else { return 0 }
        guard delta.isFinite else { return min(1, max(0, current)) }
        return min(1, max(0, current + min(0.08, max(-0.08, delta * (precise ? 0.002 : 0.04)))))
    }

    static func previewTime(at x: CGFloat, width: CGFloat, duration: Double, thumbInset: CGFloat = 0) -> Double? {
        guard width.isFinite, duration.isFinite, duration > 0, x.isFinite,
              thumbInset.isFinite, thumbInset >= 0, width > thumbInset * 2 else { return nil }
        return min(1, max(0, (x - thumbInset) / (width - thumbInset * 2))) * duration
    }
}

private struct VolumeSlider: NSViewRepresentable {
    @Binding var value: Double
    @Environment(\.isEnabled) private var enabled

    final class WheelSlider: NSSlider {
        var changed: ((Double) -> Void)?
        @objc func applyVolume() { changed?(doubleValue) }

        override func scrollWheel(with event: NSEvent) {
            guard isEnabled, event.momentumPhase.isEmpty else { return }
            let delta = event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1)
            let next = PlaybackAdjustment.volume(doubleValue, delta: delta, precise: event.hasPreciseScrollingDeltas)
            if next != doubleValue { doubleValue = next; applyVolume() }
        }
    }

    func makeNSView(context: Context) -> WheelSlider {
        let slider = WheelSlider()
        slider.minValue = 0
        slider.maxValue = 1
        slider.isContinuous = true
        slider.target = slider
        slider.action = #selector(WheelSlider.applyVolume)
        slider.setAccessibilityLabel("音量")
        return slider
    }

    func updateNSView(_ slider: WheelSlider, context: Context) {
        let displayedValue = PlaybackAdjustment.volume(value, delta: 0, precise: false)
        slider.changed = { value = $0 }
        slider.isEnabled = enabled
        slider.doubleValue = displayedValue
        slider.setAccessibilityValueDescription("\(Int((displayedValue * 100).rounded()))%")
    }
}

// Keep a stale drag cancelled through mouse-up so its final event cannot seek a new song.
struct PlaybackScrub {
    private let trackID: String
    private(set) var position: Double?

    init(trackID: String, position: Double) {
        self.trackID = trackID
        self.position = position
    }

    mutating func invalidate() { position = nil }

    mutating func update(_ value: Double, for current: String?) {
        guard current == trackID, position != nil else { invalidate(); return }
        position = value
    }

    func target(for current: String?, duration: Double) -> Double? {
        guard current == trackID, let position, position.isFinite, duration.isFinite, duration > 0 else { return nil }
        return min(duration, max(0, position))
    }
}

struct PlaybackTimeline: View {
    @Bindable var model: AppModel
    var previewBelow = false
    @State private var scrub: PlaybackScrub?
    @State private var hoverX: CGFloat?

    var body: some View {
        let player = model.player
        let trackID = player.currentTrack?.id
        let duration = player.duration.isFinite ? max(0, player.duration) : 0
        let upperBound = duration > 0 ? duration : 1
        let preview = scrub?.target(for: trackID, duration: duration)
        let shownPosition = preview ?? player.position
        HStack(spacing: 8) {
            Text(MD.time(shownPosition)).accessibilityHidden(true)
            Slider(value: Binding(get: {
                let value = scrub?.target(for: player.currentTrack?.id, duration: duration) ?? player.position
                return value.isFinite ? min(upperBound, max(0, value)) : 0
            }, set: { value in
                if scrub != nil {
                    scrub?.update(value, for: player.currentTrack?.id)
                } else if trackID == player.currentTrack?.id, duration > 0 {
                    player.seek(to: value)
                }
            }), in: 0...upperBound, onEditingChanged: { editing in
                if editing, let trackID {
                    scrub = PlaybackScrub(trackID: trackID, position: player.position)
                } else {
                    if let target = scrub?.target(for: player.currentTrack?.id, duration: player.duration) {
                        player.seek(to: target)
                    }
                    scrub = nil
                }
            })
            .controlSize(.small).disabled(duration <= 0 || trackID == nil)
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hoverX = point.x
                case .ended: hoverX = nil
                }
            }
            .onChange(of: trackID) { _, _ in
                hoverX = nil
                scrub?.invalidate()
            }
            .onDisappear { hoverX = nil; scrub = nil }
            .overlay {
                GeometryReader { geo in
                    if let hoverX,
                       let seconds = PlaybackAdjustment.previewTime(at: hoverX, width: geo.size.width,
                                                                   duration: duration, thumbInset: 6) {
                        Text(MD.time(preview ?? seconds))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.regularMaterial, in: Capsule()).fixedSize()
                            .position(x: min(geo.size.width - 6, max(6, hoverX)),
                                      y: previewBelow ? geo.size.height + 7 : -13)
                    }
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            }
            .accessibilityLabel("播放进度")
            .accessibilityValue("\(MD.time(shownPosition)) / \(MD.time(duration))")
            Text(MD.time(duration)).accessibilityHidden(true)
        }
        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }
}

private struct PlaybackBackdrop: View {
    @Environment(\.playbackColors) private var colors
    let url: URL?
    let animated: Bool
    @State private var image: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                colors.backdrop
                if let image, !reduceTransparency {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .blur(radius: 45)
                        .saturation(1.2)
                        .opacity(scheme == .dark ? 0.32 : 0.24)
                }
                LinearGradient(colors: [colors.accent.opacity(0.10), .clear, colors.backdrop.opacity(0.62)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if animated && !reduceMotion && !reduceTransparency {
                    TimelineView(.animation(minimumInterval: 1 / 12)) { frame in
                        let position = 0.5 + 0.23 * sin(frame.date.timeIntervalSinceReferenceDate / 6)
                        RadialGradient(colors: [colors.accent.opacity(0.14), .clear], center: UnitPoint(x: position, y: 0.5),
                                       startRadius: 8, endRadius: 380)
                    }
                }
            }.clipped()
        }
        .accessibilityHidden(true).allowsHitTesting(false)
        .task(id: url) {
            image = nil
            guard let url else { return }
            let loaded = try? await ArtworkLoader.shared.image(url)
            if !Task.isCancelled { image = loaded }
        }
    }
}
