import BBPlayerCore
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var cacheSize: Int64 = 0
    @State private var showAccount = false
    @AppStorage(MacUpdates.checkOnLaunchKey) private var checkForUpdatesOnLaunch = true
    @Environment(\.colorScheme) private var scheme
    @AppStorage("accent-hue") private var accentHue = -1.0
    private var colors: PlaybackColors { PlaybackColors(hue: accentHue < 0 ? model.playbackHue : accentHue, dark: scheme == .dark) }
    @AppStorage(BackdropQuality.key) private var quality = BackdropQuality.normal
    @AppStorage(LyricGlow.key) private var glow = 0.45
    @AppStorage("lyrics-character-highlight") private var characterHighlight = true
    @AppStorage("playback-disc-artwork") private var disc = false
    @AppStorage("playback-plain-background") private var plain = false
    @AppStorage("playback-always-show-controls") private var keepVisible = false
    @State private var category = Category.playback

    private enum Category: String, CaseIterable {
        case playback = "播放"
        case appearance = "歌词与外观"
        case storage = "缓存与下载"
        case account = "账号"
        case data = "同步与备份"

        var topics: [SettingsTopic] {
            switch self {
            case .playback: [.audio, .shortcuts, .equalizer]
            case .appearance: [.lyrics, .updates, .visuals]
            case .storage: [.downloads, .cache]
            case .account: [.account]
            case .data: [.sync, .backup]
            }
        }
    }

    var body: some View {
        let query = model.settingsQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let topics = query.isEmpty ? category.topics : SettingsTopic.allCases.filter { QuickAction.matches(query, in: $0.rawValue + " " + $0.aliases) }
        VStack(spacing: 0) {
            MusicSearchField(placeholder: "搜索设置，例如蓝牙、均衡器、缓存", text: $model.settingsQuery)
                .padding(.horizontal, 20).padding(.top, 12)
            HStack(spacing: 5) {
                ForEach(Category.allCases, id: \.self) { item in
                    Button { model.settingsQuery = ""; category = item } label: {
                        Text(item.rawValue)
                            .font(.callout.weight(query.isEmpty && category == item ? .semibold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .foregroundStyle(query.isEmpty && category == item ? colors.accent : .primary)
                            .background(query.isEmpty && category == item ? colors.selection : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(query.isEmpty && category == item ? .isSelected : [])
                }
            }
            .padding(4)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 20).padding(.vertical, 12)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("设置类别")
            Divider()
            if !query.isEmpty && topics.isEmpty {
                ContentUnavailableView("没有匹配的设置", systemImage: "magnifyingglass")
            } else {
                Form {
                    ForEach(topics, id: \.self) { topic in
                        section(topic)
                    }
                }.formStyle(.grouped)
                .task(id: topics.contains(.cache)) {
                    if topics.contains(.cache) {
                        cacheSize = (try? await model.cache.size()) ?? 0
                    }
                }
            }
        }
        .frame(width: 680, height: 530)
        .background(colors.backdrop)
        .environment(\.playbackColors, colors).tint(colors.accent)
        .onChange(of: model.player.preferences.floatingLyrics) { _, _ in model.updateVisibility() }
        .onChange(of: model.player.preferences.floatingLocked) { _, _ in model.updateVisibility() }
        .sheet(isPresented: $showAccount) { LoginView(model: model) }
    }

    @ViewBuilder private func section(_ topic: SettingsTopic) -> some View {
        switch topic {
        case .audio:
            Section("播放") {
                Picker("播放与下载音轨", selection: Binding(get: { model.player.preferences.audioQuality ?? .aac }, set: { model.player.preferences.audioQuality = $0 })) {
                    ForEach(AudioQuality.allCases, id: \.self) { quality in Text(quality.label).tag(quality) }
                }
                Text("更改在下次加载网络歌曲时生效；账号、来源或解码器不支持时回退 AAC。已有下载按原规格播放。").font(.caption).foregroundStyle(.secondary)
                AudioDiagnosticsView(model: model)
                Toggle("根据 B 站响度元数据均衡音量", isOn: $model.player.preferences.normalization)
                Text("缺少响度数据时保持原始音量；优先使用最高可用常规 AAC。").font(.caption).foregroundStyle(.secondary)
                Toggle("启动后自动播放恢复的队列", isOn: $model.player.preferences.autoplay)
                Text("默认关闭。关闭主窗口后继续播放，从菜单栏唤回；退出应用停止播放。").font(.caption).foregroundStyle(.secondary)
            }
        case .shortcuts:
            DesktopKeySettings()
            PlaybackBindingSettings(model: model)
        case .equalizer:
            EqualizerSettingsView(model: model)
        case .lyrics:
            Section("歌词") {
                LyricFocusPicker()
                LyricMotionPicker()
                Toggle("逐字高亮", isOn: $characterHighlight)
                HStack {
                    Text("逐字呼吸光晕")
                    Slider(value: $glow, in: 0...1, step: 0.05).accessibilityLabel("逐字光晕强度")
                    Text(glow, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 48)
                }.disabled(!characterHighlight)
                LyricPresentationSettings(model: model)
                Toggle("桌面悬浮歌词", isOn: $model.player.preferences.floatingLyrics)
                Toggle("锁定并点击穿透", isOn: $model.player.preferences.floatingLocked)
                Toggle("显示翻译", isOn: $model.player.preferences.showTranslation)
                Toggle("显示罗马音", isOn: $model.player.preferences.showRomanization)
                HStack { Text("全局歌词偏移"); Spacer(); TextField("秒", value: $model.player.preferences.lyricOffset, format: .number.precision(.fractionLength(1))).frame(width: 80); Text("秒") }
            }
        case .updates:
            Section("更新") { Toggle("打开 BBPlayer 时检查更新", isOn: $checkForUpdatesOnLaunch) }
        case .visuals:
            Section("视觉") {
                Picker("外观", selection: $model.player.preferences.appearance) { Text("跟随系统").tag("system"); Text("浅色").tag("light"); Text("深色").tag("dark") }
                Toggle("实时音频频谱", isOn: $model.player.preferences.spectrum)
                Toggle("在进度条显示实时波形", isOn: Binding(
                    get: { model.player.preferences.waveformProgress == true },
                    set: { model.player.preferences.waveformProgress = $0 }
                ))
                Toggle("唱片封面", isOn: $disc)
                Toggle("纯色背景", isOn: $plain)
                Toggle("流光背景", isOn: $model.player.preferences.fluidBackground).disabled(plain)
                Picker("背景性能", selection: $quality) {
                    ForEach(BackdropQuality.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).disabled(plain || !model.player.preferences.fluidBackground)
                BackdropMotionPicker().disabled(plain || !model.player.preferences.fluidBackground)
                Toggle("控制区保持明亮", isOn: $keepVisible)
                Text("主窗口不可见时停止绘制，已打开的桌面歌词独立更新。").font(.caption).foregroundStyle(.secondary)
            }
        case .downloads:
            Section("下载") {
                Text("离线音频在主窗口的「下载」中管理。").foregroundStyle(.secondary)
            }
        case .cache:
            Section("临时音频缓存") {
                Toggle("预取下一首（最多 1 MiB）", isOn: Binding(get: { model.player.preferences.cacheLimit > 0 && model.player.preferences.prefetchNextTrack != false }, set: { model.player.preferences.prefetchNextTrack = $0 }))
                    .disabled(model.player.preferences.cacheLimit == 0)
                Text("当前播放稳定后准备下一首；缓冲不足时优先当前歌曲。设为不保留缓存时不预取。").font(.caption).foregroundStyle(.secondary)
                Picker("容量上限", selection: $model.player.preferences.cacheLimit) { ForEach([0, 256, 512, 1024, 2048, 4096], id: \.self) { mb in Text(mb == 0 ? "不保留" : "\(mb) MB").tag(Int64(mb) * 1024 * 1024) } }
                HStack { Text("已用 \(ByteCountFormatter.string(fromByteCount: cacheSize, countStyle: .file))"); Spacer(); Button("清空临时缓存") { Task { do { try await model.cache.clear(); cacheSize = try await model.cache.size() } catch { model.message = error.localizedDescription } } } }
                Text("离线下载和播放历史保存在各自的资料库中。").font(.caption).foregroundStyle(.secondary)
            }
        case .account:
            Section("Bilibili") {
                LabeledContent("账号", value: model.profile?.name ?? (model.loginRecovery == nil ? "未登录" : model.accountTitle))
                Button(model.accountActionTitle) { showAccount = true }
            }
            Section("本机数据") {
                Text("歌单、历史、偏好保存在本机 SQLite；凭据使用 Keychain。可在管理账号中重试保存或恢复登录。不上传统计；设备间同步需单独启用并配对。").font(.callout).foregroundStyle(.secondary)
            }
        case .sync:
            LANSyncSettingsView(model: model)
        case .backup:
            BackupSettingsView(model: model)
        }
    }
}
