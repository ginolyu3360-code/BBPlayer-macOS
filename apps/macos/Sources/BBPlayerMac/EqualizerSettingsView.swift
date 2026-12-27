import BBPlayerCore
import SwiftUI

struct EqualizerSettingsView: View {
    @Bindable var model: AppModel
    @State private var presetName = ""
    @State private var pendingRemoval: CustomEqualizerPreset?
    private var current: AudioEqualizerSettings { model.player.preferences.equalizer ?? AudioEqualizerSettings() }
    private var customPresets: [CustomEqualizerPreset] { model.player.preferences.equalizerPresets ?? [] }
    private var draft: CustomEqualizerPreset? { CustomEqualizerPreset(name: presetName, settings: current) }
    var body: some View {
        Section("均衡器") {
            Toggle("启用十段均衡器", isOn: Binding(get: { current.enabled }, set: { value in
                var settings = current; settings.enabled = value; model.player.preferences.equalizer = settings
            }))
            if current.enabled && model.player.equalizerStatus < 0 {
                Text("当前音频格式不支持均衡器，仍可原样播放。").font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("预设与自定义增益") {
                HStack {
                    ForEach(AudioEqualizerSettings.Preset.allCases, id: \.self) { preset in
                        Button(["flat":"平直","bass":"低音","voice":"人声","bright":"明亮"][preset.rawValue] ?? preset.rawValue) {
                            var settings = current; settings.gains = preset.gains; model.player.preferences.equalizer = settings
                        }
                    }
                }
                ForEach(customPresets) { preset in
                    HStack {
                        Button(preset.name) {
                            var settings = current
                            settings.gains = preset.gains
                            model.player.preferences.equalizer = settings
                            presetName = preset.name
                        }.lineLimit(1).help(preset.name)
                        Spacer()
                        Button { pendingRemoval = preset } label: { ToolIcon(symbol: "trash") }
                            .help("删除预设 " + preset.name)
                            .accessibilityLabel("删除预设 \(preset.name)")
                    }.buttonStyle(.borderless)
                }
                TextField("自定义预设名称", text: $presetName)
                Button(customPresets.contains(where: { $0.name == draft?.name }) ? "更新同名预设" : "保存当前增益") {
                    guard let draft else { return }
                    var saved = customPresets
                    if let index = saved.firstIndex(where: { $0.name == draft.name }) { saved[index] = draft }
                    else { saved.append(draft) }
                    model.player.preferences.equalizerPresets = saved
                    presetName = ""
                }.disabled(draft == nil)
                ForEach(Array(AudioEqualizerSettings.frequencies.enumerated()), id: \.offset) { index, frequency in
                    HStack {
                        Text("\(frequency) Hz").frame(width: 75, alignment: .leading)
                        Slider(value: Binding(get: { current.normalizedGains[index] }, set: { value in
                            var settings = current; settings.gains = settings.normalizedGains; settings.gains[index] = value
                            model.player.preferences.equalizer = settings
                        }), in: -12...12, step: 0.5).accessibilityLabel("\(frequency) 赫兹增益")
                        Text(current.normalizedGains[index], format: .number.precision(.fractionLength(1))).monospacedDigit().frame(width: 45, alignment: .trailing)
                        Text("dB")
                    }
                }
            }
            .confirmationDialog("删除均衡器预设？", isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ), presenting: pendingRemoval) { preset in
                Button("删除 \(preset.name)", role: .destructive) {
                    model.player.preferences.equalizerPresets = customPresets.filter { $0.id != preset.id }
                }
            }
        }
    }
}
