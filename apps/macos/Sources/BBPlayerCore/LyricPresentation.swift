import Foundation

public struct LyricPresentation: Codable, Equatable, Sendable {
    public enum Alignment: String, Codable, CaseIterable, Sendable { case leading, center, trailing }
    public enum Typeface: String, Codable, CaseIterable, Sendable { case standard, rounded, serif }

    public var fontSize = 25.0
    public var spacing = 24.0
    public var translationRatio = 0.65
    public var accent = true
    public var edgeMask = true
    public var alignment: Alignment?
    public var typeface: Typeface?
    public init() {}
    public var normalized: LyricPresentation {
        var value = self
        value.fontSize = fontSize.isFinite ? min(40, max(16, fontSize)) : 25
        value.spacing = spacing.isFinite ? min(48, max(8, spacing)) : 24
        value.translationRatio = translationRatio.isFinite ? min(1, max(0.4, translationRatio)) : 0.65
        value.alignment = alignment ?? .leading
        value.typeface = typeface ?? .standard
        return value
    }
    public static var compact: LyricPresentation { var value = LyricPresentation(); value.fontSize = 20; value.spacing = 12; value.translationRatio = 0.6; return value }
    public static var large: LyricPresentation { var value = LyricPresentation(); value.fontSize = 34; value.spacing = 32; value.translationRatio = 0.75; return value }

    public static func rowOpacity(distance: Int, increasedContrast: Bool) -> Double {
        if distance == 0 { return 1 }
        let floor = increasedContrast ? 0.72 : 0.34
        return floor + (1 - floor) * exp(-Double(distance.magnitude) * 0.56)
    }
}

public extension LyricWord {
    func highlightFraction(at position: Double) -> Double {
        guard position.isFinite, start.isFinite, end.isFinite, position >= start else { return 0 }
        guard end > start else { return 1 }
        return min(1, (position - start) / (end - start))
    }
}
