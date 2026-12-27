import type { ExtractedPalette } from '@bbplayer/image-theme-colors'
import ImageThemeColors from '@bbplayer/image-theme-colors'
import { Image } from 'expo-image'
import { createContext, useEffect, useState } from 'react'

import useCurrentTrack from '@/hooks/player/useCurrentTrack'
import { resolveBilibiliImageUrl, resolveTrackCover } from '@/utils/imageUrl'

export const PlaybackPalette = createContext<ExtractedPalette | null>(null)

export function usePlaybackPalette() {
	const track = useCurrentTrack()
	const uri = resolveBilibiliImageUrl(
		track ? resolveTrackCover(track.uniqueKey, track.coverUrl) : null,
	)
	const [palette, setPalette] = useState<ExtractedPalette | null>(null)
	useEffect(() => {
		if (!uri) {
			setPalette(null)
			return
		}
		let active = true
		void Image.loadAsync(uri, { maxWidth: 160, maxHeight: 160 })
			.then((image) =>
				active ? ImageThemeColors.extractThemeColorAsync(image) : null,
			)
			.then((value) => {
				if (active) setPalette(value ?? null)
			})
			.catch(() => {
				if (active) setPalette(null)
			})
		return () => {
			active = false
		}
	}, [uri])
	return palette
}
