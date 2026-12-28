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

enum SearchDuration: String, CaseIterable {
    case any = "全部时长"
    case short = "不到 3 分钟"
    case medium = "3 至 6 分钟"
    case long = "6 分钟及以上"

    func includes(_ seconds: Double) -> Bool {
        if self == .any { return true }
        guard seconds.isFinite, seconds > 0 else { return false }
        switch self {
        case .short: return seconds < 180
        case .medium: return seconds >= 180 && seconds < 360
        case .long: return seconds >= 360
        case .any: return true
        }
    }
}

enum PlaylistAddedFilter: String, CaseIterable {
    case any, lastWeek, lastMonth, unknown

    var label: String {
        switch self {
        case .any: "不限日期"
        case .lastWeek: "最近 7 天"
        case .lastMonth: "最近 30 天"
        case .unknown: "日期未知"
        }
    }

    var dateFilter: PlaylistTrackFilter.Added {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        switch self {
        case .any: return .any
        case .lastWeek, .lastMonth:
            let offset = self == .lastWeek ? -6 : -29
            return .since(calendar.date(byAdding: .day, value: offset, to: today) ?? today)
        case .unknown: return .unknown
        }
    }
}

extension PlaylistTrackFilter.Duration {
    var label: String {
        switch self {
        case .any: "不限时长"
        case .short: "不到 3 分钟"
        case .medium: "3 至 6 分钟"
        case .long: "6 分钟及以上"
        }
    }
}

struct PlaylistFolder: Codable, Identifiable, Equatable {
    let id: String
    var name: String
}

struct PlaylistOrganization: Codable {
    var folders: [PlaylistFolder] = []
    var pinned: Set<String> = []
    var folderAssignments: [String: String] = [:]
    var coverFiles: [String: UUID] = [:]
}

struct PlaylistTrackDrag {
    let id = UUID()
    let track: Track
    let additional: [Track]
    let playlistID: String?
}
