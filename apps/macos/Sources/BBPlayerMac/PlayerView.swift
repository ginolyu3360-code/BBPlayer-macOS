import AppKit
import BBPlayerCore
import SwiftUI

extension PlaybackSnapshot {
    func skipHelp(forward: Bool) -> String {
        let label = forward ? "下一首" : "上一首"
        guard queue.indices.contains(index) else { return label }
        if forward && shuffled && queue.count > 1 { return "下一首 · 随机播放" }
        let target = forward ? index + 1 : max(index - 1, 0)
        if target == queue.count && repeatMode != .queue { return "已到队尾，点击暂停" }
        let track = queue[target % queue.count]
        let name = track.artist.isEmpty ? track.title : "\(track.title) · \(track.artist)"
        return forward ? "下一首：\(name)" : "上一首：\(name)\n播放超过 3 秒时先回到本首开头"
    }
}

struct PlayerView: View {
    @Bindable var model: AppModel
    var immersive = false
    @AppStorage("player-cover-percent") private var coverPercent = 49
    @State private var showPlaybackStatus = false
    @Environment(\.isFocused) private var focused
    @State private var idle = false
    @State private var lastMotion: TimeInterval = 0
    @State private var playbackControlsHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppStorage("playback-disc-artwork") private var disc = false
    @AppStorage("danmaku-enabled") private var danmakuEnabled = false
    @Environment(\.playbackColors) private var colors

    @AppStorage("playback-plain-background") private var plain = false
    @AppStorage("playback-always-show-controls") private var keepVisible = false

    private var quiet: Bool {
        !keepVisible && idle && !focused && model.player.isPlaying && !showPlaybackStatus && !voiceOver && contrast == .standard
    }

    private var trackTitle: String { model.player.currentTrack?.title ?? "选择一首歌" }
    private var artist: String { model.player.currentTrack?.artist ?? "BBPlayer" }

