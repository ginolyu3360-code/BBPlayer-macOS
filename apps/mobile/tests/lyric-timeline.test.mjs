import assert from 'node:assert/strict'
import { test } from 'node:test'

import { locateLyric } from '../src/features/player/utils/lyricTimeline.ts'

await test('only timed stretches before a next lyric show an interlude', () => {
	const lines = [
		{ startTime: 5000, endTime: 7000 },
		{ startTime: 12000, endTime: 15999 },
		{ startTime: 16000, endTime: 20000 },
	]
	assert.deepEqual(locateLyric(lines, 0), { index: -1, isInterlude: true })
	assert.deepEqual(locateLyric(lines, 5000), { index: 0, isInterlude: false })
	assert.deepEqual(locateLyric(lines, 7000), { index: 0, isInterlude: true })
	assert.deepEqual(locateLyric(lines, 12000), { index: 1, isInterlude: false })
	assert.deepEqual(locateLyric(lines, 15999), { index: 1, isInterlude: false })
	assert.deepEqual(locateLyric(lines, 22000), { index: 2, isInterlude: false })
	assert.deepEqual(locateLyric([], 0), { index: -1, isInterlude: false })
})
