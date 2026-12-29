import Foundation
import GRDB

private struct DeletedPlaylistSnapshot: Codable {
    var playlist: Playlist
    var tracks: [Track]
    var addedDates: [String: Double]?
}

public struct HistorySummary: Sendable {
    public var seconds: Double
    public var completed: Int
    public var days: [String: Double]
    public var ranking: [(track: Track, seconds: Double, count: Int)]
}

public struct ListeningEvent: Identifiable, Sendable {
    public var id: String
    public var track: Track
    public var started: Date
    public var seconds: Double
    public var completed: Bool
}

public struct PlaylistDuration: Equatable, Sendable {
    public let trackCount: Int
    public let knownCount: Int
    public let seconds: Double
}

public struct PlaylistTrackFilter: Equatable, Sendable {
    public enum Duration: String, CaseIterable, Sendable {
        case any, short, medium, long

        public func includes(_ seconds: Double) -> Bool {
            if self == .any { return true }
            guard seconds.isFinite, seconds > 0 else { return false }
            switch self {
            case .any: return true
            case .short: return seconds < 180
            case .medium: return seconds >= 180 && seconds < 360
            case .long: return seconds >= 360
            }
        }
    }

    public enum Added: Equatable, Sendable {
        case any
        case since(Date)
        case unknown
    }

    public var query: String
    public var artist: String
    public var duration: Duration
    public var added: Added

    public init(query: String = "", artist: String = "", duration: Duration = .any, added: Added = .any) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        self.duration = duration
        self.added = added
    }

    public var isEmpty: Bool { query.isEmpty && artist.isEmpty && duration == .any && added == .any }
}

