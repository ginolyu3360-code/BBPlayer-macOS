import Foundation
import GRDB

extension LibraryDatabase {
    public struct ListeningShelves: Sendable {
        public let unfinished: [Track]
        public let resumePositions: [String: Double]
        public let discovery: [Track]
    }

    public func listeningShelves(includeDiscovery: Bool = true) throws -> ListeningShelves {
        try pool.read { db in
            // Only long-form tracks resume automatically in the playback engine.
            let entries = try Row.fetchAll(db, sql: """
                SELECT t.payload, r.position FROM resume r JOIN track t ON t.id = r.track_id
                JOIN library_song s ON s.active_source_id = t.id
                WHERE r.position > 0 AND json_extract(CAST(t.payload AS TEXT), '$.duration') > 600
                  AND r.position < json_extract(CAST(t.payload AS TEXT), '$.duration') - 0.5
                ORDER BY (SELECT MAX(started) FROM history WHERE track_id = t.id) DESC LIMIT 8
                """).map { row in
                    let track = try JSONDecoder().decode(Track.self, from: row["payload"])
                    return (track: track, position: row["position"] as Double)
                }
            return ListeningShelves(
                unfinished: entries.map(\.track),
                resumePositions: Dictionary(uniqueKeysWithValues: entries.map { ($0.track.id, $0.position) }),
                discovery: includeDiscovery ? try Self.sampleLibrary(db) : []
            )
        }
    }

    public func discoverTracks() throws -> [Track] {
        try pool.read { try Self.sampleLibrary($0) }
    }

    private static func sampleLibrary(_ db: Database) throws -> [Track] {
        // Sort IDs only. Decode at most one shelf, even with a large library.
        try Data.fetchAll(db, sql: """
            WITH candidates AS (
                SELECT track_id AS id FROM playlist_track
                UNION SELECT id FROM track WHERE id LIKE 'local:%'
                UNION SELECT s.active_source_id FROM sync_like l JOIN library_song s ON l.song_id = s.id WHERE l.liked = 1
            ), sample AS MATERIALIZED (SELECT id FROM candidates ORDER BY random() LIMIT 12)
            SELECT t.payload FROM sample JOIN track t ON t.id = sample.id ORDER BY random()
            """).map { try JSONDecoder().decode(Track.self, from: $0) }
    }

    public func playlistArtwork(_ id: String) throws -> [URL] {
        try pool.read { db in
            try String.fetchAll(db, sql: """
                SELECT DISTINCT json_extract(CAST(t.payload AS TEXT), '$.coverURL') AS cover
                FROM playlist_track pt JOIN track t ON t.id = pt.track_id
                WHERE pt.playlist_id = ? AND cover IS NOT NULL ORDER BY pt.sort_order LIMIT 4
                """, arguments: [id]).compactMap(URL.init(string:))
        }
    }

    public func recentFavorites() -> AsyncValueObservation<[Track]> {
        ValueObservation.tracking { db in
            try Data.fetchAll(db, sql: """
                WITH recent AS (
                    SELECT item.value AS song, item.key AS rank FROM state, json_each(CAST(state.value AS TEXT)) item
                    WHERE state.key = 'recent-likes'
                )
                SELECT t.payload FROM sync_like l
                JOIN library_song s ON s.id = l.song_id JOIN track t ON t.id = s.active_source_id
                LEFT JOIN recent ON recent.song = l.song_id
                WHERE l.liked = 1 ORDER BY recent.rank IS NULL, recent.rank, l.rowid DESC LIMIT 12
                """).map { try JSONDecoder().decode(Track.self, from: $0) }
        }.removeDuplicates().values(in: pool, bufferingPolicy: .bufferingNewest(1))
    }

    public func likeChanges(for trackID: String) -> AsyncValueObservation<Bool> {
        ValueObservation.tracking { db in
            try Bool.fetchOne(db, sql: """
                SELECT l.liked FROM sync_like l JOIN song_source m ON m.song_id=l.song_id WHERE m.source_id=?
                """, arguments: [trackID]) ?? false
        }.removeDuplicates().values(in: pool, bufferingPolicy: .bufferingNewest(1))
    }
}
