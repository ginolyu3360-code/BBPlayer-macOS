import Foundation

enum PlaybackParameter: Equatable {
    case volume(Int), rate(Double), sleep(Int), seek(Int)

    var title: String {
        switch self {
        case .volume(let value): return "设置音量为 \(value)%"
        case .rate(let value): return "设置播放速度为 \(value)×"
        case .sleep(let value): return value == 0 ? "取消睡眠定时" : "\(value) 分钟后暂停"
        case .seek(let value): return "跳到 " + MD.time(Double(value))
        }
    }

    static func parse(_ query: String, duration: Double) -> Self? {
        let args = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard args.count == 2 else { return nil }
        let value = args[1]
        switch args[0] {
        case "音量", "vol", "volume":
            guard let n = Int(value.last == "%" ? value.dropLast() : value), (0...100).contains(n) else { return nil }
            return .volume(n)
        case "倍速", "速度", "speed":
            guard let n = Double(value.last == "x" ? value.dropLast() : value), (0.5...3).contains(n) else { return nil }
            return .rate(n)
        case "定时", "sleep":
            guard let n = Int(value), (0...1440).contains(n) else { return nil }
            return .sleep(n)
        case "跳转", "进度", "seek":
            let parts = value.split(separator: ":", omittingEmptySubsequences: false)
            guard (1...3).contains(parts.count), duration.isFinite else { return nil }
            var seconds = 0
            for (index, part) in parts.enumerated() {
                guard let n = Int(part), (0...999999).contains(n), index == 0 || n < 60 else { return nil }
                seconds = seconds * 60 + n
            }
            return Double(seconds) < duration ? .seek(seconds) : nil
        default: return nil
        }
    }
}
