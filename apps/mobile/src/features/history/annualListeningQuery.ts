import { sql } from 'drizzle-orm'

import db from '@/lib/db/db'

import {
	annualListeningBounds,
	annualListeningYears,
	summarizeAnnualListening,
	type AnnualHistoryRow,
} from './annualListening'

export function getAnnualListeningYears(currentYear: number) {
	const earliest = db.get<{ start: number | null }>(sql`
		SELECT MIN(start_time) AS start FROM play_history WHERE start_time >= 0
	`)?.start
	return annualListeningYears(earliest ?? null, currentYear)
}

export function getAnnualListening(year: number) {
	const [start, end] = annualListeningBounds(year)
	const rows = db.all<AnnualHistoryRow>(sql`
		WITH events AS (
			SELECT date(h.start_time / 1000, 'unixepoch', 'localtime') AS day,
				COALESCE(s.song_id, 'track:' || h.track_id) AS songId,
				COALESCE(json_extract(s.payload, '$.title'), t.title, '未知歌曲') AS title,
				CASE WHEN s.history_id IS NULL THEN a.name ELSE json_extract(s.payload, '$.artist') END AS artist,
				MAX(0, h.duration_played) AS seconds, h.completed, h.start_time, h.id
			FROM play_history h
			LEFT JOIN history_source_snapshots s ON s.history_id = h.id
			LEFT JOIN tracks t ON t.id = h.track_id
			LEFT JOIN artists a ON a.id = t.artist_id
			WHERE h.start_time >= ${start} AND h.start_time < ${end}
		)
		SELECT day, songId, title, artist, SUM(seconds) AS seconds,
			COUNT(*) AS plays, SUM(completed) AS completed
		FROM events
		GROUP BY day, songId, title, artist
		ORDER BY MAX(start_time) DESC, MAX(id) DESC
	`)
	return summarizeAnnualListening(rows)
}
