import AppKit
import BBPlayerCore
import SwiftUI

struct PlayerView: View {
    @Bindable var model: AppModel
    @State private var showPlaybackStatus = false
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
                            HStack(spacing: 12) {
                                Artwork(url: model.player.currentTrack?.coverURL, radius: 10).frame(width: 60, height: 60)
                                VStack(alignment: .leading) {
                                    Text(model.player.currentTrack?.title ?? "选择一首歌").font(.headline).lineLimit(1)
                                    Text(model.player.currentTrack?.artist ?? "BBPlayer").foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                            }
                        } else {
                            Artwork(url: model.player.currentTrack?.coverURL, radius: 24).aspectRatio(1, contentMode: .fit).frame(width: min(260, max(90, min(geo.size.width * 0.35, geo.size.height - 235)))).shadow(color: .black.opacity(0.12), radius: 20, y: 10)
                            VStack(spacing: 7) { Text(model.player.currentTrack?.title ?? "选择一首歌").font(.title3.bold()).lineLimit(2); Text(model.player.currentTrack?.artist ?? "BBPlayer").foregroundStyle(.secondary).lineLimit(1) }.multilineTextAlignment(.center)
                        }
                        if let info = model.player.streamInfo { Text(info.summary).font(.caption).foregroundStyle(.secondary).help("当前实际选用的音轨规格") }
                        if model.player.currentTrack != nil {
                            Button("播放状态", systemImage: "waveform") { showPlaybackStatus = true }
                                .buttonStyle(.borderless)
                                .popover(isPresented: $showPlaybackStatus) {
                                    Form { AudioDiagnosticsDetails(model: model) }
                                        .formStyle(.grouped)
                                        .frame(width: 370, height: 310)
                                }
                        }
                        if model.player.preferences.spectrum && !compact {
                            Canvas { context, size in
                                let bars = model.player.spectrum
                                for i in bars.indices {
                                    let width = size.width / CGFloat(bars.count)
                                    let height = max(2, CGFloat(bars[i]) * size.height)
                                    context.fill(Path(roundedRect: CGRect(x: CGFloat(i) * width, y: size.height - height, width: max(1, width - 2), height: height), cornerRadius: 2), with: .color(colors.accent.opacity(0.75)))
                                }
                            }.frame(height: 24).accessibilityLabel("实时音频频谱")
                        }
                        HStack {
                            Menu("\(model.player.snapshot.rate, specifier: "%.3g")×") { ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3], id: \.self) { rate in Button("\(rate, specifier: "%.3g")×") { model.player.setRate(rate) } } }
                            Menu { Button("取消定时") { model.player.setSleepTimer(minutes: nil) }; ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in Button("\(minutes) 分钟后停止") { model.player.setSleepTimer(minutes: Double(minutes)) } } } label: { Label(model.player.sleepEnd == nil ? "定时" : "已定时", systemImage: "moon.zzz") }
                            if !model.player.chapters.isEmpty { Menu("章节") { ForEach(Array(model.player.chapters.enumerated()), id: \.offset) { _, chapter in Button(chapter.title) { model.player.seek(to: chapter.start) } } } }
                        }
                        .menuStyle(.borderlessButton).fixedSize()
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(colors.surface, in: Capsule())
                        if let message = model.player.errorMessage { Text(message).font(.caption).foregroundStyle(.red).lineLimit(3) }
                    }.frame(width: compact ? nil : min(350, geo.size.width * 0.46))
                    LyricsPanel(model: model, spacious: !compact)
                        .frame(maxWidth: .infinity)
                }.padding(.horizontal, 18).padding(.vertical, 12)
                if danmakuEnabled && model.mainWindowVisible { DanmakuOverlay(model: model) }
            }
        }
    }
}

struct LyricsPanel: View {
    @Bindable var model: AppModel
    var spacious = false
    @State private var lyricSearch = ""
    @State private var manualText = ""
    @State private var showMatch = false

