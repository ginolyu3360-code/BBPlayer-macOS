import type { LyricLine } from '@bbplayer/splash'

export function locateLyric(
	lyrics: readonly Pick<LyricLine, 'startTime' | 'endTime'>[],
	time: number,
) {
	let lo = 0
	let hi = lyrics.length
	while (lo < hi) {
		const mid = Math.floor((lo + hi) / 2)
		if (lyrics[mid].startTime <= time) lo = mid + 1
		else hi = mid
	}
	const index = lo - 1
	const line = lyrics[index]
	const next = lyrics[lo]
	const gapStart = line?.endTime ?? 0
	return {
		index,
		isInterlude:
			!!next &&
			gapStart >= (line?.startTime ?? 0) &&
			next.startTime - gapStart >= 4000 &&
			time >= gapStart,
	}
}
