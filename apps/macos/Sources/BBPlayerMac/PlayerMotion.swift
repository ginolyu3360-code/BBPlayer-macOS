import SwiftUI

enum LyricMotion: String, CaseIterable {
    case standard = "平滑"
    case glide = "舒展"
    case instant = "即时"

    static let key = "lyric-line-motion"
    func followDuration(from old: Int?, to index: Int, interval: Double?, rate: Double, reduced: Bool) -> Double {
        guard let old, index == old + 1 else { return 0 }
        let normal = duration(reduced: reduced)
        guard let interval, rate > 0 else { return normal }
        return min(normal, max(0, interval / rate * 0.5))
    }

    func duration(reduced: Bool) -> Double {
        guard !reduced else { return 0 }
        switch self {
        case .standard: return 0.22
        case .glide: return 0.42
        case .instant: return 0
        }
    }
}

enum BackdropMotion: String, CaseIterable {
    case glow = "流光"
    case tide = "潮汐"
    case orbit = "环流"

    static let key = "player-backdrop-motion"

    func center(at phase: Double, layer: Int) -> UnitPoint {
        switch self {
        case .glow:
            return UnitPoint(x: 0.43 + 0.25 * sin(phase), y: 0.45 + 0.22 * cos(phase * 0.83))
        case .tide:
            let angle = phase * 0.65 + Double(layer) * 2.1
            return UnitPoint(x: 0.18 + Double(layer) * 0.32 + 0.15 * sin(angle), y: 0.64 + 0.24 * cos(angle))
        case .orbit:
            let angle = phase + Double(layer) * 2 * .pi / 3
            return UnitPoint(x: 0.5 + 0.36 * cos(angle), y: 0.48 + 0.33 * sin(angle))
        }
    }
}

struct LyricMotionPicker: View {
    @AppStorage(LyricMotion.key) private var motion = LyricMotion.standard
    var body: some View {
        Picker("歌词切换动画", selection: $motion) {
            ForEach(LyricMotion.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }
}

struct BackdropMotionPicker: View {
    @AppStorage(BackdropMotion.key) private var motion = BackdropMotion.glow
    var body: some View {
        Picker("背景动效", selection: $motion) {
            ForEach(BackdropMotion.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }
}

enum BackdropQuality: String, CaseIterable {
    case low = "节能"
    case normal = "均衡"
    case high = "流畅"

    static let key = "backdrop-quality"
    var interval: Double {
        switch self {
        case .low: return 1.0 / 4
        case .normal: return 1.0 / 8
        case .high: return 1.0 / 16
        }
    }

    func layers(_ motion: BackdropMotion) -> Int {
        self == .low || motion == .glow ? 1 : 3
    }
}

enum LyricGlow {
    static let key = "lyric-glow-strength"
    static func radius(time: Double, strength: Double, moving: Bool) -> Double {
        guard moving, time.isFinite, strength.isFinite else { return 0 }
        return min(1, max(0, strength)) * (5 + 2 * sin(time.truncatingRemainder(dividingBy: 3) * 2 * .pi / 3))
    }
}
