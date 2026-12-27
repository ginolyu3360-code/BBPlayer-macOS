import BBPlayerCore
import Charts
import SwiftUI

struct AnnualListeningView: View {
    @Environment(\.playbackColors) private var colors
    let database: LibraryDatabase
    @Environment(\.dismiss) private var dismiss
    @State private var year = Calendar(identifier: .gregorian).component(.year, from: Date())
    @State private var years: [Int] = []
    @State private var report: AnnualListeningReport?
    @State private var failed = false
    @State private var reload = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("年度听歌报告").font(.title2.bold())
                    Text("本机播放记录").foregroundStyle(.secondary)
                }
                Spacer()
                Picker("年份", selection: $year) {
                    ForEach(years.isEmpty ? [year] : years, id: \.self) { value in
                        Text("\(value.formatted(.number.grouping(.never))) 年").tag(value)
                    }
                }.fixedSize()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if failed {
                ContentUnavailableView {
                    Label("无法读取播放记录", systemImage: "exclamationmark.circle")
                } actions: {
                    Button("重试") { reload += 1 }
                }
            } else if let report {
                if report.plays == 0 {
                    ContentUnavailableView("这一年还没有播放记录", systemImage: "music.note")
                } else {
                    MusicScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            VStack(alignment: .leading, spacing: 7) {
                                Text("累计收听").foregroundStyle(.secondary)
                                Text(duration(report.seconds)).font(.title.bold())
                                Text("\(report.plays) 次播放 · \(report.completed) 次完整播放 · \(report.trackCount) 首歌")
                                Text("\(report.activeDays) 天有收听 · 最长连续 \(report.longestStreak) 天")
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: 8) {
                                Text("每月收听 · 小时").font(.headline)
                                Chart(1...12, id: \.self) { month in
                                    BarMark(
                                        x: .value("月份", month),
                                        y: .value("小时", report.months[month - 1] / 3600)
                                    ).foregroundStyle(colors.accent)
                                        .accessibilityLabel("\(month) 月")
                                        .accessibilityValue(duration(report.months[month - 1]))
                                }
                                .chartXAxis {
                                    AxisMarks(values: Array(1...12)) { value in AxisValueLabel { Text("\(value.as(Int.self) ?? 0)") } }
                                }
                                .frame(height: 145)
                            }
                            ranking("歌曲排行 · 按时长", report.topTracks)
                            ranking("歌手排行 · 按时长", report.topArtists)
                        }
                    }
                }
            } else {
                ProgressView("正在统计播放记录").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(24)
        .frame(minWidth: 530, minHeight: 540)
        .task(id: Request(year: year, reload: reload)) {
            let requestYear = year
            failed = false
            report = nil
            do {
                let result = try await Task.detached {
                    (try database.annualListeningYears(), try database.annualListening(year: requestYear))
                }.value
                try Task.checkCancellation()
                years = result.0
                report = result.1
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private struct Request: Equatable {
        let year: Int
        let reload: Int
    }

    @ViewBuilder private func ranking(_ title: String, _ entries: [AnnualListeningReport.Rank]) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline)
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, item in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("\(index + 1). \(item.title)").lineLimit(1)
                            if let artist = item.artist { Text(artist).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Text("\(duration(item.seconds)) · \(item.plays) 次").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func duration(_ seconds: Double) -> String {
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = total % 3600 / 60
        if hours > 0 { return "\(hours) 小时 \(minutes) 分钟" }
        return minutes > 0 ? "\(minutes) 分钟" : "\(total) 秒"
    }
}
