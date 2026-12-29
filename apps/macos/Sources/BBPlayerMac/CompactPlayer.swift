import AppKit
import SwiftUI

/// Uses the main playback engine; closing this panel never changes playback.
@MainActor final class CompactPlayerController: NSObject, NSWindowDelegate {
    private weak var model: AppModel?
    private var panel: NSPanel?
    private let frameKey = "compact-player-frame-v1"
    private let pinKey = "compact-player-pin-v1"
    init(model: AppModel) {
        self.model = model
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    func toggle() {
        if let panel, panel.isVisible { panel.close(); return }
        guard let model else { return }
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 160), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        window.title = "BBPlayer · 迷你播放器"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        let pinned = UserDefaults.standard.bool(forKey: pinKey)
        window.level = pinned ? .floating : .normal
        window.isFloatingPanel = pinned
        window.contentViewController = NSHostingController(rootView: CompactPlayerView(model: model, pinned: pinned,
            setPinned: { [weak self] in self?.setPinned($0) }, setExpanded: { [weak self] in self?.resize(expanded: $0) })
            .preferredColorScheme(model.appearanceScheme))
        panel = window
        window.center()
        if let stored = UserDefaults.standard.string(forKey: frameKey) {
            let frame = NSRectFromString(stored)
            if !frame.isEmpty, frame.minX.isFinite, frame.maxY.isFinite {
                window.setFrameTopLeftPoint(NSPoint(x: frame.minX, y: frame.maxY))
            }
        }
        screenChanged()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    private func setPinned(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: pinKey)
        panel?.isFloatingPanel = value
        panel?.level = value ? .floating : .normal
    }
    private func resize(expanded: Bool) {
        guard let panel else { return }
        let top = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        panel.setContentSize(NSSize(width: 360, height: expanded ? 460 : 160))
        panel.setFrameTopLeftPoint(top)
        screenChanged()
    }
    @objc private func screenChanged() {
        guard let panel else { return }
        let screen = NSScreen.screens.max {
            let a = $0.visibleFrame.intersection(panel.frame), b = $1.visibleFrame.intersection(panel.frame)
            return a.width * a.height < b.width * b.height
        }
        let visible = screen?.visibleFrame.intersection(panel.frame)
        guard let bounds = ((visible?.isEmpty == false ? screen : NSScreen.main) ?? screen)?.visibleFrame else { return }
        let frame = panel.frame
        let x = min(max(frame.minX, bounds.minX), max(bounds.minX, bounds.maxX - frame.width))
        let y = min(max(frame.minY, bounds.minY), max(bounds.minY, bounds.maxY - frame.height))
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
    func windowWillClose(_ notification: Notification) {
        guard let panel else { return }
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: frameKey)
        panel.contentViewController = nil
        self.panel = nil
    }
    func close() { panel?.close() }
}

struct CompactPlayerView: View {
    @Bindable var model: AppModel
    @State var pinned: Bool
    let setPinned: (Bool) -> Void
    let setExpanded: (Bool) -> Void
    @State private var expanded = false
    @AppStorage("mini-lyrics") private var showLine = true
    @Environment(\.colorScheme) private var scheme
    @AppStorage("accent-hue") private var accentHue = -1.0
    private var colors: PlaybackColors { PlaybackColors(hue: accentHue < 0 ? model.playbackHue : accentHue, dark: scheme == .dark) }

