import AppKit
import BBPlayerCore
import SwiftUI
import Sparkle

@main struct BBPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel?
    @State private var startupError: String?
    var body: some Scene {
        WindowGroup("BBPlayer", id: "main") {
            // Keep the startup task alive when the loading view becomes the main view.
            ZStack {
                if let model {
                    RootView(model: model).environment(model).onAppear {
                        QAOptions.report(["event": "interactive", "timestamp": Date().timeIntervalSince1970])
                    }
                }
                else if let startupError { ContentUnavailableView("无法打开音乐库", systemImage: "externaldrive.badge.exclamationmark", description: Text(startupError)).padding() }
                else { ProgressView("打开音乐库…") }
            }
            .task { if model == nil { await initialize() } }
            .frame(minWidth: 900, minHeight: 600)
            .background(WindowObserver { window in delegate.mainWindow = window; delegate.model = model })
        }
        .defaultSize(width: 1120, height: 740)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("检查更新…") { delegate.updates.check() }.disabled(QAOptions.enabled)
            }
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .textEditing) {
                Button("搜索歌曲") { model?.searchFocusRequest += 1 }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(model == nil || model?.isRestoringLibrary == true)
            }
            PlaybackCommands(model: model)
        }
        Settings {
            if let model {
                SettingsView(model: model)
                    .tint(MD.accent)
                    .preferredColorScheme(model.appearanceScheme)
            }
        }
        MenuBarExtra("BBPlayer", systemImage: "music.note") {
            if let model { MenuBarControls(model: model) } else { Text("正在启动…") }
        }.menuBarExtraStyle(.window)
    }
    @MainActor private func initialize() async {
        do { let created = try AppModel(); model = created; delegate.model = created; await created.start()
            DesktopKeys.shared.attach(created)
            if let bvid = QAOptions.value("--qa-play") {
                created.player.preferences.volume = 0
                created.player.preferences.floatingLyrics = QAOptions.scene == "lyrics"
                let track = try await created.api.video(bvid: bvid)
                created.player.setRepeat(.track); created.player.setQueue([track]); created.showPlayer = QAOptions.scene == "foreground"
                if QAOptions.scene != "foreground" { delegate.mainWindow?.orderOut(nil); created.mainWindowVisible = false }
                created.updateVisibility()
                Task { @MainActor in
                    var presentedForeground = false
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(5))
                        if QAOptions.scene == "foreground" {
                            if !presentedForeground {
                                if let window = delegate.mainWindow ?? NSApp.windows.first(where: { !($0 is NSPanel) }) {
                                    delegate.mainWindow = window; window.hidesOnDeactivate = false
                                    window.deminiaturize(nil); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
                                    presentedForeground = true
                                } else { created.reopenWindow?() }
                            }
                            created.mainWindowVisible = delegate.mainWindow?.isVisible ?? false; created.updateVisibility()
                        } else {
                            delegate.mainWindow?.orderOut(nil)
                            created.mainWindowVisible = false; created.updateVisibility()
                        }
                        QAOptions.report(["event": "playback", "playing": created.player.isPlaying, "position": created.player.position, "frames": created.player.capturedFrames, "mainWindowVisible": delegate.mainWindow?.isVisible ?? false, "loading": created.player.isLoading, "diagnostics": created.player.diagnostics, "error": created.player.errorMessage ?? "", "scene": QAOptions.scene])
                    }
                }
            }
        }
        catch { startupError = error.localizedDescription }
    }
}

private struct PlaybackCommands: Commands {
    let model: AppModel?

    private var bindings: PlaybackBindings { model?.playbackBindings ?? PlaybackBindings() }

