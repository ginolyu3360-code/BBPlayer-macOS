import AppKit
import Carbon
import SwiftUI

@MainActor @Observable final class DesktopKeys {
    static let shared = DesktopKeys()
    private weak var model: AppModel?
    private var tokens: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private(set) var enabled = false
    private(set) var failure: String?
    private let preference = "desktop-playback-keys"
    private static let signature: OSType = 0x4242504D

    func attach(_ model: AppModel) {
        self.model = model
        if UserDefaults.standard.bool(forKey: preference) { setEnabled(true) }
    }

    func stop() {
        for token in tokens { UnregisterEventHotKey(token) }
        tokens.removeAll()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
        enabled = false
    }

    func setEnabled(_ value: Bool) {
        stop()
        failure = nil
        UserDefaults.standard.set(false, forKey: preference)
        guard value else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            guard let event, GetEventParameter(event, EventParamName(kEventParamDirectObject),
                  EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x4242504D else { return OSStatus(eventNotHandledErr) }
            let action = key.id
            Task { @MainActor in DesktopKeys.shared.perform(action) }
            return noErr
        }, 1, &spec, nil, &handler)
        guard status == noErr else { failure = "无法安装快捷键处理器"; return }
        for (i, code) in [kVK_Space, kVK_LeftArrow, kVK_RightArrow].enumerated() {
            var token: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(i + 1))
            guard RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey | cmdKey), id,
                                      GetApplicationEventTarget(), 0, &token) == noErr, let token else {
                stop()
                failure = "快捷键不可用或与其他应用冲突，已撤销整组注册。"
                return
            }
            tokens.append(token)
        }
        enabled = true
        UserDefaults.standard.set(true, forKey: preference)
    }

    private func perform(_ action: UInt32) {
        guard enabled, let model, !model.isRestoringLibrary, model.player.currentTrack != nil else { return }
        switch action {
        case 1: model.player.toggle()
        case 2: model.player.previous()
        case 3: model.player.next()
        default: break
        }
    }
}

struct DesktopKeySettings: View {
    private let keys = DesktopKeys.shared
    var body: some View {
        Section("全局快捷键") {
            Toggle("在其他应用中控制播放", isOn: Binding(get: { keys.enabled }, set: { keys.setEnabled($0) }))
            Text("⌃⌥⌘ 空格 播放或暂停    ⌃⌥⌘ ← 上一首    ⌃⌥⌘ → 下一首").font(.caption)
            if let failure = keys.failure { Text(failure).foregroundStyle(.red) }
        }
    }
}

extension AppDelegate {
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let model, !model.isRestoringLibrary else { return nil }
        let menu = NSMenu()
        for (label, action) in [(model.player.isPlaybackRequested ? "暂停" : "播放", #selector(dockToggle)),
                                ("上一首", #selector(dockPrevious)), ("下一首", #selector(dockNext)),
                                ("迷你播放器", #selector(dockMini))] {
            let item = menu.addItem(withTitle: label, action: action, keyEquivalent: "")
            item.target = self
        }
        return menu
    }

    @objc private func dockToggle() { model?.player.toggle() }
    @objc private func dockPrevious() { model?.player.previous() }
    @objc private func dockNext() { model?.player.next() }
    @objc private func dockMini() { model?.compactPlayer.toggle() }
}