    var body: some View {
        let player = model.player
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    model.stageQuery = nil
                    model.reopenWindow?()
                    model.playbackPanel = nil
                    model.showPlayer = true
                } label: {
                    Artwork(url: player.currentTrack?.coverURL, radius: 6).frame(width: 44, height: 44)
                }.help("打开播放详情").accessibilityLabel("打开播放详情")
                VStack(alignment: .leading, spacing: 3) {
                    Text(player.currentTrack?.title ?? "播放队列为空").font(.headline).lineLimit(1)
                    MiniCaption(model: model, showLine: showLine)
                }
                Spacer()
                Button { pinned.toggle(); setPinned(pinned) } label: { ToolIcon(symbol: pinned ? "pin.fill" : "pin") }
                    .help(pinned ? "取消置顶" : "窗口置顶").accessibilityLabel(pinned ? "取消置顶" : "窗口置顶")
                Button { model.reopenWindow?() } label: { ToolIcon(symbol: "macwindow") }.help("打开主窗口").accessibilityLabel("打开主窗口")
            }.buttonStyle(.plain)
            PlaybackTimeline(model: model)
            HStack {
                Button { player.previous() } label: { ToolIcon(symbol: "backward.end.fill") }.help(player.snapshot.skipHelp(forward: false)).accessibilityLabel("上一首")
                Button { player.toggle() } label: { ToolIcon(symbol: player.isPlaybackRequested ? "pause.fill" : "play.fill") }
                    .help(player.isPlaybackRequested ? "暂停" : "播放").accessibilityLabel(player.isPlaybackRequested ? "暂停" : "播放")
                    .foregroundStyle(colors.ink).background(colors.accent, in: Circle())
                Button { player.next() } label: { ToolIcon(symbol: "forward.end.fill") }.help(player.snapshot.skipHelp(forward: true)).accessibilityLabel("下一首")
                Spacer()
                Menu {
                    Toggle("显示当前歌词", isOn: $showLine)
                    Button("沉浸拼贴") { model.openStage() }.disabled(player.currentTrack == nil)
                    Divider()
                    Button(player.snapshot.shuffled ? "关闭随机播放" : "开启随机播放") { model.togglePlaybackShuffle() }
                    Button("切换循环模式 · " + model.repeatLabel) { model.cyclePlaybackRepeat() }
                    Divider()
                    if player.hasSleepTimer {
                        Button("取消定时") { player.setSleepTimer(minutes: nil) }
                    }
                    Button("播完本首暂停") { player.setPauseAtTrackEnd() }
                        .disabled(!player.canPauseAtTrackEnd || player.pauseAtTrackEnd)
                } label: { ToolIcon(symbol: player.hasSleepTimer ? "moon.zzz.fill" : "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("播放选项").help("歌词、拼贴与播放选项")
                Button { model.toggleMute() } label: {
                    Image(systemName: player.preferences.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2").frame(width: 22)
                }.accessibilityLabel(player.preferences.volume == 0 ? "恢复音量" : "静音")
                VolumeSlider(value: $model.player.preferences.volume).help("滚轮调节音量").frame(width: 80).accessibilityLabel("音量")
                Button { expanded.toggle(); setExpanded(expanded) } label: { ToolIcon(symbol: "list.bullet") }
                    .help(expanded ? "收起播放队列" : "展开播放队列").accessibilityLabel(expanded ? "收起播放队列" : "展开播放队列")
            }.buttonStyle(.plain)
            if expanded {
                Divider()
                QueueView(model: model, followCurrent: true)
                    .environment(\.playbackColors, colors)
            }
        }
        .padding(13).frame(width: 360, height: expanded ? 460 : 160, alignment: .leading)
        .background(colors.surface)
        .disabled(model.isRestoringLibrary)
    }
}

extension AppModel {
    func openStage() {
        guard !isRestoringLibrary, player.currentTrack != nil else { return }
        reopenWindow?()
        stageQuery = ""
    }
}

private struct MiniCaption: View {
    let model: AppModel
    let showLine: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var caption: String {
        let player = model.player
        let artist = player.currentTrack?.artist ?? "从主窗口选择歌曲"
        guard showLine, !player.awaitingInitialPlayback else { return artist }
        let position = player.position + player.preferences.lyricOffset
        if let seconds = player.lyrics.interludeSeconds(at: position) { return "间奏 · \(seconds) 秒" }
        guard let index = player.lyrics.index(at: position) else { return artist }
        return player.lyrics.lines[index].text
    }

    var body: some View {
        let line = caption
        Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(line)
            .contentTransition(reduced ? .identity : .opacity)
            .animation(reduced ? nil : .easeOut(duration: 0.16), value: line)
    }
}
