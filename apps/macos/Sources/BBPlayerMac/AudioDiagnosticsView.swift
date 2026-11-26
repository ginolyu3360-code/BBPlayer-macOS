import BBPlayerCore
import CoreAudio
import SwiftUI

struct AudioDiagnosticsView: View {
    @Bindable var model: AppModel
    @State private var expanded = false
    @State private var outputName: String?

    var body: some View {
        DisclosureGroup("音频诊断", isExpanded: $expanded) {
            if model.player.currentTrack == nil {
                Text("播放一首歌后，便可查看音轨信息。").foregroundStyle(.secondary)
            } else {
                LabeledContent("播放状态", value: playbackStatus)
                if let stream = model.player.streamInfo {
                    LabeledContent("选用音轨", value: stream.summary)
                    if let reason = stream.fallbackReason {
                        Text(reason).font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    LabeledContent("选用音轨", value: "暂无规格")
                }
                LabeledContent("均衡器", value: equalizerStatus)
            }
            LabeledContent("系统默认输出", value: outputName ?? "系统未提供")
            Button("刷新输出设备") { outputName = Self.defaultOutputName() }
        }
        .onChange(of: expanded) { _, showing in
            if showing { outputName = Self.defaultOutputName() }
        }
    }

    private var playbackStatus: String {
        if model.player.isPlaying { return "正在播放" }
        return model.player.isLoading ? "正在加载" : "未播放"
    }

    private var equalizerStatus: String {
        guard model.player.preferences.equalizer?.enabled == true else { return "关闭" }
        switch model.player.equalizerStatus {
        case 1: return "工作中"
        case ..<0: return "当前输出不支持"
        default: return "等待音频输出"
        }
    }

    private static func defaultOutputName() -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }

        address.mSelector = kAudioObjectPropertyName
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout.size(ofValue: name))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr,
              let name else { return nil }
        return name.takeRetainedValue() as String
    }
}