    var body: some View {
        GeometryReader { geometry in
            let minimumContentHeight: CGFloat = model.player.errorMessage == nil ? 264 : 290
            ZStack {
                if plain {
                    colors.backdrop
                } else {
                    PlaybackBackdrop(url: model.player.currentTrack?.coverURL,
                                     animated: model.stageQuery == nil && model.player.preferences.fluidBackground && model.mainWindowVisible && model.player.isPlaying,
                                     immersive: immersive)
                }
                if geometry.size.height < minimumContentHeight {
                    MusicScrollView {
                        detail(size: CGSize(width: geometry.size.width, height: minimumContentHeight))
                            .frame(height: minimumContentHeight)
                    }
                } else {
                    detail(size: geometry.size)
                }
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

    private func detail(size: CGSize) -> some View {
        let hasLyrics = !model.player.awaitingInitialPlayback && !model.player.lyrics.lines.isEmpty
        let wide = size.width >= 660 && size.height >= (hasLyrics ? 350 : 320)
        let stackedArtwork = !hasLyrics && size.height >= 430
        let compact = !wide && !stackedArtwork
        let showTransport = immersive || !hasLyrics
        let inset: CGFloat = size.width < 470 ? 12 : (immersive ? 36 : 24)
        let gap: CGFloat = wide ? (immersive ? 42 : 28) : (compact ? 6 : 14)
        let width = max(1, size.width - inset * 2)
        let ratio = hasLyrics ? CGFloat(min(56, max(38, coverPercent))) / 100 : 0.49
        let column = min(immersive ? 540 : 450, (width - gap) * ratio)
        let coverSide: CGFloat
        if wide && !hasLyrics {
            coverSide = min(column, size.height - 38)
        } else if wide {
            coverSide = column - 10
        } else if compact {
            coverSide = min(size.height >= 360 ? 80 : 56, width * 0.23)
        } else {
            coverSide = min(width * 0.79, immersive ? 405 : 350)
        }
        let layout = wide ? AnyLayout(HStackLayout(spacing: gap)) : AnyLayout(VStackLayout(spacing: gap))

        return layout {
            if wide && !hasLyrics {
                artwork(side: coverSide)
                    .frame(width: column)
            } else {
                VStack(spacing: compact ? 5 : 10) {
                    if compact {
                        HStack(spacing: 12) {
                            artwork(side: coverSide)
                            trackDescription(compact: true, leading: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        GeometryReader { geometry in
                            let side = min(geometry.size.width, geometry.size.height)
                            artwork(side: side)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(minHeight: 44, maxHeight: coverSide)
                        .layoutPriority(-1)
                        trackDescription(compact: false, leading: false)
                    }
                    trackControls(showTransport: showTransport, compact: compact, width: wide ? column : width)
                }
                .frame(width: wide ? column : nil)
            }

            VStack(alignment: wide && !hasLyrics ? .leading : .center, spacing: 10) {
                if wide && !hasLyrics {
                    trackDescription(compact: false, leading: true)
                    trackControls(showTransport: true, compact: false, width: column)
                }
                LyricsPanel(model: model, spacious: wide, subdued: quiet && hasLyrics, compactEmpty: !hasLyrics, immersive: immersive)
            }
            .frame(maxWidth: hasLyrics ? .infinity : 420)
        }
        .frame(maxWidth: wide ? 1_150 : .infinity, maxHeight: .infinity)
        .padding(.horizontal, inset)
        .padding(.vertical, compact ? 8 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func artwork(side: CGFloat) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { disc.toggle() }
        } label: {
            RecordArtwork(url: model.player.currentTrack?.coverURL, seed: model.player.currentTrack?.id, disc: disc,
                          spinning: disc && model.mainWindowVisible && model.player.isPlaying && !reduceMotion)
                .frame(width: side, height: side)
                .id(model.player.currentTrack?.id)
                .transition(.opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.23), value: model.player.currentTrack?.id)
                .shadow(color: .black.opacity(colors.dark ? 0.34 : 0.18),
                        radius: min(side * 0.07, 25), y: min(side * 0.037, 15))
        }
        .buttonStyle(.plain)
        .disabled(model.player.currentTrack == nil)
        .accessibilityLabel(disc ? "切换为方形封面" : "切换为唱片封面")
        .help(disc ? "切换为方形封面" : "切换为唱片封面")
    }

    private func trackDescription(compact: Bool, leading: Bool) -> some View {
        VStack(alignment: leading ? .leading : .center, spacing: compact ? 2 : 7) {
            Text(trackTitle)
                .font(compact ? .headline : .system(size: immersive ? 34 : 30, weight: .bold))
                .lineLimit(compact ? 2 : 3)
                .help(trackTitle)
                .contentTransition(.opacity)
            Text(artist)
                .font(compact ? .callout : .title3)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(artist)
                .contentTransition(.opacity)
            if let info = model.player.streamInfo {
                Text(info.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(info.summary)
            }
        }
        .multilineTextAlignment(leading ? .leading : .center)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.23), value: model.player.currentTrack?.id)
    }

    private func trackControls(showTransport: Bool, compact: Bool, width: CGFloat) -> some View {
        let controls = playbackControls(iconOnly: width < 260)
        return VStack(spacing: compact ? 4 : 8) {
            if showTransport {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        transport
                        controls
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(spacing: 4) {
                        transport
                        controls
                    }
                }
                PlaybackTimeline(model: model, showsWaveform: !reduceMotion)
                    .frame(maxWidth: 390)
            } else {
                controls
            }
            if model.player.preferences.spectrum && !compact {
                PlaybackSpectrum(player: model.player)
                    .frame(maxWidth: 390)
            }
            if let message = model.player.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(compact ? 2 : 3)
                    .help(message)
            }
        }
    }

    private var transport: some View {
        let player = model.player
        return HStack(spacing: 5) {
            CircleControl(symbol: "backward.end.fill", label: "上一首", helpText: player.snapshot.skipHelp(forward: false)) { player.previous() }
            CircleControl(symbol: player.isPlaybackRequested ? "pause.fill" : "play.fill",
                          label: player.isPlaybackRequested ? "暂停" : "播放", prominent: true) { player.toggle() }
            CircleControl(symbol: "forward.end.fill", label: "下一首", helpText: player.snapshot.skipHelp(forward: true)) { player.next() }
        }
        .fixedSize()
        .disabled(player.currentTrack == nil)
    }

    private func playbackControls(iconOnly: Bool) -> some View {
        HStack(spacing: 6) {
            if model.player.currentTrack != nil {
                PlaybackLikeButton(model: model, compact: true)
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
                Button("播完本首暂停") { model.player.setPauseAtTrackEnd() }
                    .disabled(!model.player.canPauseAtTrackEnd || model.player.pauseAtTrackEnd)
                Button("取消定时") { model.player.setSleepTimer(minutes: nil) }
                    .disabled(!model.player.hasSleepTimer)
                Divider()
                ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                    Button("\(minutes) 分钟后停止") { model.player.setSleepTimer(minutes: Double(minutes)) }
                }
            } label: {
                if iconOnly {
                    Image(systemName: !model.player.hasSleepTimer ? "moon.zzz" : "moon.zzz.fill")
                } else {
                    Label(model.player.pauseAtTrackEnd ? "本首结束" : (model.player.hasSleepTimer ? "已定时" : "定时"), systemImage: "moon.zzz")
                }
            }
            .accessibilityLabel(model.player.sleepDescription)
            .help(model.player.sleepDescription)
            if !model.player.chapters.isEmpty {
                Menu {
                    ForEach(Array(model.player.chapters.enumerated()), id: \.offset) { _, chapter in
                        Button(chapter.title) { model.player.seek(to: chapter.start) }
                    }
                } label: {
                    if iconOnly {
                        Image(systemName: "list.bullet.indent")
                    } else {
                        Text("章节")
                    }
                }
                .accessibilityLabel("章节")
                .help("章节")
            }
        }
        .menuStyle(.borderlessButton).fixedSize()
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(colors.surface, in: Capsule())
        .onHover { playbackControlsHovered = $0 }
        .opacity(quiet && !model.player.lyrics.lines.isEmpty && !playbackControlsHovered && !model.player.hasSleepTimer ? 0.68 : 1)
    }
}

extension NativePlaybackEngine {
    fileprivate var sleepDescription: String {
        if pauseAtTrackEnd { return "播完本首暂停" }
        return hasSleepTimer ? "已开启睡眠定时" : "睡眠定时"
    }