    var body: some Commands {
        CommandMenu("播放") {
            Group {
                Button("播放 / 暂停（空格）") { model?.player.toggle() }
                    .keyboardShortcut(bindings.shortcut(.toggle))
                Button("上一首") { model?.player.previous() }.keyboardShortcut(bindings.shortcut(.previous))
                Button("下一首") { model?.player.next() }.keyboardShortcut(bindings.shortcut(.next))
                Button("快退 15 秒") { model?.player.jump(-15) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button("快进 15 秒") { model?.player.jump(15) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                Divider()
                Button("切换随机播放") { model?.togglePlaybackShuffle() }.keyboardShortcut(bindings.shortcut(.shuffle))
                Button("切换循环模式") { model?.cyclePlaybackRepeat() }.keyboardShortcut(bindings.shortcut(.cycle))
                Button(model?.currentTrackIsLiked == true ? "取消喜欢" : "喜欢当前歌曲") { model?.toggleCurrentTrackLike() }
                    .keyboardShortcut("d")
                    .disabled(model?.player.currentTrack?.source != "bilibili")
            }
            .disabled(model?.player.currentTrack == nil || model?.isRestoringLibrary == true)
            Divider()
            Group {
                Button("提高音量") { model?.adjustVolume(by: 0.05) }.keyboardShortcut(.upArrow, modifiers: .command)
                Button("降低音量") { model?.adjustVolume(by: -0.05) }.keyboardShortcut(.downArrow, modifiers: .command)
                Button(model?.player.preferences.volume == 0 ? "恢复音量" : "静音") { model?.toggleMute() }.keyboardShortcut(bindings.shortcut(.mute))
                Divider()
                Button("显示或隐藏播放详情") { model?.showPlayer.toggle() }.keyboardShortcut(bindings.shortcut(.detail))
                Button("迷你播放器") { model?.compactPlayer.toggle() }.keyboardShortcut(bindings.shortcut(.mini))
            }
            .disabled(model == nil || model?.isRestoringLibrary == true)
        }
    }
}

enum PlaybackKeys {
    static func isEditingArrow(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        return event.type == .keyDown && (123...126).contains(event.keyCode)
            && (modifiers == .command || modifiers == [.command, .option])
    }

    @MainActor static func acceptsSpace(_ event: NSEvent, responder: NSResponder?) -> Bool {
        guard event.type == .keyDown, event.charactersIgnoringModifiers == " ",
              event.modifierFlags.intersection([.command, .option, .control, .shift, .function]).isEmpty,
              !(responder is NSText), !(responder is NSButton), !(responder is NSSlider),
              !(responder is NSTextField) else { return false }
        return true
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    weak var mainWindow: NSWindow? {
        didSet {
            guard let mainWindow, mainWindow !== oldValue else { return }
            mainWindow.delegate = self
            mainWindow.setFrameAutosaveName("BBPlayer.Main")
        }
    }
    var model: AppModel?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    let updates = MacUpdates()
    private var playbackMonitor: Any?
    func applicationDidFinishLaunching(_ notification: Notification) {
        updates.start()
        playbackMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let window = event.window, window.isKeyWindow else { return event }
            // Menu key equivalents otherwise take precedence over Cocoa text navigation.
            if let editor = window.firstResponder as? NSTextView, PlaybackKeys.isEditingArrow(event) {
                editor.interpretKeyEvents([event])
                return nil
            }
            guard window === self?.mainWindow, window.attachedSheet == nil, NSApp.modalWindow == nil,
                  PlaybackKeys.acceptsSpace(event, responder: window.firstResponder),
                  let model = self?.model, !model.isRestoringLibrary, model.player.currentTrack != nil else { return event }
            if !event.isARepeat { model.player.toggle() }
            return nil
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        DesktopKeys.shared.stop()
        if let playbackMonitor { NSEvent.removeMonitor(playbackMonitor) }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let reply = updates.prepareToQuit { [weak self] in
            self?.model?.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        if reply == .terminateNow { model?.shutdown() }
        return reply
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { if let mainWindow { mainWindow.makeKeyAndOrderFront(nil) } else { model?.reopenWindow?() }; model?.mainWindowVisible = true; model?.updateVisibility(); return true }
    func windowWillClose(_ notification: Notification) { model?.mainWindowVisible = false; model?.updateVisibility() }
    func windowDidMiniaturize(_ notification: Notification) { model?.mainWindowVisible = false; model?.updateVisibility() }
    func windowDidDeminiaturize(_ notification: Notification) { model?.mainWindowVisible = true; model?.updateVisibility() }
    func windowDidBecomeKey(_ notification: Notification) { model?.mainWindowVisible = true; model?.updateVisibility() }
}

struct WindowObserver: NSViewRepresentable {
    var update: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView { let view = NSView(); DispatchQueue.main.async { if let window = view.window { update(window) } }; return view }
    func updateNSView(_ nsView: NSView, context: Context) { DispatchQueue.main.async { if let window = nsView.window { update(window) } } }
}

struct MenuBarControls: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        let player = model.player
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Artwork(url: player.currentTrack?.coverURL, radius: 8, seed: player.currentTrack?.id ?? "", thumbnail: true)
                    .frame(width: 58, height: 58)
                VStack(alignment: .leading) {
                    Text(player.currentTrack?.title ?? "BBPlayer").font(.headline).lineLimit(2)
                    Text(player.currentTrack?.artist ?? "暂无播放").foregroundStyle(.secondary).lineLimit(1)
                }
            }
            HStack {
                Text(MD.time(player.position))
                Slider(value: Binding(get: { min(player.position, max(1, player.duration)) }, set: { player.seek(to: $0) }),
                       in: 0...max(1, player.duration)).disabled(player.duration <= 0).accessibilityLabel("播放进度")
                Text(MD.time(player.duration))
            }.font(.caption.monospacedDigit())
            HStack(spacing: 12) {
                Button { player.previous() } label: { Image(systemName: "backward.fill") }.accessibilityLabel("上一首")
                Button { player.toggle() } label: { Image(systemName: player.isPlaybackRequested ? "pause.fill" : "play.fill") }
                    .accessibilityLabel(player.isPlaybackRequested ? "暂停" : "播放")
                Button { player.next() } label: { Image(systemName: "forward.fill") }.accessibilityLabel("下一首")
                Spacer()
                Button { model.toggleMute() } label: { Image(systemName: player.preferences.volume == 0 ? "speaker.slash" : "speaker.wave.2") }
                VolumeSlider(value: $model.player.preferences.volume).help("滚轮调节音量").frame(width: 90).accessibilityLabel("音量")
            }.buttonStyle(.plain)
            Divider()
            Toggle("桌面歌词", isOn: Binding(get: { model.player.preferences.floatingLyrics }, set: { model.player.preferences.floatingLyrics = $0; model.updateVisibility() }))
            Toggle("锁定歌词（点击穿透）", isOn: Binding(get: { model.player.preferences.floatingLocked }, set: { model.player.preferences.floatingLocked = $0; model.updateVisibility() }))
            Divider()
            HStack {
                Button("迷你播放器") { model.compactPlayer.toggle() }
                Button("沉浸拼贴") { model.openStage() }.disabled(player.currentTrack == nil)
                Spacer()
                Button { model.togglePlaybackShuffle() } label: {
                    Image(systemName: "shuffle").foregroundStyle(player.snapshot.shuffled ? Color.accentColor : .secondary)
                }.buttonStyle(.plain).accessibilityLabel(player.snapshot.shuffled ? "关闭随机播放" : "开启随机播放")
                Button { model.cyclePlaybackRepeat() } label: {
                    Image(systemName: player.snapshot.repeatMode == .track ? "repeat.1" : "repeat")
                }.buttonStyle(.plain).help(model.repeatLabel).accessibilityLabel("切换循环模式 · " + model.repeatLabel)
            }
            Button("打开 BBPlayer") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true); model.mainWindowVisible = true; model.updateVisibility() }
            Button("退出 BBPlayer") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }.padding(16).frame(width: 315).disabled(model.isRestoringLibrary)
    }
}

