import BBPlayerCore
import SwiftUI

struct PracticePanel: View {
    let player: NativePlaybackEngine
    @State private var label = ""
    @State private var editing: Double?
    @State private var draft = ""
    private func update(_ change: (inout TrackPractice) -> Void) {
        var value = player.practice
        change(&value)
        player.updatePractice(value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(player.currentTrack?.title ?? "请先播放歌曲").font(.headline).lineLimit(1)
            HStack {
                Text(MD.time(player.position)).monospacedDigit()
                Spacer()
                Button("标记 A") { player.markA() }.disabled(!player.canMarkA)
                Button("循环到 B") { player.markB() }.disabled(!player.canMarkB)
                Button("清除") { player.clearLineLoop() }.disabled(player.pointA == nil)
            }
            Text(player.pointA.map { "A  " + MD.time($0) + "    B  " + (player.pointB.map(MD.time) ?? "待标记") }
                 ?? "播放时先标记起点，至少半秒后设置终点。").font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack {
                Text("本首音量")
                Slider(value: Binding(get: { player.practice.volume }, set: { value in update { $0.volume = value } }), in: 0...1, step: 0.05)
                Text(player.practice.volume, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }.help("相对于播放器主音量，切歌后自动记忆")
            HStack {
                Text("书签与区间").bold()
                Spacer()
                Button("添加书签") { update { $0.mark(player.position) } }
            }
            HStack {
                TextField("区间名称", text: $label)
                Button("收藏区间") {
                    guard let a = player.pointA, let b = player.pointB else { return }
                    let item = SavedSegment(name: label.isEmpty ? "收藏区间" : label, start: a, end: b)
                    update { $0.segments = ($0.segments ?? []) + [item] }
                    label = ""
                }.disabled(player.pointB == nil)
            }
            Picker("首尾淡入淡出", selection: Binding(get: { player.fadeSeconds }, set: { player.setFade(seconds: $0) })) {
                ForEach([0.0, 1, 2, 4, 8], id: \.self) { seconds in
                    Text(seconds == 0 ? "关闭" : "\(Int(seconds)) 秒").tag(seconds)
                }
            }
            ScrollView {
                LazyVStack {
                    ForEach(player.practice.segments ?? []) { item in
                        HStack {
                            Button(item.name + " · " + MD.time(item.start) + "–" + MD.time(item.end)) { player.replay(item) }
                                .lineLimit(1).buttonStyle(.borderless).disabled(!player.canMarkA)
                            Spacer()
                            Button { update { $0.segments?.removeAll { $0.id == item.id } } } label: { Image(systemName: "trash") }
                                .buttonStyle(.plain).accessibilityLabel("删除区间" + item.name)
                        }
                    }
                    ForEach(player.practice.bookmarks, id: \.self) { time in
                        HStack {
                            if editing == time {
                                TextField("书签名称", text: $draft).onSubmit { saveName(time) }
                                Button("保存") { saveName(time) }
                            } else {
                                Button((player.practice.names?[time] ?? "跳转到") + " " + MD.time(time)) { player.seek(to: time) }
                                    .buttonStyle(.borderless).lineLimit(1)
                                Spacer()
                                Button { editing = time; draft = player.practice.names?[time] ?? "" } label: { Image(systemName: "pencil") }
                                    .buttonStyle(.plain).accessibilityLabel("命名书签" + MD.time(time))
                            }
                            Button { update { $0.bookmarks.removeAll { $0 == time }; $0.names?[time] = nil } } label: { Image(systemName: "trash") }
                                .buttonStyle(.plain).accessibilityLabel("删除书签" + MD.time(time))
                        }
                    }
                }
            }.frame(height: 105)
        }.padding(16).frame(width: 350)
        .onChange(of: player.currentTrack?.id) { editing = nil; label = "" }
    }

    private func saveName(_ time: Double) {
        update {
            var names = $0.names ?? [:]
            names[time] = draft.isEmpty ? nil : draft
            $0.names = names
        }
        editing = nil
    }
}