    var awaitingInitialPlayback: Bool { isLoading && streamInfo == nil && position < 0.25 }
}

private struct PlaybackSpectrum: View {
    let player: NativePlaybackEngine
    @Environment(\.playbackColors) private var colors

    var body: some View {
        let bars = player.spectrum
        Canvas { context, size in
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
    let seed: String?
    let disc: Bool
    let spinning: Bool
    @State private var elapsed: TimeInterval = 0
    @State private var started: TimeInterval?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                        Artwork(url: url, radius: 0, seed: seed, thumbnail: side < 90)
                            .clipShape(Circle())
                            .rotationEffect(.degrees(360 * seconds / 30))
                            .padding(side * 0.09)
                    }
                    Circle().fill(.black).frame(width: side * 0.05, height: side * 0.05)
                        .overlay(Circle().strokeBorder(.white.opacity(0.5)))
                } else {
                    let radius = min(24, side * 0.16)
                    Artwork(url: url, radius: radius, seed: seed, thumbnail: side < 90)
                        .overlay {
                            RoundedRectangle(cornerRadius: radius)
                                .strokeBorder(.white.opacity(0.24), lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                }
                if hovered {
                    Image(systemName: disc ? "photo" : "opticaldisc")
                        .foregroundStyle(.white).padding(7).background(.black.opacity(0.55), in: Circle())
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .frame(width: side, height: side)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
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

private struct LyricTimingControls: View {
    @Bindable var model: AppModel

    var body: some View {
        let player = model.player
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("歌词时间").font(.headline)
                Spacer()
                Text("合计 \(player.lyrics.offset + player.preferences.lyricOffset, specifier: "%+.2f") 秒")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            timingRow("本首", value: player.lyrics.offset, set: model.setTrackLyricOffset)
                .disabled(player.lyrics.lines.isEmpty)
            timingRow("全局", value: player.preferences.lyricOffset) { player.preferences.lyricOffset = $0 }
            Text("歌词出现太晚时选提前，太早时选延后。每次调整 0.1 秒。全局设置适用于所有歌曲，可补偿蓝牙延迟。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Toggle("显示翻译", isOn: $model.player.preferences.showTranslation)
                Spacer()
                Toggle("显示罗马音", isOn: $model.player.preferences.showRomanization)
            }.toggleStyle(.checkbox)
        }.padding(16).frame(width: 332)
    }

    private func timingRow(_ title: String, value: Double, set: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button("延后") { set(value - 0.1) }.accessibilityLabel(title + "歌词延后")
            Text("\(value, specifier: "%+.2f") 秒").monospacedDigit().frame(minWidth: 65)
            Button("提前") { set(value + 0.1) }.accessibilityLabel(title + "歌词提前")
            Button("归零") { set(0) }.disabled(value == 0).accessibilityLabel(title + "偏移归零")
        }.controlSize(.small)
    }
}

struct LyricsPanel: View {
    @Bindable var model: AppModel
    var spacious = false
    var subdued = false
    var compactEmpty = false
    var immersive = false
    @State private var lyricSearch = ""
    @State private var manualText = ""
    @State private var showMatch = false
    @State private var showTiming = false
    @State private var findingLine = false
    @State private var lyricJump = 0
    @State private var controlsHovered = false
    @State private var lyricSearchTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: compactEmpty ? 5 : 0) {
            if compactEmpty {
                if model.player.currentTrack != nil {
                    let status = model.player.awaitingInitialPlayback ? "正在准备播放" : model.lyricMessage ?? "暂无歌词"
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(status)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    lyricActions
                }
            } else {
                LyricScrollView(model: model, spacious: spacious, immersive: immersive, jump: lyricJump)
                lyricActions
            }
        }
        .sheet(isPresented: $showMatch, onDismiss: { lyricSearchTask?.cancel() }) { matchSheet }
        .onChange(of: model.player.currentTrack?.id) { _, _ in
            lyricSearchTask?.cancel()
            showMatch = false
            findingLine = false
            showTiming = false
        }
    }

