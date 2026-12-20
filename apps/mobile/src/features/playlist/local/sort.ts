import type { Track } from '@/types/core/media'

export const playlistSortOptions = [
	{ value: 'manual', label: '手动顺序' },
	{ value: 'title-asc', label: '标题 · 升序' },
	{ value: 'title-desc', label: '标题 · 降序' },
	{ value: 'artist-asc', label: '歌手 · 升序' },
	{ value: 'artist-desc', label: '歌手 · 降序' },
	{ value: 'duration-asc', label: '时长 · 从短到长' },
	{ value: 'duration-desc', label: '时长 · 从长到短' },
] as const

export type PlaylistSort = (typeof playlistSortOptions)[number]['value']

export function readPlaylistSort(value: string | undefined): PlaylistSort {
	return (
		playlistSortOptions.find((option) => option.value === value)?.value ??
		'manual'
	)
}

const collator = new Intl.Collator(undefined, {
	sensitivity: 'base',
	ignorePunctuation: true,
	numeric: true,
})

function knownDuration(track: Track): number {
	return Number.isFinite(track.duration) && track.duration > 0
		? track.duration
		: 0
}

export function sortPlaylistTracks(
	tracks: Track[],
	sort: PlaylistSort,
): Track[] {
	if (sort === 'manual') return tracks

	const direction = sort.endsWith('-desc') ? -1 : 1
	if (sort.startsWith('duration-')) {
		return [...tracks].sort((a, b) => {
			const left = knownDuration(a)
			const right = knownDuration(b)
			if (!left || !right) return Number(!left) - Number(!right)
			return direction * (left - right)
		})
	}

	const name = sort.startsWith('artist-')
		? (track: Track) => track.artist?.name.trim() ?? ''
		: (track: Track) => track.title.trim()
	return [...tracks].sort((a, b) => {
		const left = name(a)
		const right = name(b)
		if (!left || !right) return Number(!left) - Number(!right)
		return direction * collator.compare(left, right)
	})
}
