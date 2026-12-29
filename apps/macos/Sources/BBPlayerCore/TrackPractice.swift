import Foundation

public struct TrackPractice: Codable, Equatable, Sendable {
    public var bookmarks: [Double] = []
    public var volume = 1.0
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