    private var lyricActions: some View {
        HStack(spacing: 7) {
            if compactEmpty {
                Button("匹配歌词", action: beginMatch)
                    .buttonStyle(MDButtonStyle(prominent: true))
            } else {
                Button("匹配歌词", action: beginMatch)
                if !model.player.lyrics.lines.isEmpty {
                    Button { findingLine = true } label: { ToolIcon(symbol: "magnifyingglass") }
                        .help("查找本首歌词").accessibilityLabel("查找本首歌词")
                        .popover(isPresented: $findingLine) {
                            LyricFinder(lines: model.player.lyrics.lines) { line in
                                findingLine = false
                                lyricJump += 1
                                model.player.seek(to: max(0, line.start - model.player.lyrics.offset - model.player.preferences.lyricOffset))
                            }
                        }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                Button { model.setTrackLyricOffset(model.player.lyrics.offset - 0.1) } label: { ToolIcon(symbol: "minus") }
                    .disabled(model.player.lyrics.lines.isEmpty)
                    .help("本首歌词延后 0.1 秒").accessibilityLabel("本首歌词延后 0.1 秒")
                Button { showTiming.toggle() } label: {
                    Label("\(model.player.lyrics.offset + model.player.preferences.lyricOffset, specifier: "%+.2f") 秒",
                          systemImage: "slider.horizontal.3")
                        .font(.callout.monospacedDigit()).padding(.horizontal, 9).padding(.vertical, 6)
                        .background(.primary.opacity(0.06), in: Capsule())
                }
                .help("调整歌词时间和显示").accessibilityLabel("歌词时间与显示")
                .popover(isPresented: $showTiming) { LyricTimingControls(model: model) }
                Button { model.setTrackLyricOffset(model.player.lyrics.offset + 0.1) } label: { ToolIcon(symbol: "plus") }
                    .disabled(model.player.lyrics.lines.isEmpty)
                    .help("本首歌词提前 0.1 秒").accessibilityLabel("本首歌词提前 0.1 秒")
            }.fixedSize()
        }
        .buttonStyle(.borderless)
        .padding(compactEmpty ? 0 : 10)
        .onHover { controlsHovered = $0 }
        .opacity(subdued && !showMatch && !controlsHovered ? 0.68 : 1)
        .disabled(model.player.currentTrack == nil)
    }

    private func beginMatch() {
        lyricSearch = model.player.currentTrack?.title ?? ""
        manualText = ""
        model.lyricCandidates = []
        showMatch = true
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
    var immersive = false
    var jump = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(LyricFocusStyle.key) private var focusStyle = LyricFocusStyle.classic
    @Environment(\.playbackColors) private var focusColors
    @AppStorage(LyricMotion.key) private var motion = LyricMotion.standard
    @State private var following = true
    private var presentation: LyricPresentation { (model.player.preferences.lyricPresentation ?? LyricPresentation()).normalized }
    private var position: Double { model.player.position + model.player.preferences.lyricOffset }
    private var index: Int? { model.player.lyrics.index(at: position) }

    var body: some View {
        let player = model.player
        let awaitingTrack = player.awaitingInitialPlayback
        let lines = awaitingTrack ? [] : player.lyrics.lines
        let interlude = !lines.isEmpty && player.lyrics.isInInterlude(at: position)
        let activeIndex = awaitingTrack ? nil : index
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if !lines.isEmpty {
                    HStack {
                        if player.loopingLine != nil {
                            Button("结束单句循环") { player.clearLineLoop() }.buttonStyle(.borderless)
                        } else if let activeIndex {
                            Button("单句循环") { player.loopLine(activeIndex) }
                                .buttonStyle(.borderless)
                                .disabled(!player.canLoopLine(activeIndex))
                        }
                        if following, let seconds = player.lyrics.interludeSeconds(at: position) {
                            Label("间奏 · \(seconds) 秒", systemImage: "music.note")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(following ? "自由浏览" : "回到当前歌词") {
                            following.toggle()
                            if following { scroll(proxy, to: activeIndex ?? 0, animated: true) }
                        }.buttonStyle(.borderless)
                    }.font(.caption).padding(.horizontal, 12)
                }
                GeometryReader { geometry in
                    if lines.isEmpty {
                        emptyLyrics(awaitingTrack: awaitingTrack)
                    } else {
                        observeUserScroll(MusicScrollView {
                            LazyVStack(alignment: presentation.horizontalAlignment,
                                       spacing: spacious ? presentation.spacing : presentation.spacing * 0.66) {
                                ForEach(lines.indices, id: \.self) { i in
                                    let line = lines[i]
                                    let active = i == activeIndex && !interlude
                                    let distance = activeIndex.map { abs(i - $0) + (interlude ? 1 : 0) } ?? i + 1
                                    Button {
                                        seek(line)
                                        following = true
                                        scroll(proxy, to: i, animated: true)
                                    } label: { lyric(line, active: active, distance: distance) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("复制本句") {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(line.text, forType: .string)
                                        }
                                        Button("循环本句") { player.loopLine(i) }.disabled(!player.canLoopLine(i))
                                        Divider()
                                        Button("本句提前 0.05 秒") { shift(i, by: -0.05) }
                                        Button("本句延后 0.05 秒") { shift(i, by: 0.05) }
                                    }
                                    .accessibilityAddTraits(active ? .isSelected : [])
                                    .id(i)
                                }
                            }
                            .padding(.vertical, max(12, (geometry.size.height - fontSize * 2) / 2))
                            .padding(.horizontal, spacious ? 14 : 12)
                            .background {
                                if #unavailable(macOS 15) {
                                    LyricScrollObserver { following = false }
                                }
                            }
                        })
                        .mask { lyricMask }
                    }
                }
            }
            .onChange(of: jump) {
                following = true
                if let activeIndex { scroll(proxy, to: activeIndex, animated: false) }
            }
            .onChange(of: activeIndex, initial: true) { old, value in
                guard following, let value, lines.indices.contains(value) else { return }
                let interval = lines.indices.contains(value + 1) ? lines[value + 1].start - lines[value].start : nil
                let duration = motion.followDuration(from: old, to: value, interval: interval,
                                                     rate: Double(player.snapshot.rate), reduced: reduceMotion)
                scroll(proxy, to: value, animated: true, duration: duration)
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

    private func scroll(_ proxy: ScrollViewProxy, to index: Int, animated: Bool, duration override: Double? = nil) {
        let duration = override ?? motion.duration(reduced: reduceMotion)
        if animated && duration > 0 {
            withAnimation(.easeInOut(duration: duration)) { proxy.scrollTo(index, anchor: .center) }
        } else {
            proxy.scrollTo(index, anchor: .center)
        }
    }

    private var fontSize: Double {
        spacious ? presentation.fontSize * (immersive ? 1.12 : 1) : max(14, presentation.fontSize * 0.75)
    }

    private func emptyLyrics(awaitingTrack: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: awaitingTrack ? "waveform" : "music.note")
                .font(.title2.weight(.medium))
            Text(awaitingTrack ? "正在准备播放" : "暂无歌词").font(.headline)
            if !awaitingTrack {
                Text(model.lyricMessage ?? (model.player.currentTrack == nil ? "选择歌曲开始播放" : "可通过「匹配歌词」添加"))
                    .font(.caption)
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func lyric(_ line: LyricLine, active: Bool, distance: Int) -> some View {
        VStack(alignment: presentation.horizontalAlignment, spacing: 5) {
            WordLine(line: line, active: active, accent: presentation.accent || focusStyle == .accent || immersive,
                     moving: model.mainWindowVisible && model.player.isPlaying && !reduceMotion) {
                model.player.renderPosition + model.player.lyrics.offset + model.player.preferences.lyricOffset
            }
            .font(.system(size: fontSize, weight: .semibold, design: presentation.fontDesign))
            .foregroundStyle(active && focusStyle == .accent && contrast == .standard ? focusColors.accent : Color.primary)
            if model.player.preferences.showRomanization, let roman = line.romanization {
                Text(roman).font(.system(size: fontSize * presentation.translationRatio, design: presentation.fontDesign))
                    .foregroundStyle(.secondary)
            }
            if model.player.preferences.showTranslation, let translation = line.translation {
                Text(translation).font(.system(size: fontSize * presentation.translationRatio, design: presentation.fontDesign))
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(presentation.textAlignment)
        .allowsTightening(false)
        .lineSpacing(max(2, fontSize * 0.14))
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: presentation.frameAlignment)
        .padding(.vertical, 3)
        .padding(.horizontal, focusStyle == .spotlight ? 9 : 0)
        .background {
            if active && focusStyle == .spotlight {
                RoundedRectangle(cornerRadius: 9).fill(focusColors.selection)
                    .overlay(alignment: .leading) {
                        Capsule().fill(focusColors.accent).frame(width: 3).padding(.vertical, 4)
                    }
            }
        }
        .blur(radius: immersive && following && !reduceMotion && contrast == .standard && motion != .instant
              ? min(1.25, Double(max(0, distance - 1)) * 0.45) : 0)
        .opacity(following ? LyricPresentation.rowOpacity(distance: distance, increasedContrast: contrast == .increased) : 1)
        .animation(reduceMotion || motion == .instant ? nil : .easeInOut(duration: motion == .glide ? 0.24 : 0.16), value: distance)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var lyricMask: some View {
        if presentation.edgeMask, following, contrast == .standard {
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: .black.opacity(0.80), location: 0.06),
                                   .init(color: .black, location: 0.17),
                                   .init(color: .black, location: 0.83),
                                   .init(color: .black.opacity(0.80), location: 0.94),
                                   .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        } else {
            Color.black
        }
    }

    private func shift(_ index: Int, by seconds: Double) {
        guard let document = model.player.lyrics.shiftingLine(index, by: seconds) else {
            model.message = "本句起点不能越过相邻歌词或歌曲开头。"
            return
        }
        do {
            try model.applyLyrics(document)
            model.notice = "本句起点 " + String(format: "%.2f 秒", document.lines[index].start)
        } catch { model.message = error.localizedDescription }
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

extension LyricDocument {
    func interludeSeconds(at position: Double) -> Int? {
        guard isInInterlude(at: position) else { return nil }
        let next = (index(at: position) ?? -1) + 1
        let remaining = ceil(lines[next].start - (position + offset))
        return Int(exactly: remaining)
    }
}

struct TimedText {
    static func lift(progress: Double, count: Int) -> Double {
        guard progress > 0, progress < 1, count > 0 else { return 0 }
        return 1.6 * sin(.pi * (progress * Double(count)).truncatingRemainder(dividingBy: 1))
    }

    let sung: String
    let current: String
    let upcoming: String

    // Interpolate within a timed word without splitting grapheme clusters.
    init(_ word: LyricWord, at time: Double) {
        let progress = word.highlightFraction(at: time)
        guard progress > 0 && progress < 1, !word.text.isEmpty else {
            sung = progress >= 1 ? word.text : ""
            current = ""
            upcoming = progress >= 1 ? "" : word.text
            return
        }
        let count = word.text.count
        let index = word.text.index(word.text.startIndex, offsetBy: min(count - 1, Int(progress * Double(count))))
        sung = String(word.text[..<index])
        current = String(word.text[index])
        upcoming = String(word.text[word.text.index(after: index)...])
    }
}

struct WordLine: View {
    @Environment(\.playbackColors) private var colors
    let line: LyricLine
    let active: Bool
    var accent = true
    var moving = false
    let position: () -> Double
    @AppStorage(LyricGlow.key) private var glow = 0.45
    @AppStorage("lyrics-character-highlight") private var characterHighlight = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        if line.words.isEmpty || !active {
            Text(line.text)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !moving)) { _ in
                let time = position()
                let radius = LyricGlow.radius(time: time, strength: glow,
                                               moving: moving && characterHighlight && !reduceMotion && contrast == .standard)
                line.words.reduce(Text("")) { result, word in
                    let fraction = word.highlightFraction(at: time)
                    guard characterHighlight && !reduceMotion && fraction > 0 && fraction < 1 else {
                        return result + Text(word.text).foregroundColor(wordColor(fraction))
                    }
                    let parts = TimedText(word, at: time)
                    let sung = Text(parts.sung).foregroundColor(wordColor(1))
                    let current = Text(parts.current).foregroundColor(wordColor(1)).underline()
                        .baselineOffset(TimedText.lift(progress: fraction, count: word.text.count))
                    let upcoming = Text(parts.upcoming).foregroundColor(wordColor(0))
                    return result + sung + current + upcoming
                }
                .shadow(color: radius > 0 ? colors.accent.opacity(0.5) : .clear, radius: radius)
                .accessibilityLabel(line.text)
            }
        }
    }
    private func wordColor(_ fraction: Double) -> Color {
        let highlight = accent && contrast == .standard ? colors.accent : Color.primary
        if fraction >= 1 { return highlight }
        let pending = Color.primary.opacity(contrast == .increased ? 0.8 : 0.52)
        if fraction <= 0 { return pending }
        return highlight.opacity(0.52 + 0.48 * fraction)
    }
}

enum PlaybackPanel: Hashable {
    case queue, lyrics

    var title: String { self == .queue ? "播放队列" : "歌词" }
    var symbol: String { self == .queue ? "list.bullet" : "quote.bubble" }
}

private struct PlaybackLikeButton: View {
    let model: AppModel
    var compact = false
    @Environment(\.playbackColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let liked = model.currentTrackIsLiked
        let label = liked ? "取消喜欢" : "喜欢这首歌"
        Button { model.toggleCurrentTrackLike() } label: {
            ToolIcon(symbol: liked ? "heart.fill" : "heart")
                .foregroundStyle(liked ? colors.accent : .secondary)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .controlSize(compact ? .small : .regular)
        .disabled(model.player.currentTrack?.source != "bilibili")
        .accessibilityLabel(label)
        .accessibilityAddTraits(liked ? .isSelected : [])
        .help(label)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: liked)
    }
}

struct PlaybackBar: View {
    @Bindable var model: AppModel
    let panel: PlaybackPanel?
    @Environment(\.playbackColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveringArtwork = false
    let centerWidth: CGFloat
    let panelFocus: FocusState<PlaybackPanel?>.Binding
    let toggle: (PlaybackPanel) -> Void

    var body: some View {
        let player = model.player
        let volume = PlaybackAdjustment.volume(player.preferences.volume, delta: 0, precise: false)
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Button { model.showPlayer.toggle() } label: {
                    HStack(spacing: 9) {
                        Artwork(url: player.currentTrack?.coverURL, radius: 8, seed: player.currentTrack?.id, thumbnail: true)
                            .frame(width: 44, height: 44)
                            .overlay {
                                if hoveringArtwork {
                                    Image(systemName: model.showPlayer ? "chevron.down" : "chevron.up")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .background(.black.opacity(0.57), in: RoundedRectangle(cornerRadius: 8))
                                        .accessibilityHidden(true)
                                }
                            }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(player.currentTrack?.title ?? "还没有播放歌曲").font(.headline).lineLimit(1)
                            Text(player.currentTrack?.artist ?? "双击歌曲开始播放").font(.caption)
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        .contentTransition(.opacity)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: player.currentTrack?.id)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveringArtwork = $0 }
                .help(player.currentTrack.map { "\($0.title) · \($0.artist)" } ?? "正在播放")
                .accessibilityLabel("正在播放：\(player.currentTrack?.title ?? "无歌曲")")
                if player.currentTrack?.source == "bilibili" {
                    PlaybackLikeButton(model: model)
                }
            }
            .frame(minWidth: 164, maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 4) {
                HStack(spacing: 9) {
                    CircleControl(symbol: "shuffle", label: "随机播放", active: player.snapshot.shuffled) {
                        model.togglePlaybackShuffle()
                    }
                    CircleControl(symbol: "backward.end.fill", label: "上一首", helpText: player.snapshot.skipHelp(forward: false)) { player.previous() }
                    CircleControl(symbol: player.isPlaybackRequested ? "pause.fill" : "play.fill", label: player.isPlaybackRequested ? "暂停" : "播放", prominent: true) { player.toggle() }
                    CircleControl(symbol: "forward.end.fill", label: "下一首", helpText: player.snapshot.skipHelp(forward: true)) { player.next() }
                    CircleControl(symbol: player.snapshot.repeatMode == .track ? "repeat.1" : "repeat", label: model.repeatLabel, active: player.snapshot.repeatMode != .off) {
                        model.cyclePlaybackRepeat()
                    }
                }.disabled(player.currentTrack == nil)
                PlaybackTimeline(model: model, previewBelow: true, showsWaveform: true)
            }.frame(width: centerWidth)

            HStack(spacing: 5) {
                Button { model.toggleMute() } label: {
                    Image(systemName: volume == 0 ? "speaker.slash" : "speaker.wave.2").frame(width: 22)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(volume == 0 ? "恢复音量" : "静音")
                .help(volume == 0 ? "恢复音量 (⌘0)" : "静音 (⌘0)")
                VolumeSlider(value: $model.player.preferences.volume)
                    .frame(width: 68, height: 24)
                    .help("滚轮调节播放器音量 · \(Int((volume * 100).rounded()))%")
                panelButton(.lyrics).disabled(model.showPlayer)
                panelButton(.queue).keyboardShortcut("l", modifiers: [.command, .shift])
            }.fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 164, maxWidth: .infinity, alignment: .trailing)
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

struct VolumeSlider: NSViewRepresentable {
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
    var showsWaveform = false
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
                if showsWaveform && player.preferences.waveformProgress == true && player.waveformVisible && duration > 0 {
                    LiveWaveformTrack(player: player, progress: shownPosition / duration)
                        .frame(height: 20)
                        .padding(.horizontal, 6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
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

private struct LiveWaveformTrack: View {
    let player: NativePlaybackEngine
    let progress: Double
    @Environment(\.playbackColors) private var colors

    var body: some View {
        let peaks = player.waveform
        Canvas { context, size in
            guard !peaks.isEmpty else { return }
            let spacing = size.width / CGFloat(peaks.count)
            let width = max(1, min(2.3, spacing * 0.5))
            var played = Path()
            var pending = Path()
            for (index, sample) in peaks.enumerated() {
                let x = (CGFloat(index) + 0.5) * spacing
                let height = CGFloat(sample.squareRoot()) * size.height
                guard height >= 1 else { continue }
                let bar = CGRect(x: x - width / 2, y: (size.height - height) / 2, width: width, height: height)
                if Double(x / size.width) <= progress {
                    played.addRoundedRect(in: bar, cornerSize: CGSize(width: width / 2, height: width / 2))
                } else {
                    pending.addRoundedRect(in: bar, cornerSize: CGSize(width: width / 2, height: width / 2))
                }
            }
            context.fill(played, with: .color(colors.accent))
            context.fill(pending, with: .color(.primary.opacity(0.3)))
        }
    }
}

struct PlaybackBackdrop: View {
    @AppStorage(BackdropQuality.key) private var quality = BackdropQuality.normal
    @AppStorage(BackdropMotion.key) private var motion = BackdropMotion.glow
    @Environment(\.playbackColors) private var colors
    let url: URL?
    let animated: Bool
    let immersive: Bool
    @AppStorage("player-background-blur") private var blur = 0
    @State private var wash: ArtworkWash?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geometry in
            let radius = max(geometry.size.width, geometry.size.height) * 0.78
            let dark = scheme == .dark
            let strength = (dark ? 0.56 : 0.40) * (immersive ? 1.14 : 1) * (contrast == .increased ? 0.4 : 1)
            ZStack {
                colors.backdrop
                if !reduceTransparency {
                    if blur > 0, let url {
                        Artwork(url: url, radius: 0)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped().blur(radius: CGFloat(blur)).opacity(contrast == .increased ? 0.08 : 0.21)
                    }
                    let points = [UnitPoint(x: 0.19, y: 0.23), UnitPoint(x: 0.58, y: 0.04),
                                  UnitPoint(x: 0.07, y: 0.92), UnitPoint(x: 0.91, y: 0.74)]
                    let weights = [1.0, 0.73, 0.76, 0.59]
                    ZStack {
                        ForEach(points.indices, id: \.self) { index in
                            let color = wash?.colors[index] ?? colors.accent
                            let intensity = strength * weights[index] * (wash == nil ? 0.46 : 1)
                            RadialGradient(stops: [.init(color: color.opacity(intensity), location: 0),
                                                   .init(color: color.opacity(intensity * 0.55), location: 0.34),
                                                   .init(color: .clear, location: 1)],
                                           center: points[index], startRadius: 0,
                                           endRadius: radius * (index == 0 ? 0.86 : 0.67))
                        }
                    }
                    .id(wash?.url)
                    .transition(.opacity)
                    if animated && !reduceMotion {
                        TimelineView(.animation(minimumInterval: quality.interval)) { frame in
                            let phase = frame.date.timeIntervalSinceReferenceDate * 0.24
                            ForEach(0..<quality.layers(motion), id: \.self) { layer in
                                let color = wash?.colors[layer] ?? colors.accent
                                RadialGradient(colors: [color.opacity(strength * (motion == .glow ? 0.49 : 0.43)), .clear],
                                               center: motion.center(at: phase, layer: layer), startRadius: 0,
                                               endRadius: radius * (motion == .glow ? 0.73 : 0.56))
                            }
                        }
                    }
                    LinearGradient(stops: [.init(color: .clear, location: 0),
                                           .init(color: colors.backdrop.opacity(0.12), location: 0.54),
                                           .init(color: colors.backdrop.opacity(dark ? 0.53 : 0.45), location: 1)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    if immersive && geometry.size.width >= 660 && geometry.size.height >= 350 {
                        LinearGradient(colors: [.clear, colors.backdrop.opacity(dark ? 0.30 : 0.24)],
                                       startPoint: UnitPoint(x: 0.35, y: 0.5), endPoint: .trailing)
                    }
                }
            }.clipped()
        }
        .accessibilityHidden(true).allowsHitTesting(false)
        .task(id: reduceTransparency ? nil : url) {
            guard !reduceTransparency, let url else { wash = nil; return }
            let loaded = try? await ArtworkLoader.shared.image(url, thumbnail: true)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.34)) {
                wash = loaded.flatMap { ArtworkWash(url: url, artwork: $0) }
            }
        }
    }
}

private struct ArtworkWash {
    let url: URL
    let colors: [Color]

    init?(url: URL, artwork: NSImage) {
        let side = 12
        guard let image = artwork.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        self.url = url
        colors = (0..<4).map { quadrant in
            var red = 0.0, green = 0.0, blue = 0.0, weight = 0.0
            let xStart = (quadrant % 2) * side / 2, yStart = (quadrant / 2) * side / 2
            for y in yStart..<(yStart + side / 2) {
                for x in xStart..<(xStart + side / 2) {
                    let offset = (y * side + x) * 4
                    guard pixels[offset + 3] > 180 else { continue }
                    let r = Double(pixels[offset]) / 255
                    let g = Double(pixels[offset + 1]) / 255
                    let b = Double(pixels[offset + 2]) / 255
                    let chroma = max(r, g, b) - min(r, g, b)
                    let contribution = 0.12 + chroma * chroma * 4.4
                    red += r * contribution
                    green += g * contribution
                    blue += b * contribution
                    weight += contribution
                }
            }
            guard weight > 0 else { return Color(white: 0.5) }
            let color = NSColor(srgbRed: red / weight, green: green / weight, blue: blue / weight, alpha: 1)
            return Color(hue: color.hueComponent, saturation: min(0.94, color.saturationComponent * 1.62),
                         brightness: min(0.89, max(0.43, color.brightnessComponent * 1.12)))
        }
    }
}
