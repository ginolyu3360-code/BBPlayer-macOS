import SwiftUI

enum PlaybackBinding: String, CaseIterable {
    case toggle, previous, next, shuffle, cycle, mute, detail, mini

    var title: String {
        switch self {
        case .toggle: "播放或暂停"
        case .previous: "上一首"
        case .next: "下一首"
        case .shuffle: "随机播放"
        case .cycle: "循环模式"
        case .mute: "静音或恢复音量"
        case .detail: "播放详情"
        case .mini: "迷你播放器"
        }
    }

    var standard: (String, KeyboardShortcut) {
        switch self {
        case .toggle: ("⇧⌘空格", KeyboardShortcut(.space, modifiers: [.command, .shift]))
        case .previous: ("⌘←", KeyboardShortcut(.leftArrow))
        case .next: ("⌘→", KeyboardShortcut(.rightArrow))
        case .shuffle: ("⇧⌘S", KeyboardShortcut("s", modifiers: [.command, .shift]))
        case .cycle: ("⌘R", KeyboardShortcut("r"))
        case .mute: ("⌘0", KeyboardShortcut("0"))
        case .detail: ("⌘I", KeyboardShortcut("i"))
        case .mini: ("⇧⌘M", KeyboardShortcut("m", modifiers: [.command, .shift]))
        }
    }
}

struct PlaybackBindings {
    static let key = "custom-playback-keys-v1"
    static let choices = Array("1234567890jklmnp").map(String.init)
    private(set) var keys: [String: String] = [:]

    init(_ stored: [String: String] = [:]) {
        for action in PlaybackBinding.allCases {
            if let key = stored[action.rawValue] { assign(key, to: action) }
        }
    }

    mutating func assign(_ key: String, to action: PlaybackBinding) {
        if key.isEmpty { keys[action.rawValue] = nil }
        else if Self.choices.contains(key), !keys.values.contains(key) { keys[action.rawValue] = key }
    }

    func shortcut(_ action: PlaybackBinding) -> KeyboardShortcut {
        guard let key = keys[action.rawValue]?.first else { return action.standard.1 }
        return KeyboardShortcut(KeyEquivalent(key), modifiers: [.command, .control])
    }
}

struct PlaybackBindingSettings: View {
    let model: AppModel
    var body: some View {
        Section("自定义播放快捷键") {
            Text("仅在应用内生效。已分配的组合不可重复使用。输入文字时，空格仍用于输入。")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(PlaybackBinding.allCases, id: \.self) { action in
                Picker(action.title, selection: Binding(
                    get: { model.playbackBindings.keys[action.rawValue] ?? "" },
                    set: { model.playbackBindings.assign($0, to: action) }
                )) {
                    Text("默认 \(action.standard.0)").tag("")
                    ForEach(PlaybackBindings.choices, id: \.self) { key in
                        Text("⌃⌘" + key.uppercased()).tag(key)
                            .disabled(model.playbackBindings.keys.values.contains(key) && model.playbackBindings.keys[action.rawValue] != key)
                    }
                }
            }
            Button("恢复默认快捷键") { model.playbackBindings = PlaybackBindings() }
                .disabled(model.playbackBindings.keys.isEmpty)
        }
    }
}

enum LyricFocusStyle: String, CaseIterable {
    case classic = "经典"
    case accent = "主题色"
    case spotlight = "聚光"

    static let key = "lyric-focus-style"
}

struct LyricFocusPicker: View {
    @AppStorage(LyricFocusStyle.key) private var style = LyricFocusStyle.classic
    var body: some View {
        Picker("当前歌词高亮", selection: $style) {
            ForEach(LyricFocusStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }
}