public final class LibraryDatabase: LibraryRepository, @unchecked Sendable {
    public let pool: DatabasePool
    let databaseURL: URL
    private let encoder = JSONEncoder()
    public init(url: URL) throws {
        databaseURL = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        pool = try DatabasePool(path: url.path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("native-v1") { db in
            try db.execute(sql: """
                CREATE TABLE track (id TEXT PRIMARY KEY, title TEXT NOT NULL, artist TEXT NOT NULL, payload BLOB NOT NULL);
                CREATE INDEX track_title ON track(title);
                CREATE TABLE playlist (id TEXT PRIMARY KEY, title TEXT NOT NULL, payload BLOB NOT NULL);
                CREATE TABLE playlist_track (playlist_id TEXT NOT NULL REFERENCES playlist(id) ON DELETE CASCADE,
                    track_id TEXT NOT NULL REFERENCES track(id), sort_order INTEGER NOT NULL,
                    PRIMARY KEY (playlist_id, track_id));
                CREATE INDEX playlist_order ON playlist_track(playlist_id, sort_order);
                CREATE TABLE history (id TEXT PRIMARY KEY, track_id TEXT NOT NULL REFERENCES track(id),
                    started REAL NOT NULL, listened REAL NOT NULL DEFAULT 0, completed INTEGER NOT NULL DEFAULT 0);
                CREATE INDEX history_started ON history(started);
                CREATE INDEX history_track ON history(track_id);
                CREATE TABLE state (key TEXT PRIMARY KEY, value BLOB NOT NULL);
                CREATE TABLE resume (track_id TEXT PRIMARY KEY, position REAL NOT NULL, rate REAL NOT NULL);
                CREATE TABLE lyric (track_id TEXT PRIMARY KEY, payload BLOB NOT NULL);
                """)
        }
        migrator.registerMigration("native-v2-song-identity") { db in
            try SongIdentitySchema.migrate(db)
        }
        migrator.registerMigration("native-v3-sync") { db in
            try SyncEngine.migrate(db)
        }
        migrator.registerMigration("native-v4-playlist-additions") { db in
            // Existing rows have no reliable addition date. The local record is tied to the
            // song identity so source replacement and sync order updates keep known dates.
            try db.execute(sql: """
                CREATE TABLE playlist_addition (
                    playlist_id TEXT NOT NULL REFERENCES playlist(id) ON DELETE CASCADE,
                    song_id TEXT NOT NULL REFERENCES library_song(id) ON DELETE CASCADE,
                    added REAL NOT NULL,
                    PRIMARY KEY (playlist_id, song_id)
                )
                """)
        }
        // Only an existing schema with pending migrations needs rollback material.
        // Never recover a failed open/migration by replacing the library with an empty one.
        let needsProtection = try pool.read { db in
            try !migrator.hasCompletedMigrations(db) && Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")! > 0
        }
        if needsProtection {
            let directory = url.deletingLastPathComponent().appendingPathComponent("migration-backups", isDirectory: true)
            let destination = directory.appendingPathComponent("\(url.lastPathComponent)-\(UUID().uuidString).sqlite")
            try DatabaseSnapshot.create(from: pool, at: destination)
        }
        try migrator.migrate(pool)
    }
    public func playlists() throws -> [Playlist] {
        try pool.read { db in
            try Row.fetchAll(db, sql: "SELECT p.payload, COUNT(pt.track_id) AS item_count FROM playlist p LEFT JOIN playlist_track pt ON pt.playlist_id=p.id GROUP BY p.id ORDER BY p.title")
                .map { row in
                    var item = try JSONDecoder().decode(Playlist.self, from: row["payload"])
                    item.count = row["item_count"]; return item
                }
        }
    }
    public func tracks(playlistID: String, limit: Int = 100, offset: Int = 0) throws -> [Track] {
        try playlistTracks(playlistID: playlistID, query: "", limit: limit, offset: offset)
    }
    public func playlistTracks(playlistID: String, query: String = "", limit: Int = Int.max, offset: Int = 0) throws -> [Track] {
        try playlistTracks(playlistID: playlistID, filter: PlaylistTrackFilter(query: query), limit: limit, offset: offset)
    }

    public func playlistTracks(playlistID: String, filter: PlaylistTrackFilter, limit: Int = Int.max, offset: Int = 0) throws -> [Track] {
        let (source, arguments) = Self.playlistSelection(playlistID: playlistID, filter: filter)
        return try pool.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT t.payload " + source + " ORDER BY pt.sort_order, pt.track_id LIMIT ? OFFSET ?",
                                        arguments: arguments + [limit, offset])
            let decoder = JSONDecoder()
            return try rows.map { try decoder.decode(Track.self, from: $0["payload"]) }
        }
    }

    public func playlistDurations(playlistID: String, query: String = "") -> AsyncValueObservation<PlaylistDuration> {
        playlistDurations(playlistID: playlistID, filter: PlaylistTrackFilter(query: query))
    }

    public func playlistDurations(playlistID: String, filter: PlaylistTrackFilter) -> AsyncValueObservation<PlaylistDuration> {
        let (source, arguments) = Self.playlistSelection(playlistID: playlistID, filter: filter)
        return ValueObservation.tracking { db in
            let row = try Row.fetchOne(db, sql: """
                WITH durations AS MATERIALIZED (
                    SELECT \(Self.playlistDurationExpression) AS duration \(source)
                )
                SELECT COUNT(*) AS track_count,
                    COUNT(*) FILTER (WHERE duration > 0 AND duration <= ?) AS known_count,
                    TOTAL(duration) FILTER (WHERE duration > 0 AND duration <= ?) AS seconds
                FROM durations
                """, arguments: arguments + [Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude])!
            return PlaylistDuration(trackCount: row["track_count"], knownCount: row["known_count"], seconds: row["seconds"])
        }.removeDuplicates().values(in: pool, bufferingPolicy: .bufferingNewest(1))
    }

    private static let playlistDurationExpression = """
        CASE WHEN json_valid(CAST(t.payload AS TEXT))
            THEN json_extract(CAST(t.payload AS TEXT), '$.duration') END
        """

    private static func playlistSelection(playlistID: String, filter: PlaylistTrackFilter) -> (String, StatementArguments) {
        var source = "FROM playlist_track pt JOIN track t ON t.id = pt.track_id"
        if filter.added != .any {
            source += " " + """
                LEFT JOIN song_source membership ON membership.source_id = pt.track_id
                LEFT JOIN playlist_addition addition ON addition.playlist_id = pt.playlist_id AND addition.song_id = membership.song_id
                """
        }
        var criteria = ["pt.playlist_id = ?"]
        var arguments: StatementArguments = [playlistID]
        if !filter.query.isEmpty {
            // SQLite LIKE uses an explicit escape so the query treats literal % and _ as text.
            criteria.append(#"(t.title LIKE ? ESCAPE '\' OR t.artist LIKE ? ESCAPE '\')"#)
            let pattern = playlistSearchPattern(filter.query)
            arguments += [pattern, pattern]
        }
        if !filter.artist.isEmpty {
            criteria.append(#"t.artist LIKE ? ESCAPE '\'"#)
            arguments += [playlistSearchPattern(filter.artist)]
        }
        if filter.duration != .any {
            let duration = playlistDurationExpression
            let known = "(\(duration)) > 0 AND (\(duration)) <= ?"
            arguments += [Double.greatestFiniteMagnitude]
            switch filter.duration {
            case .short: criteria.append(known + " AND (\(duration)) < 180")
            case .medium: criteria.append(known + " AND (\(duration)) >= 180 AND (\(duration)) < 360")
            case .long: criteria.append(known + " AND (\(duration)) >= 360")
            case .any: break
            }
        }
        switch filter.added {
        case .since(let date):
            criteria.append("addition.added >= ?")
            arguments += [date.timeIntervalSince1970]
        case .unknown:
            criteria.append("addition.added IS NULL")
        case .any:
            break
        }
        return (source + " WHERE " + criteria.joined(separator: " AND "), arguments)
    }

    private static func playlistSearchPattern(_ query: String) -> String {
        "%" + query.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_") + "%"
    }

    public func savePlaylist(_ playlist: Playlist, tracks: [Track]) throws {
        let data = try JSONEncoder().encode(playlist)
        try pool.write { db in
            let before = try SyncEngine.playlistState(playlist.id, in: db)
            try db.execute(sql: "INSERT INTO playlist(id,title,payload) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET title=excluded.title,payload=excluded.payload", arguments: [playlist.id, playlist.title, data])
            let previousSources = Set(try String.fetchAll(db, sql: "SELECT track_id FROM playlist_track WHERE playlist_id=?",
                                                          arguments: [playlist.id]))
            try db.execute(sql: "DELETE FROM playlist_track WHERE playlist_id=?", arguments: [playlist.id])
            let added = Date().timeIntervalSince1970
            for (index, track) in tracks.enumerated() {
                try Self.upsert(track, in: db)
                let sourceID = try SongIdentitySchema.librarySourceID(trackID: track.id, in: db)
                try db.execute(sql: "INSERT OR IGNORE INTO playlist_track VALUES(?,?,?)", arguments: [playlist.id, sourceID, index])
                if db.changesCount > 0, !previousSources.contains(sourceID) {
                    try Self.recordAddition(to: playlist.id, sourceID: sourceID, date: added, replacing: false, in: db)
                }
            }
            try db.execute(sql: """
                DELETE FROM playlist_addition WHERE playlist_id=? AND song_id NOT IN (
                    SELECT m.song_id FROM playlist_track pt JOIN song_source m ON m.source_id=pt.track_id WHERE pt.playlist_id=?
                )
                """, arguments: [playlist.id, playlist.id])
            try SyncEngine.capturePlaylist(playlist.id, before: before, library: self, db: db)
        }
    }
    public func append(_ track: Track, to playlistID: String) throws {
        try append([track], to: playlistID)
    }
    public func append(_ tracks: [Track], to playlistID: String) throws {
        try pool.write { db in
            let before = try SyncEngine.playlistState(playlistID, in: db)
            var order = try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(sort_order),-1)+1 FROM playlist_track WHERE playlist_id=?", arguments: [playlistID]) ?? 0
            let added = Date().timeIntervalSince1970
            for track in tracks {
                try Self.upsert(track, in: db)
                let sourceID = try SongIdentitySchema.librarySourceID(trackID: track.id, in: db)
                try db.execute(sql: "INSERT OR IGNORE INTO playlist_track VALUES(?,?,?)", arguments: [playlistID, sourceID, order])
                if db.changesCount > 0 {
                    try Self.recordAddition(to: playlistID, sourceID: sourceID, date: added, replacing: true, in: db)
                    order += 1
                }
            }
            try SyncEngine.capturePlaylist(playlistID, before: before, library: self, db: db)
        }
    }
    public func removeTrack(_ trackID: String, from playlistID: String) throws {
        try pool.write { db in
            let before = try SyncEngine.playlistState(playlistID, in: db)
            try db.execute(sql: "DELETE FROM playlist_track WHERE playlist_id=? AND track_id=?", arguments: [playlistID, trackID])
            if db.changesCount > 0 {
                try db.execute(sql: """
                    DELETE FROM playlist_addition WHERE playlist_id=? AND song_id=(SELECT song_id FROM song_source WHERE source_id=?)
                    """, arguments: [playlistID, trackID])
            }
            try SyncEngine.capturePlaylist(playlistID, before: before, library: self, db: db)
        }
    }
    private static func recordAddition(to playlistID: String, sourceID: String, date: Double, replacing: Bool, in db: Database) throws {
        let conflict = replacing ? "DO UPDATE SET added=excluded.added" : "DO NOTHING"
        try db.execute(sql: """
            INSERT INTO playlist_addition(playlist_id,song_id,added)
            SELECT ?,song_id,? FROM song_source WHERE source_id=?
            ON CONFLICT(playlist_id,song_id) \(conflict)
            """, arguments: [playlistID, date, sourceID])
    }
    public func prefixPlaylistTitles(_ lists: [Playlist], prefix: String) throws {
        guard !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        try pool.write { db in
            for list in lists {
                guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM playlist WHERE id=?", arguments: [list.id]),
                      var saved = try? JSONDecoder().decode(Playlist.self, from: data),
                      saved.kind == "local", saved.title == list.title else {
                    throw APIError.unavailable("歌单已变化，请返回重新选择。")
                }
                let before = try SyncEngine.playlistState(list.id, in: db)
                saved.title = prefix + saved.title
                try db.execute(sql: "UPDATE playlist SET title=?,payload=? WHERE id=?",
                               arguments: [saved.title, try JSONEncoder().encode(saved), list.id])
                try SyncEngine.capturePlaylist(list.id, before: before, library: self, db: db)
            }
        }
    }

    public func renamePlaylist(_ id: String, title: String, summary: String? = nil) throws {
        try pool.write { db in
            let before = try SyncEngine.playlistState(id, in: db)
            guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM playlist WHERE id=?", arguments: [id]) else { return }
            var playlist = try JSONDecoder().decode(Playlist.self, from: data); playlist.title = title
            if let summary { playlist.summary = summary }
            try db.execute(sql: "UPDATE playlist SET title=?,payload=? WHERE id=?", arguments: [title, try JSONEncoder().encode(playlist), id])
            try SyncEngine.capturePlaylist(id, before: before, library: self, db: db)
        }
    }
    public func moveTrack(_ trackID: String, in playlistID: String, forward: Bool) throws {
        try pool.write { db in
            let before = try SyncEngine.playlistState(playlistID, in: db)
            guard let order = try Int.fetchOne(db, sql: "SELECT sort_order FROM playlist_track WHERE playlist_id=? AND track_id=?", arguments: [playlistID, trackID]) else { return }
            let comparison = forward ? ">" : "<", sorting = forward ? "ASC" : "DESC"
            guard let row = try Row.fetchOne(db, sql: "SELECT track_id,sort_order FROM playlist_track WHERE playlist_id=? AND sort_order \(comparison) ? ORDER BY sort_order \(sorting) LIMIT 1", arguments: [playlistID, order]) else { return }
            let neighborID: String = row["track_id"], neighborOrder: Int = row["sort_order"]
            try db.execute(sql: "UPDATE playlist_track SET sort_order=? WHERE playlist_id=? AND track_id=?", arguments: [neighborOrder, playlistID, trackID])
            try db.execute(sql: "UPDATE playlist_track SET sort_order=? WHERE playlist_id=? AND track_id=?", arguments: [order, playlistID, neighborID])
            try SyncEngine.capturePlaylist(playlistID, before: before, library: self, db: db)
        }
    }
    /// Places one member before or after another without disturbing rows outside that interval.
    @discardableResult
    public func moveTrack(_ trackID: String, in playlistID: String, relativeTo targetID: String, after: Bool) throws -> Bool {
        guard trackID != targetID else { return false }
        return try pool.write { db in
            let orderSQL = "SELECT sort_order FROM playlist_track WHERE playlist_id=? AND track_id=?"
            guard let sourceOrder = try Int.fetchOne(db, sql: orderSQL, arguments: [playlistID, trackID]),
                  let targetOrder = try Int.fetchOne(db, sql: orderSQL, arguments: [playlistID, targetID]),
                  sourceOrder != targetOrder else { return false }
            let lower = min(sourceOrder, targetOrder), upper = max(sourceOrder, targetOrder)
            let rows = try Row.fetchAll(db, sql: """
                SELECT track_id, sort_order FROM playlist_track
                WHERE playlist_id=? AND sort_order BETWEEN ? AND ? ORDER BY sort_order, track_id
                """, arguments: [playlistID, lower, upper])
            let original: [String] = rows.map { $0["track_id"] }
            var ids = original.filter { $0 != trackID }
            guard let targetIndex = ids.firstIndex(of: targetID) else { return false }
            ids.insert(trackID, at: targetIndex + (after ? 1 : 0))
            guard ids != original else { return false }

            let before = try SyncEngine.playlistState(playlistID, in: db)
            let update = try db.makeStatement(sql: "UPDATE playlist_track SET sort_order=? WHERE playlist_id=? AND track_id=?")
            for (index, id) in ids.enumerated() where id != original[index] {
                let order: Int = rows[index]["sort_order"]
                try update.execute(arguments: [order, playlistID, id])
            }
            try SyncEngine.capturePlaylist(playlistID, before: before, library: self, db: db)
            return true
        }
    }
    public func deletePlaylist(_ id: String) throws {
        try pool.write { db in
            let before = try SyncEngine.playlistState(id, in: db)
            guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM playlist WHERE id=?", arguments: [id]) else { return }
            var playlist = try JSONDecoder().decode(Playlist.self, from: data)
            guard playlist.kind == "local" else { return }
            let tracks = try Row.fetchAll(db, sql: "SELECT t.payload FROM track t JOIN playlist_track pt ON pt.track_id=t.id WHERE pt.playlist_id=? ORDER BY pt.sort_order", arguments: [id])
                .map { try JSONDecoder().decode(Track.self, from: $0["payload"]) }
            playlist.count = tracks.count
            let dates = try Row.fetchAll(db, sql: "SELECT song_id, added FROM playlist_addition WHERE playlist_id=?", arguments: [id])
            let addedDates: [String: Double] = Dictionary(uniqueKeysWithValues: dates.map { ($0["song_id"], $0["added"]) })
            let snapshot = try JSONEncoder().encode(DeletedPlaylistSnapshot(playlist: playlist, tracks: tracks, addedDates: addedDates))
            try db.execute(sql: "INSERT INTO state VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", arguments: ["deleted-playlist", snapshot])
            try db.execute(sql: "DELETE FROM playlist WHERE id=?", arguments: [id])
            try SyncEngine.capturePlaylist(id, before: before, library: self, db: db)
        }
    }
    public func deletedPlaylist() throws -> Playlist? {
        try state(DeletedPlaylistSnapshot.self, key: "deleted-playlist")?.playlist
    }
    @discardableResult public func restoreDeletedPlaylist() throws -> Playlist? {
        try pool.write { db in
            guard let data = try Data.fetchOne(db, sql: "SELECT value FROM state WHERE key=?", arguments: ["deleted-playlist"]) else { return nil }
            let snapshot = try JSONDecoder().decode(DeletedPlaylistSnapshot.self, from: data)
            let playlist = snapshot.playlist
            let before = try SyncEngine.playlistState(playlist.id, in: db)
            guard try !Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM playlist WHERE id=?)", arguments: [playlist.id])! else {
                throw NSError(domain: "BBPlayer.Library", code: 1, userInfo: [NSLocalizedDescriptionKey: "同一歌单已存在，未覆盖现有内容。删除恢复记录仍保留。"])
            }
            try db.execute(sql: "INSERT INTO playlist VALUES(?,?,?)", arguments: [playlist.id, playlist.title, try JSONEncoder().encode(playlist)])
            for (index, track) in snapshot.tracks.enumerated() {
                // Shared track metadata may have changed since deletion; do not overwrite it.
                try db.execute(sql: "INSERT OR IGNORE INTO track VALUES(?,?,?,?)", arguments: [track.id, track.title, track.artist, try JSONEncoder().encode(track)])
                try SongIdentitySchema.ensureSource(trackID: track.id, in: db)
                let sourceID = try SongIdentitySchema.librarySourceID(trackID: track.id, in: db)
                try db.execute(sql: "INSERT OR IGNORE INTO playlist_track VALUES(?,?,?)", arguments: [playlist.id, sourceID, index])
                if let dates = snapshot.addedDates,
                   let song = try String.fetchOne(db, sql: "SELECT song_id FROM song_source WHERE source_id=?", arguments: [sourceID]),
                   let date = dates[song] {
                    try Self.recordAddition(to: playlist.id, sourceID: sourceID, date: date, replacing: false, in: db)
                }
            }
            try db.execute(sql: "DELETE FROM state WHERE key=?", arguments: ["deleted-playlist"])
            try SyncEngine.capturePlaylist(playlist.id, before: before, library: self, db: db)
            return playlist
        }
    }
    public func search(_ text: String, limit: Int = 100, offset: Int = 0) throws -> [Track] {
        try pool.read { db in
            let pattern = "%" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%"
            return try Row.fetchAll(db, sql: "SELECT payload FROM track WHERE title LIKE ? ESCAPE '\\' OR artist LIKE ? ESCAPE '\\' ORDER BY title LIMIT ? OFFSET ?", arguments: [pattern, pattern, limit, offset])
                .map { try JSONDecoder().decode(Track.self, from: $0["payload"]) }
        }
    }
    public func saveState<T: Encodable>(_ value: T, key: String) throws {
        let data = try JSONEncoder().encode(value)
        try pool.write { try $0.execute(sql: "INSERT INTO state VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", arguments: [key, data]) }
    }
    public func removeState(key: String) throws {
        try pool.write { try $0.execute(sql: "DELETE FROM state WHERE key=?", arguments: [key]) }
    }
    public func state<T: Decodable>(_ type: T.Type, key: String) throws -> T? {
        try pool.read { db in
            guard let data = try Data.fetchOne(db, sql: "SELECT value FROM state WHERE key=?", arguments: [key]) else { return nil }
            return try JSONDecoder().decode(type, from: data)
        }
    }
    public func checkpointHistory(id: String, track: Track, started: Date, listened: Double, completed: Bool) throws {
        guard listened.isFinite, listened >= 0 else { return }
        try pool.write { db in
            try Self.upsert(track, in: db)
            try db.execute(sql: """
                INSERT INTO history(id,track_id,started,listened,completed) VALUES(?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET listened=MAX(history.listened,excluded.listened),completed=MAX(history.completed,excluded.completed)
                """, arguments: [id, track.id, started.timeIntervalSince1970, listened, completed])
            // Read the persisted event identity: checkpoints may only increase its totals.
            // Reusing an event ID must never change its original source or snapshot.
            try SongIdentitySchema.snapshotHistory(id: id, evidence: .recordedAtPlayback, in: db)
        }
    }
    public func summary() throws -> HistorySummary {
        try pool.read { db in
            let total = try Row.fetchOne(db, sql: "SELECT COALESCE(SUM(listened),0) AS seconds, COALESCE(SUM(completed),0) AS completed FROM history")!
            var days: [String: Double] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT date(started,'unixepoch','localtime') AS day,SUM(listened) AS seconds FROM history GROUP BY day") {
                days[row["day"]] = row["seconds"]
            }
            let ranking = try Row.fetchAll(db, sql: "SELECT t.payload,SUM(h.listened) AS seconds,COUNT(*) AS plays FROM history h JOIN history_source_snapshot hs ON hs.history_id=h.id JOIN library_song s ON s.id=hs.song_id JOIN track t ON t.id=s.active_source_id GROUP BY s.id ORDER BY seconds DESC LIMIT 100")
                .map { row in (track: try JSONDecoder().decode(Track.self, from: row["payload"]), seconds: row["seconds"] as Double, count: row["plays"] as Int) }
            return HistorySummary(seconds: total["seconds"], completed: total["completed"], days: days, ranking: ranking)
        }
    }
    public func recentTracks(limit: Int = 100, offset: Int = 0) throws -> [Track] {
        try pool.read { db in
            try Row.fetchAll(db, sql: "SELECT t.payload FROM history h JOIN history_source_snapshot hs ON hs.history_id=h.id JOIN library_song s ON s.id=hs.song_id JOIN track t ON t.id=s.active_source_id GROUP BY s.id ORDER BY MAX(h.started) DESC LIMIT ? OFFSET ?", arguments: [limit, offset])
                .map { try JSONDecoder().decode(Track.self, from: $0["payload"]) }
        }
    }
    public func listeningEvents(on date: Date, limit: Int = 100, offset: Int = 0, calendar: Calendar = .current) throws -> [ListeningEvent] {
        guard let interval = calendar.dateInterval(of: .day, for: date) else { return [] }
        return try pool.read { db in
            try Row.fetchAll(db, sql: "SELECT h.id,s.payload,h.started,h.listened,h.completed FROM history h JOIN history_source_snapshot s ON s.history_id=h.id WHERE h.started>=? AND h.started<? ORDER BY h.started DESC,h.id DESC LIMIT ? OFFSET ?", arguments: [interval.start.timeIntervalSince1970, interval.end.timeIntervalSince1970, limit, offset]).map { row in
                ListeningEvent(id: row["id"], track: try JSONDecoder().decode(Track.self, from: row["payload"]), started: Date(timeIntervalSince1970: row["started"]), seconds: row["listened"], completed: row["completed"])
            }
        }
    }
    public func resumePartIndex(in parts: [Track]) throws -> Int? {
        guard parts.count > 1 else { return nil }
        let placeholders = Array(repeating: "?", count: parts.count).joined(separator: ",")
        return try pool.read { db in
            guard let row = try Row.fetchOne(db, sql: """
                SELECT track_id,completed FROM history
                WHERE track_id IN (\(placeholders))
                ORDER BY started DESC,rowid DESC LIMIT 1
                """, arguments: StatementArguments(parts.map(\.id))) else { return nil }
            let trackID: String = row["track_id"]
            let completed: Bool = row["completed"]
            guard let index = parts.firstIndex(where: { $0.id == trackID }) else { return nil }
            let target = completed ? index + 1 : index
            return parts.indices.contains(target) ? target : nil
        }
    }
    public func saveResume(trackID: String, position: Double, rate: Double) throws {
        guard position.isFinite, rate.isFinite else { return }
        try pool.write { try $0.execute(sql: "INSERT INTO resume VALUES(?,?,?) ON CONFLICT(track_id) DO UPDATE SET position=excluded.position,rate=excluded.rate", arguments: [trackID, max(0, position), rate]) }
    }
    public func resume(trackID: String) throws -> (position: Double, rate: Double)? {
        try pool.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT position,rate FROM resume WHERE track_id=?", arguments: [trackID]) else { return nil }
            return (row["position"], row["rate"])
        }
    }
    public func saveLyrics(_ document: LyricDocument, trackID: String, synchronize: Bool = true, track: Track? = nil) throws {
        let data = try JSONEncoder().encode(document)
        try pool.write { db in
            if let track {
                guard track.id == trackID else { throw SyncEngineError.invalidOperation }
                try Self.upsert(track, in: db)
            }
            try db.execute(sql: "INSERT INTO lyric VALUES(?,?) ON CONFLICT(track_id) DO UPDATE SET payload=excluded.payload", arguments: [trackID, data])
            if synchronize {
                try db.execute(sql: "INSERT OR IGNORE INTO sync_lyric_choice VALUES(?)", arguments: [trackID])
                try SyncEngine.captureLyrics(document, sourceID: trackID, library: self, db: db)
            }
        }
    }
    public func lyrics(trackID: String) throws -> LyricDocument? {
        try pool.read { db in
            guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM lyric WHERE track_id=?", arguments: [trackID]) else { return nil }
            return try JSONDecoder().decode(LyricDocument.self, from: data)
        }
    }
    public func isLiked(trackID: String) throws -> Bool {
        try pool.read { db in
            try Bool.fetchOne(db, sql: "SELECT l.liked FROM sync_like l JOIN song_source m ON m.song_id=l.song_id WHERE m.source_id=?", arguments: [trackID]) ?? false
        }
    }
    public func setLiked(_ liked: Bool, track: Track) throws {
        guard track.source == "bilibili" else { throw SyncEngineError.invalidOperation }
        try pool.write { db in
            try Self.upsert(track, in: db)
            let song = try String.fetchOne(db, sql: "SELECT song_id FROM song_source WHERE source_id=?", arguments: [track.id])!
            try db.execute(sql: "INSERT INTO sync_like VALUES(?,?) ON CONFLICT(song_id) DO UPDATE SET liked=excluded.liked", arguments: [song, liked])
            try SyncEngine.captureLike(song, liked: liked, library: self, db: db)
            let key = "recent-likes"
            let data = try Data.fetchOne(db, sql: "SELECT value FROM state WHERE key=?", arguments: [key])
            var recent = data.flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
            recent.removeAll { $0 == song }
            if liked { recent.insert(song, at: 0) }
            try db.execute(sql: "INSERT INTO state VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                           arguments: [key, try JSONEncoder().encode(Array(recent.prefix(64)))])
        }
    }
    private static func upsert(_ track: Track, in db: Database) throws {
        let data = try JSONEncoder().encode(track)
        try db.execute(sql: "INSERT INTO track VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET title=excluded.title,artist=excluded.artist,payload=excluded.payload", arguments: [track.id, track.title, track.artist, data])
        try SongIdentitySchema.ensureSource(trackID: track.id, in: db)
    }
}

