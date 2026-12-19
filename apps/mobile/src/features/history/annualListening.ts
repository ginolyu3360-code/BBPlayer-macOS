export interface AnnualHistoryRow {
	day: string
	songId: string
	title: string
	artist: string | null
	seconds: number
	plays: number
	completed: number
}

interface Rank {
	id: string
	title: string
	artist?: string
	seconds: number
	plays: number
}

export function annualListeningBounds(year: number): [number, number] {
	return [new Date(year, 0, 1).getTime(), new Date(year + 1, 0, 1).getTime()]
}

export function annualListeningYears(
	earliest: number | null,
	currentYear: number,
) {
	const first =
		earliest != null && earliest >= 0
			? new Date(earliest).getFullYear()
			: currentYear
	const from = Number.isInteger(first)
		? Math.min(first, currentYear)
		: currentYear
	return Array.from(
		{ length: currentYear - from + 1 },
		(_, index) => currentYear - index,
	)
}

const accumulate = (ranks: Map<string, Rank>, rank: Rank) => {
	const value = ranks.get(rank.id)
	if (value) {
		value.seconds += rank.seconds
		value.plays += rank.plays
	} else {
		ranks.set(rank.id, rank)
	}
}

const top = (ranks: Map<string, Rank>) =>
	[...ranks.values()]
		.sort(
			(a, b) =>
				b.seconds - a.seconds || b.plays - a.plays || a.id.localeCompare(b.id),
		)
		.slice(0, 5)

export function summarizeAnnualListening(rows: readonly AnnualHistoryRow[]) {
	const months = Array.from({ length: 12 }, () => 0)
	const days = new Set<string>()
	const tracks = new Map<string, Rank>()
	const artists = new Map<string, Rank>()
	let seconds = 0
	let plays = 0
	let completed = 0

	// Rows arrive newest first. Keep the last known historical label for each song.
	for (const row of rows) {
		const month = Number(row.day.slice(5, 7)) - 1
		if (month < 0 || month >= 12 || !Number.isInteger(month)) continue
		days.add(row.day)
		months[month] += row.seconds
		seconds += row.seconds
		plays += row.plays
		completed += row.completed
		const artist = row.artist?.trim()
		accumulate(tracks, {
			id: row.songId,
			title: row.title,
			artist,
			seconds: row.seconds,
			plays: row.plays,
		})
		if (artist) {
			accumulate(artists, {
				id: artist,
				title: artist,
				seconds: row.seconds,
				plays: row.plays,
			})
		}
	}

	let previous = -Infinity
	let streak = 0
	let longestStreak = 0
	for (const day of [...days].sort()) {
		// ISO dates compared on a UTC day axis are unaffected by clock changes.
		const ordinal = Date.parse(day) / 86_400_000
		streak = ordinal === previous + 1 ? streak + 1 : 1
		longestStreak = Math.max(longestStreak, streak)
		previous = ordinal
	}

	return {
		months,
		seconds,
		plays,
		completed,
		activeDays: days.size,
		longestStreak,
		trackCount: tracks.size,
		topTracks: top(tracks),
		topArtists: top(artists),
	}
}

export function formatListeningTime(seconds: number) {
	const total = Math.floor(seconds)
	const hours = Math.floor(total / 3600)
	const minutes = Math.floor((total % 3600) / 60)
	if (hours) return `${hours} 小时 ${minutes} 分钟`
	return minutes ? `${minutes} 分钟` : `${total} 秒`
}
