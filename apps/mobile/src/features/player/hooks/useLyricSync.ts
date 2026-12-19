import { Orpheus } from '@bbplayer/orpheus'
import type { LyricLine } from '@bbplayer/splash'
import { useCallback, useEffect, useRef, useState } from 'react'
import { AppState } from 'react-native'
import { useSharedValue } from 'react-native-reanimated'

import { locateLyric } from '@/features/player/utils/lyricTimeline'
import playerProgressEmitter from '@/lib/player/progressListener'
import { toastAndLogError } from '@/utils/error-handling'

export default function useLyricSync(
	lyrics: readonly LyricLine[],
	scrollToIndex: (index: number, animated?: boolean) => void,
	offset: number,
	enabled: boolean,
	trackKey: string | undefined,
) {
	const currentLyricIndex = useSharedValue(-1)
	const following = useRef(true)
	const [isFollowing, setIsFollowing] = useState(true)
	const [isInterlude, setIsInterlude] = useState(false)
	const latestJumpRequest = useRef(0)
	const invalidateSeek = useCallback(() => {
		latestJumpRequest.current += 1
	}, [])

	const alignCurrentLyric = useCallback(
		(animated = true) => {
			const index = currentLyricIndex.get()
			if (enabled && following.current)
				scrollToIndex(Math.max(0, index), animated)
		},
		[currentLyricIndex, enabled, scrollToIndex],
	)

	const browseLyrics = useCallback(() => {
		if (!lyrics.length) return
		following.current = false
		setIsFollowing(false)
	}, [lyrics.length])

	const followLyrics = useCallback(() => {
		following.current = true
		setIsFollowing(true)
		alignCurrentLyric()
	}, [alignCurrentLyric])

	useEffect(() => {
		following.current = true
		setIsFollowing(true)
		setIsInterlude(false)
		currentLyricIndex.set(-1)
		return invalidateSeek
	}, [trackKey, currentLyricIndex, invalidateSeek])

	const handleJumpToLyric = useCallback(
		async (index: number) => {
			const line = lyrics[index]
			if (!line) return
			const requestId = ++latestJumpRequest.current
			try {
				await Orpheus.seekTo(Math.max(0, line.startTime / 1000 - offset))
				if (latestJumpRequest.current !== requestId) return
				currentLyricIndex.set(index)
				setIsInterlude(false)
				followLyrics()
			} catch (error) {
				if (latestJumpRequest.current === requestId) {
					toastAndLogError('跳转歌词失败', error, 'Lyrics')
				}
			}
		},
		[lyrics, offset, currentLyricIndex, followLyrics],
	)

	useEffect(() => {
		if (!enabled || !lyrics.length) return
		let disposed = false
		let receivedProgress = false
		const update = (position: number, animated: boolean) => {
			if (disposed || AppState.currentState !== 'active') return
			const time = (position + offset) * 1000
			if (!Number.isFinite(time)) return

			const { index, isInterlude: inGap } = locateLyric(lyrics, time)
			setIsInterlude(inGap)
			if (index !== currentLyricIndex.get()) {
				currentLyricIndex.set(index)
				alignCurrentLyric(animated)
			}
		}
		const unsubscribe = playerProgressEmitter.subscribe(
			'progress',
			({ position }) => {
				receivedProgress = true
				update(position, true)
			},
		)
		void Orpheus.getPosition()
			.then((position) => {
				if (!receivedProgress) update(position, false)
			})
			.catch(() => undefined)
		return () => {
			disposed = true
			unsubscribe()
		}
	}, [alignCurrentLyric, currentLyricIndex, enabled, lyrics, offset])

	return {
		currentLyricIndex,
		handleJumpToLyric,
		browseLyrics,
		followLyrics,
		alignCurrentLyric,
		isFollowing,
		isInterlude,
	}
}
