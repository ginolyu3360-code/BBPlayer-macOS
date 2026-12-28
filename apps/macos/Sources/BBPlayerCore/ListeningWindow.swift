import Foundation
import GRDB

public struct ListeningWindow: Sendable {
    public struct Entry: Sendable {
        public let track: Track
        public let seconds: Double
        public let plays: Int
    }

    public let seconds: Double
    public let previousSeconds: Double
    public let completed: Int
    public let ranking: [Entry]
    public let overlooked: [Track]
}

extension LibraryDatabase {
    /// Compare two adjacent rolling intervals. Resolve historical songs to their current source.
    public func listeningWindow(days: Int, now: Date = Date()) throws -> ListeningWindow {
        let end = now.timeIntervalSince1970
        let span = Double(max(1, days)) * 86400
        let start = end - span
        return try pool.read { db in
            let totals = try Row.fetchOne(db, sql: """
                SELECT COALESCE(SUM(CASE WHEN started >= ? THEN listened ELSE 0 END),0) AS current_seconds,
                       COALESCE(SUM(CASE WHEN started < ? THEN listened ELSE 0 END),0) AS previous_seconds,
                       COALESCE(SUM(CASE WHEN started >= ? THEN completed ELSE 0 END),0) AS completed
                FROM history WHERE started >= ? AND started < ? AND listened > 0
                """, arguments: [start, start, start, start - span, end])!
            let ranked = try Row.fetchAll(db, sql: """
                WITH usage AS (
                    SELECT hs.song_id, SUM(h.listened) AS seconds, COUNT(*) AS plays
                    FROM history h JOIN history_source_snapshot hs ON h.id = hs.history_id
                    WHERE h.started >= ? AND h.started < ? AND h.listened > 0
                    GROUP BY hs.song_id
                )
                SELECT t.payload, u.seconds, u.plays FROM usage u
                JOIN library_song s ON s.id = u.song_id JOIN track t ON t.id = s.active_source_id
                ORDER BY u.seconds DESC, u.plays DESC, s.id
                """, arguments: [start, end]).map { row in
                    ListeningWindow.Entry(track: try JSONDecoder().decode(Track.self, from: row["payload"]),
                                          seconds: row["seconds"], plays: row["plays"])
                }
            let overlooked = try Data.fetchAll(db, sql: """
                WITH recent AS (
                    SELECT DISTINCT hs.song_id FROM history h
                    JOIN history_source_snapshot hs ON hs.history_id = h.id
                    WHERE h.started >= ? AND h.started < ? AND h.listened > 0
                ), members AS (
                    SELECT DISTINCT m.song_id FROM playlist_track pt JOIN song_source m ON m.source_id = pt.track_id
                )
                SELECT t.payload FROM members m JOIN library_song s ON s.id = m.song_id
                JOIN track t ON t.id = s.active_source_id LEFT JOIN recent r ON r.song_id = s.id
                WHERE r.song_id IS NULL ORDER BY s.rowid DESC
                """, arguments: [start, end]).map { try JSONDecoder().decode(Track.self, from: $0) }
            return ListeningWindow(seconds: totals["current_seconds"], previousSeconds: totals["previous_seconds"],
                                   completed: totals["completed"], ranking: ranked, overlooked: overlooked)
        }
    }
}