    var body: some View {
        VStack(spacing: 0) {
            LyricScrollView(model: model, spacious: spacious)
            HStack(spacing: 7) {
                Button("匹配歌词") {
                    lyricSearch = model.player.currentTrack?.title ?? ""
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
            .disabled(model.player.currentTrack == nil)
        }
        .sheet(isPresented: $showMatch) { matchSheet }
    }

    private var matchSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("手动匹配歌词").font(.title2.bold()); Spacer(); Button("完成") { showMatch = false } }
            HStack { Picker("来源", selection: $model.lyricSource) { Text("网易云").tag("netease"); Text("QQ").tag("qqmusic"); Text("酷狗").tag("kugou") }.frame(width: 140); MusicSearchField(placeholder: "歌名 / 歌手", text: $lyricSearch).onSubmit { Task { await model.searchLyrics(lyricSearch) } }; Button("搜索") { Task { await model.searchLyrics(lyricSearch) } } }
            List(model.lyricCandidates) { candidate in Button { Task { await model.chooseLyrics(candidate); showMatch = false } } label: { HStack { Text(candidate.title); Spacer(); Text(candidate.artist).foregroundStyle(.secondary); Text(MD.time(candidate.duration)) } }.buttonStyle(.plain) }.listStyle(.plain).scrollContentBackground(.hidden).frame(height: 200)
            Text("或粘贴 LRC / SPL 歌词").font(.headline)
            TextEditor(text: $manualText).font(.system(.body, design: .monospaced)).frame(height: 160)
            Button("应用粘贴的歌词") { do { let parsed = LyricsParser.parse(manualText); guard !parsed.lines.isEmpty else { model.message = "没有识别到带时间戳的歌词。"; return }; try model.applyLyrics(parsed); showMatch = false } catch { model.message = error.localizedDescription } }.disabled(manualText.isEmpty)
        }.padding(24).frame(width: 650).buttonStyle(MDButtonStyle())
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
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if !model.player.lyrics.lines.isEmpty {
                    HStack {
                        if following && model.player.lyrics.isInInterlude(at: position) {
                            Label("间奏", systemImage: "music.note").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(following ? "自由浏览" : "回到当前歌词") {
                            following.toggle()
                            if following { scroll(proxy, to: index ?? 0, animated: true) }
                        }.buttonStyle(.borderless)
                    }.font(.caption).padding(.horizontal, 12)
                }
                GeometryReader { geometry in
                    observeUserScroll(MusicScrollView {
                        if model.player.lyrics.lines.isEmpty {
                            ContentUnavailableView("暂无歌词", systemImage: "text.quote",
                                                   description: Text(model.lyricMessage ?? "选择歌曲后可手动匹配歌词。"))
                                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                        } else {
                            LazyVStack(alignment: .leading, spacing: spacious ? presentation.spacing : min(10, presentation.spacing)) {
                                ForEach(Array(model.player.lyrics.lines.enumerated()), id: \.offset) { i, line in
                                    Button {
                                        seek(line)
                                        following = true
                                        scroll(proxy, to: i, animated: true)
                                    } label: { lyric(line, active: i == index) }
                                        .buttonStyle(.plain)
                                        .accessibilityAddTraits(i == index ? .isSelected : [])
                                        .id(i)
                                }
                            }
                            .padding(.vertical, max(12, (geometry.size.height - fontSize * 2) / 2))
                            .padding(.horizontal, 12)
                        }
                    })
                    .mask { lyricMask }
                }
            }
            .onChange(of: index, initial: true) { _, value in
                if following, let value { scroll(proxy, to: value, animated: true) }
            }
            .onChange(of: model.player.currentTrack?.id) { _, _ in
                following = true
                scroll(proxy, to: index ?? 0, animated: false)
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
            withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) { proxy.scrollTo(index, anchor: .center) }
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
                Text(roman).font(.system(size: fontSize * presentation.translationRatio)).foregroundStyle(.secondary)
            }
            if model.player.preferences.showTranslation, let translation = line.translation {
                Text(translation).font(.system(size: fontSize * presentation.translationRatio)).foregroundStyle(.secondary)
            }
        }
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

