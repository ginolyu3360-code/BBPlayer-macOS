import BBPlayerCore
import SwiftUI

struct PracticePanel: View {
    let player: NativePlaybackEngine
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
                Text("位置书签").bold()
                Spacer()
                Button("添加书签") { update { $0.mark(player.position) } }
            }
            ScrollView {
                LazyVStack {
                    ForEach(player.practice.bookmarks, id: \.self) { time in
                        HStack {
                            Button("跳转到 " + MD.time(time)) { player.seek(to: time) }.buttonStyle(.borderless)
                            Spacer()
                            Button { update { $0.bookmarks.removeAll { $0 == time } } } label: { Image(systemName: "trash") }
                                .buttonStyle(.plain).accessibilityLabel("删除书签" + MD.time(time))
                        }
                    }
                }
            }.frame(height: 105)
        }.padding(16).frame(width: 340)
    }
}
