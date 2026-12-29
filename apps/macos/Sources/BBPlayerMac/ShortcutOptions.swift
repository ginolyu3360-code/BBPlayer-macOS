import SwiftUI

struct CommandRecipe: Identifiable, Codable {
    var id = UUID()
    var name: String
    var input: String

    static func parse(_ input: String, duration: Double) -> [PlaybackParameter]? {
        let parts = input.replacingOccurrences(of: "；", with: ";").split(separator: ";", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        let steps = parts.compactMap { PlaybackParameter.parse(String($0), duration: duration) }
        return steps.count == parts.count ? steps : nil
    }
}

struct ShortcutOptions: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ActionHistory.key) private var data = Data()
    @AppStorage("menu-next") private var next = true
    @AppStorage("menu-queue") private var queue = true
    @AppStorage("menu-download") private var download = true
    @AppStorage("menu-pages") private var pages = true
    @AppStorage("artwork-surface") private var tinted = true
    @AppStorage("accent-hue") private var hue = -1.0
    @AppStorage("player-cover-percent") private var ratio = 49
    @AppStorage("player-background-blur") private var blur = 0
    @AppStorage("playback-disc-artwork") private var disc = false
    @AppStorage("playback-plain-background") private var plain = false
    @State private var name = ""
    @State private var input = "倍速 1.25；定时 30"

    var body: some View {
        let history = ActionHistory(data: data)
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let steps = CommandRecipe.parse(input, duration: model.player.duration)
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("外观与快捷操作").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Text("主题色").bold()
                Toggle("跟随封面", isOn: Binding(get: { hue < 0 }, set: { hue = $0 ? -1 : model.playbackHue }))
                Toggle("背景着色", isOn: $tinted)
                Slider(value: Binding(get: { max(0, hue) }, set: { hue = $0 }), in: 0...1).disabled(hue < 0)
                Circle().fill(Color(hue: hue < 0 ? model.playbackHue : hue, saturation: 0.7, brightness: 0.8)).frame(width: 20)
            }
            HStack {
                Text("播放页预设").bold()
                Button("经典") { ratio = 49; blur = 0; disc = false; plain = false }
                Button("唱片") { ratio = 56; blur = 32; disc = true; plain = false }
                Button("专注歌词") { ratio = 38; blur = 0; disc = false; plain = true }
            }
            Divider()
            Text("歌曲右键菜单").bold()
            HStack {
                Toggle("下一首播放", isOn: $next)
                Toggle("加入队列", isOn: $queue)
                Toggle("离线下载", isOn: $download)
                Toggle("展开分 P", isOn: $pages)
            }.toggleStyle(.checkbox)
            Divider()
            Text("组合命令").bold()
            Text("可组合音量、倍速、定时和跳转，最多四步。保存后在 ⌘K 中按名称搜索或固定。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField("预设名称", text: $name).frame(width: 116)
                TextField("用分号分隔命令", text: $input)
                Button("保存预设") {
                    var updated = ActionHistory(data: data)
                    updated.recipes = (updated.recipes ?? []) + [CommandRecipe(name: title, input: input)]
                    data = updated.data
                    name = ""
                }.disabled(steps == nil || title.isEmpty || (history.recipes ?? []).contains { $0.name == title })
            }
            Text(steps?.map(\.title).joined(separator: " → ") ?? "请检查命令、参数和当前歌曲时长")
                .font(.caption).foregroundStyle(.secondary)
            List(history.recipes ?? []) { item in
                HStack {
                    Text(item.name).bold()
                    Text(item.input).lineLimit(1).foregroundStyle(.secondary)
                    Spacer()
                    Button("删除") {
                        var updated = ActionHistory(data: data)
                        updated.recipes?.removeAll { $0.id == item.id }
                        let key = item.id.uuidString
                        updated.pins.removeAll { $0 == key }
                        updated.uses.removeAll { $0 == key }
                        updated.aliases?[key] = nil
                        data = updated.data
                    }.buttonStyle(.borderless)
                }
            }
        }.padding(20).frame(width: 530, height: 455)
    }
}

struct TrackMenuOptions: DynamicProperty {
    @AppStorage("menu-next") var next = true
    @AppStorage("menu-queue") var queue = true
    @AppStorage("menu-download") var download = true
    @AppStorage("menu-pages") var pages = true
}