struct WordLine: View {
    @Environment(\.playbackColors) private var colors
    let line: LyricLine
    let position: Double
    let active: Bool
    var accent = true
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if line.words.isEmpty || !active { Text(line.text).foregroundStyle(active ? Color.primary : .secondary) }
        else {
            line.words.reduce(Text("")) { result, word in
                let fraction = max(0, min(1, (position - word.start) / max(0.01, word.end - word.start)))
                return result + Text(word.text).foregroundColor(wordColor(fraction))
            }
        }
    }
    private func wordColor(_ fraction: Double) -> Color {
        if fraction >= 1 { return .primary }
        let pending = Color.secondary.opacity(0.55)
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

struct PlaybackBar<PanelContent: View>: View {
    @Bindable var model: AppModel
    let panel: PlaybackPanel?
    @Environment(\.playbackColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let centerWidth: CGFloat
    let inlinePanel: Bool
    let panelFocus: FocusState<PlaybackPanel?>.Binding
    let toggle: (PlaybackPanel) -> Void
    let close: (PlaybackPanel) -> Void
    let panelContent: (PlaybackPanel) -> PanelContent
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let player = model.player
        HStack(spacing: 15) {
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
            .frame(minWidth: 190, maxWidth: .infinity, alignment: .leading)
            .help("正在播放")
            .accessibilityLabel("正在播放：\(player.currentTrack?.title ?? "无歌曲")")

            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    CircleControl(symbol: "shuffle", label: "随机播放", active: player.snapshot.shuffled) { player.toggleShuffle() }
                    CircleControl(symbol: "backward.end.fill", label: "上一首") { player.previous() }
                    CircleControl(symbol: player.isPlaybackRequested ? "pause.fill" : "play.fill", label: player.isPlaybackRequested ? "暂停" : "播放", prominent: true) { player.toggle() }
                    CircleControl(symbol: "forward.end.fill", label: "下一首") { player.next() }
                    CircleControl(symbol: player.snapshot.repeatMode == .track ? "repeat.1" : "repeat", label: repeatLabel, active: player.snapshot.repeatMode != .off) {
                        switch player.snapshot.repeatMode {
                        case .off: player.setRepeat(.queue)
                        case .queue: player.setRepeat(.track)
                        case .track: player.setRepeat(.off)
                        }
                    }
                }.disabled(player.currentTrack == nil)
                PlaybackTimeline(model: model)
            }.frame(width: centerWidth)

            HStack(spacing: 6) {
                Image(systemName: "speaker.wave.2").foregroundStyle(.secondary).accessibilityHidden(true)
                Slider(value: $model.player.preferences.volume, in: 0...1).frame(width: 68).accessibilityLabel("音量")
                panelButton(.lyrics).disabled(model.showPlayer)
                panelButton(.queue)
            }.frame(minWidth: 190, maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 18).padding(.vertical, 8)
         .background {
            Capsule().fill(.regularMaterial)
                .overlay(Capsule().fill(colors.surface.opacity(opaque ? 1 : 0.68)))
                .overlay(Capsule().strokeBorder(.primary.opacity(0.09)))
                .shadow(color: .black.opacity(0.12), radius: 9, y: 3)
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
        Button { toggle(item) } label: {
            Image(systemName: item.symbol)
                .frame(width: 32, height: 32)
                .background(panel == item ? colors.selection : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focused(panelFocus, equals: item)
        .help(item.title).accessibilityLabel(item.title)
        .accessibilityAddTraits(panel == item ? .isSelected : [])
        .popover(isPresented: Binding(get: { !inlinePanel && panel == item }, set: { visible in
            if !visible && !inlinePanel { close(item) }
        }), arrowEdge: .top) {
            panelContent(item)
                .frame(width: 330, height: 430)
                .onExitCommand { close(item) }
        }
    }
}

struct PlaybackTimeline: View {
    @Bindable var model: AppModel
    @State private var scrub: Double?
    @State private var scrubTrackID: String?

    var body: some View {
        let player = model.player
        let trackID = player.currentTrack?.id
        let duration = player.duration.isFinite ? max(0, player.duration) : 0
        let upperBound = max(1, duration)
        HStack(spacing: 8) {
            Text(MD.time(scrub ?? player.position)).accessibilityHidden(true)
            Slider(value: Binding(get: {
                let position = scrub ?? player.position
                return position.isFinite ? min(upperBound, max(0, position)) : 0
            }, set: { value in
                if scrub != nil {
                    if scrubTrackID == trackID { scrub = value }
                } else {
                    player.seek(to: value)
                }
            }), in: 0...upperBound, onEditingChanged: { editing in
                if editing {
                    scrubTrackID = trackID
                    scrub = player.position
                } else {
                    if let scrub, scrubTrackID == trackID { player.seek(to: scrub) }
                    scrub = nil
                    scrubTrackID = nil
                }
            })
            .controlSize(.small).disabled(duration <= 0)
            .accessibilityLabel("播放进度")
            .accessibilityValue("\(MD.time(scrub ?? player.position)) / \(MD.time(duration))")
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

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                colors.backdrop
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .blur(radius: 45)
                        .opacity(scheme == .dark ? 0.24 : 0.19)
                }
                if animated && !reduceMotion {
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