// Explicit diagnostic launches use a disposable data root and never access Keychain.
enum QAOptions {
    static func value(_ flag: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    static var enabled: Bool { value("--qa-root") != nil }
    static var dataRoot: URL? { value("--qa-root").map { URL(fileURLWithPath: $0, isDirectory: true) } }
    static var scene: String { value("--qa-scene") ?? "hidden" }
    static func report(_ payload: [String: Any]) {
        guard enabled, let path = value("--qa-report"), let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return }
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}


@MainActor
final class MacUpdates {
    static let checkOnLaunchKey = "check-for-updates-on-launch"
    private var updater: SPUUpdater?
    private let driver = ConfirmedRestartDriver()

    func start() {
        guard !QAOptions.enabled, updater == nil,
              Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") is String,
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") is String else { return }
        let service = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: nil)
        do {
            try service.start()
            updater = service
            if UserDefaults.standard.object(forKey: Self.checkOnLaunchKey) as? Bool ?? true {
                service.checkForUpdatesInBackground()
            }
        } catch {
            NSLog("Unable to start the updater: %@", error.localizedDescription)
        }
    }

    func check() {
        if let updater {
            updater.checkForUpdates()
        } else {
            let alert = NSAlert()
            alert.messageText = "这个版本未配置应用内更新"
            alert.informativeText = "请使用正式发布的 Mac 安装包。"
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    func prepareToQuit(afterCancellation: @escaping () -> Void) -> NSApplication.TerminateReply {
        driver.prepareToQuit(afterCancellation: afterCancellation)
    }
}

@MainActor
private final class ConfirmedRestartDriver: NSObject, SPUUserDriver {
    private let standard: any SPUUserDriver = SPUStandardUserDriver(hostBundle: .main, delegate: nil)
    private var readyReply: ((SPUUserUpdateChoice) -> Void)?
    private var readyWindow: NSWindow?
    private var cancelDownload: (() -> Void)?
    private var isExtracting = false
    private var quitAfterCancellation: (() -> Void)?

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        standard.dismissUpdateInstallation()
        isExtracting = false
        readyReply = reply
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 144),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "BBPlayer 更新"
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView: VStack(alignment: .leading, spacing: 14) {
            Text("新版已准备就绪").font(.headline)
            Text("可以继续听歌，方便时再重启完成更新。").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消安装") { [weak self] in self?.finish(.skip) }
                Button("重启完成更新") { [weak self] in self?.finish(.install) }
                    .keyboardShortcut(.defaultAction)
            }
        }.padding(20))
        readyWindow = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        standard.showUserInitiatedUpdateCheck(cancellation: cancellation)
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        standard.showUpdateFound(with: appcastItem, state: state) { choice in
            let manager = FileManager.default
            let bundle = Bundle.main.bundleURL
            if choice == .install && (!manager.isWritableFile(atPath: bundle.path) ||
                !manager.isWritableFile(atPath: bundle.deletingLastPathComponent().path)) {
                let alert = NSAlert()
                alert.messageText = "无法替换 BBPlayer"
                alert.informativeText = "请将 BBPlayer 放在可写的应用程序目录后重试。"
                alert.addButton(withTitle: "好")
                alert.runModal()
                reply(.dismiss)
                return
            }
            reply(choice)
        }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        standard.showUpdateReleaseNotes(with: downloadData)
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {
        standard.showUpdateReleaseNotesFailedToDownloadWithError(error)
    }

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        standard.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement)
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        standard.showUpdaterError(error, acknowledgement: acknowledgement)
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancelDownload = cancellation
        standard.showDownloadInitiated(cancellation: cancellation)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        standard.showDownloadDidReceiveExpectedContentLength(expectedContentLength)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        standard.showDownloadDidReceiveData(ofLength: length)
    }

    func showDownloadDidStartExtractingUpdate() {
        cancelDownload = nil
        isExtracting = true
        standard.showDownloadDidStartExtractingUpdate()
    }

    func showExtractionReceivedProgress(_ progress: Double) {
        standard.showExtractionReceivedProgress(progress)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        standard.showInstallingUpdate(withApplicationTerminated: applicationTerminated, retryTerminatingApplication: retryTerminatingApplication)
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        standard.showUpdateInstalledAndRelaunched(relaunched, acknowledgement: acknowledgement)
    }

    func showUpdateInFocus() {
        if let readyWindow { readyWindow.makeKeyAndOrderFront(nil) }
        else { standard.showUpdateInFocus?() }
    }

    func prepareToQuit(afterCancellation: @escaping () -> Void) -> NSApplication.TerminateReply {
        if isExtracting {
            let alert = NSAlert()
            alert.messageText = "正在验证更新"
            alert.informativeText = "验证完成后可以取消安装，再退出 BBPlayer。"
            alert.addButton(withTitle: "好")
            alert.runModal()
            return .terminateCancel
        }
        if readyReply != nil {
            quitAfterCancellation = afterCancellation
            finish(.skip)
            return .terminateLater
        }
        cancelDownload?()
        return .terminateNow
    }

    private func finish(_ choice: SPUUserUpdateChoice) {
        let reply = readyReply
        readyReply = nil
        readyWindow?.close()
        readyWindow = nil
        reply?(choice)
    }

    func dismissUpdateInstallation() {
        cancelDownload = nil
        isExtracting = false
        readyWindow?.close()
        readyWindow = nil
        readyReply = nil
        standard.dismissUpdateInstallation()
        if let callback = quitAfterCancellation {
            quitAfterCancellation = nil
            DispatchQueue.main.async { callback() }
        }
    }
}
