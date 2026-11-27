import BBPlayerCore
import Foundation

enum PlaylistSortOrder: String, CaseIterable, Sendable {
    case manual
    case titleAscending = "title-asc"
    case titleDescending = "title-desc"
    case artistAscending = "artist-asc"
    case artistDescending = "artist-desc"
    case durationAscending = "duration-asc"
    case durationDescending = "duration-desc"

    var label: String {
        switch self {
        case .manual: "手动顺序"
        case .titleAscending: "标题 · 升序"
        case .titleDescending: "标题 · 降序"
        case .artistAscending: "歌手 · 升序"
        case .artistDescending: "歌手 · 降序"
        case .durationAscending: "时长 · 从短到长"
        case .durationDescending: "时长 · 从长到短"
        }
    }

    func ordered(_ tracks: [Track]) -> [Track] {
        switch self {
        case .manual:
            return tracks
        case .durationAscending, .durationDescending:
            return tracks.sorted { lhs, rhs in
                let leftKnown = lhs.duration.isFinite && lhs.duration > 0
                let rightKnown = rhs.duration.isFinite && rhs.duration > 0
                if leftKnown != rightKnown { return leftKnown }
                guard leftKnown else { return false }
                return self == .durationAscending ? lhs.duration < rhs.duration : lhs.duration > rhs.duration
            }
        case .titleAscending, .titleDescending, .artistAscending, .artistDescending:
            let field: KeyPath<Track, String> = self == .artistAscending || self == .artistDescending ? \.artist : \.title
            let direction: ComparisonResult = self == .titleAscending || self == .artistAscending ? .orderedAscending : .orderedDescending
            return tracks.map { ($0, $0[keyPath: field].trimmingCharacters(in: .whitespacesAndNewlines)) }
                .sorted { lhs, rhs in
                    let left = lhs.1, right = rhs.1
                    if left.isEmpty != right.isEmpty { return !left.isEmpty }
                    return left.compare(right, options: [.caseInsensitive, .diacriticInsensitive, .numeric], locale: .current) == direction
                }
                .map { $0.0 }
        }
    }
}