extension LibraryDatabase {
    public struct HomeShelves: Sendable {
        public let frequent: [String]
        public let additions: [Track]
    }

    /// Rank playlists by listening time of their current songs. History has no playlist attribution.
    public func homeShelves() throws -> HomeShelves {
        try pool.read { db in
            let frequent = try String.fetchAll(db, sql: """
                WITH listening AS (
                    SELECT hs.song_id, sum(h.listened) AS seconds
                    FROM history h JOIN history_source_snapshot hs ON hs.history_id = h.id
                    WHERE h.listened > 0 GROUP BY hs.song_id
                )
                SELECT pt.playlist_id FROM playlist_track pt
                JOIN library_song s ON s.active_source_id = pt.track_id
                JOIN listening l ON l.song_id = s.id
                GROUP BY pt.playlist_id ORDER BY sum(l.seconds) DESC, pt.playlist_id LIMIT 4
                """)
            // No insertion timestamp on historical rows. Keep the local song insertion order
            // across source changes and exclude tracks that only appeared in playback history.
            let additions = try Data.fetchAll(db, sql: """
                WITH members AS (SELECT DISTINCT track_id FROM playlist_track)
                SELECT t.payload FROM library_song s JOIN track t ON t.id = s.active_source_id
                LEFT JOIN members m ON m.track_id = t.id
                WHERE m.track_id IS NOT NULL OR t.id LIKE 'local:%'
                ORDER BY s.rowid DESC LIMIT 12
                """).map { try JSONDecoder().decode(Track.self, from: $0) }
            return HomeShelves(frequent: frequent, additions: additions)
        }
    }
}
