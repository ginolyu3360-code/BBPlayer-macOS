import Foundation
import GRDB

public struct AnnualListeningReport: Sendable {
    public struct Rank: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let artist: String?
        public fileprivate(set) var seconds: Double
        public fileprivate(set) var plays: Int
    }

    public fileprivate(set) var seconds = 0.0
    public fileprivate(set) var plays = 0
    public fileprivate(set) var completed = 0
    public fileprivate(set) var trackCount = 0
    public fileprivate(set) var activeDays = 0
    public fileprivate(set) var longestStreak = 0
    public fileprivate(set) var months = Array(repeating: 0.0, count: 12)
    public fileprivate(set) var topTracks: [Rank] = []
    public fileprivate(set) var topArtists: [Rank] = []
}

private struct AnnualTrackLabel: Decodable {
    let title: String
    let artist: String?
}

extension LibraryDatabase {
    public func annualListeningYears(now: Date = Date(), calendar: Calendar = Calendar(identifier: .gregorian)) throws -> [Int] {
        let current = calendar.component(.year, from: now)
        let earliest = try pool.read { db in
            try Double.fetchOne(db, sql: "SELECT MIN(started) FROM history WHERE started >= 0")
        }
        let first = earliest.flatMap { seconds in
            seconds.isFinite ? calendar.component(.year, from: Date(timeIntervalSince1970: seconds)) : nil
        } ?? current
        return Array((min(first, current)...current).reversed())
    }

    public func annualListening(year: Int, calendar: Calendar = Calendar(identifier: .gregorian)) throws -> AnnualListeningReport {
        guard let date = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let bounds = calendar.dateInterval(of: .year, for: date) else { return AnnualListeningReport() }
        return try pool.read { db in
            let rows = try Row.fetchCursor(db, sql: """
                SELECT h.started, h.listened, h.completed,
                    COALESCE(s.song_id, 'track:' || h.track_id) AS song_id,
                    COALESCE(s.payload, t.payload) AS payload
                FROM history h
                LEFT JOIN history_source_snapshot s ON s.history_id = h.id
                LEFT JOIN track t ON t.id = h.track_id
                WHERE h.started >= ? AND h.started < ?
                ORDER BY h.started DESC, h.rowid DESC
                """, arguments: [bounds.start.timeIntervalSince1970, bounds.end.timeIntervalSince1970])

            var report = AnnualListeningReport()
            var days = Set<Date>()
            var tracks: [String: AnnualListeningReport.Rank] = [:]
            var artists: [String: AnnualListeningReport.Rank] = [:]
            let decoder = JSONDecoder()

            while let row = try rows.next() {
                let date = Date(timeIntervalSince1970: row["started"])
                let month = calendar.component(.month, from: date) - 1
                guard report.months.indices.contains(month) else { continue }
                let recorded: Double = row["listened"]
                let seconds = recorded.isFinite ? max(0, recorded) : 0
                let completed: Bool = row["completed"]
                let id: String = row["song_id"]
                let payload: Data? = row["payload"]
                let label = payload.flatMap { try? decoder.decode(AnnualTrackLabel.self, from: $0) }
                let artist = label?.artist?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                days.insert(calendar.startOfDay(for: date))
                report.plays += 1
                if completed { report.completed += 1 }
                report.seconds += seconds
                report.months[month] += seconds
                tracks[id, default: .init(id: id, title: label?.title ?? "未知歌曲", artist: artist, seconds: 0, plays: 0)].seconds += seconds
                tracks[id]?.plays += 1
                if let artist {
                    artists[artist, default: .init(id: artist, title: artist, artist: nil, seconds: 0, plays: 0)].seconds += seconds
                    artists[artist]?.plays += 1
                }
            }

            var previous: Date?
            var streak = 0
            for day in days.sorted() {
                streak = previous.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } == day ? streak + 1 : 1
                report.longestStreak = max(report.longestStreak, streak)
                previous = day
            }
            report.activeDays = days.count
            report.trackCount = tracks.count
            report.topTracks = Self.annualRanking(tracks)
            report.topArtists = Self.annualRanking(artists)
            return report
        }
    }

    private static func annualRanking(_ entries: [String: AnnualListeningReport.Rank]) -> [AnnualListeningReport.Rank] {
        Array(entries.values.sorted {
            if $0.seconds != $1.seconds { return $0.seconds > $1.seconds }
            if $0.plays != $1.plays { return $0.plays > $1.plays }
            return $0.id < $1.id
        }.prefix(5))
    }
}
