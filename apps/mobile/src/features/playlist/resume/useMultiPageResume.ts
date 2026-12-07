import {
	PlaybackState,
	useIsPlaying,
	usePlaybackState,
} from '@bbplayer/orpheus'
import { useQuery } from '@tanstack/react-query'

import useCurrentTrackId from '@/hooks/player/useCurrentTrackId'
import { trackKeys } from '@/hooks/queries/db/track'
import { trackService } from '@/lib/services/trackService'
import type { BilibiliTrack } from '@/types/core/media'

export function useMultiPageResume(
	bvid: string | undefined,
	parts: readonly BilibiliTrack[],
) {
	const currentTrackId = useCurrentTrackId()
	const state = usePlaybackState()
	const isPlaying = useIsPlaying()
	const { data: last } = useQuery({
		queryKey: [...trackKeys.history(), 'latestPart', bvid],
		queryFn: () => (bvid ? trackService.getLatestPartPlayback(bvid) : null),
		enabled: !!bvid && parts.length > 1,
	})
	if (!bvid || parts.length < 2) return undefined
	if (
		state !== PlaybackState.ENDED &&
		(isPlaying ||
			state === PlaybackState.READY ||
			state === PlaybackState.BUFFERING)
	) {
		const current = parts.find((part) => part.uniqueKey === currentTrackId)
		if (current) {
			return {
				part: current,
				inPlayer: true,
				listening: isPlaying || state === PlaybackState.BUFFERING,
			}
		}
	}
	if (!last) return undefined
	const index = parts.findIndex(
		(part) => part.bilibiliMetadata.cid === last.cid,
	)
	const part = index < 0 ? undefined : parts[index + (last.completed ? 1 : 0)]
	return part ? { part, inPlayer: false, listening: false } : undefined
}
