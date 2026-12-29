import Foundation

public struct TrackPractice: Codable, Equatable, Sendable {
    public var bookmarks: [Double] = []
    public var volume = 1.0
    public var names: [Double: String]?
    public var segments: [SavedSegment]?
    public init() {}

    public mutating func mark(_ time: Double) {
        guard time.isFinite, time >= 0, !bookmarks.contains(where: { abs($0 - time) < 0.5 }) else { return }
        bookmarks.append(time)
        bookmarks.sort()
    }

    public static func range(start: Double, end: Double, duration: Double) -> Range<Double>? {
        guard start.isFinite, end.isFinite, start >= 0, end - start >= 0.5, end <= duration else { return nil }
        return start..<end
    }
}

public struct SavedSegment: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var start: Double
    public var end: Double
    public init(name: String, start: Double, end: Double) {
        self.name = name
        self.start = start
        self.end = end
    }
}

extension TrackPractice {
    public static func fadeGain(time: Double, duration: Double, seconds: Double) -> Double {
        guard seconds > 0, time.isFinite, duration.isFinite, duration > 0 else { return 1 }
        let span = min(seconds, duration / 2)
        return min(1, max(0, min(time, duration - time) / span))
    }
}
