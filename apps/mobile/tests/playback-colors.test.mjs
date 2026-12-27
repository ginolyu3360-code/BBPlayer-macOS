import assert from 'node:assert/strict'
import { test } from 'node:test'

import Color from 'color'

import { playbackColors } from '../src/lib/theme/playbackColors.ts'

await test('cover tones keep player controls and library text readable', () => {
	const base = { elevation: {} }
	assert.equal(playbackColors(base, null, false), base)
	for (const hex of [
		'#ffffff',
		'#000000',
		'#ffff00',
		'#ff0011',
		'#0033ee',
		'#00ff00',
	]) {
		for (const dark of [true, false]) {
			const colors = playbackColors(base, { dominant: { hex } }, dark)
			for (const [a, b] of [
				['primary', 'onPrimary'],
				['primary', 'background'],
				['background', 'onSurfaceVariant'],
			]) {
				assert.ok(Color(colors[a]).contrast(Color(colors[b])) >= 4.5, hex)
			}
		}
	}
})
