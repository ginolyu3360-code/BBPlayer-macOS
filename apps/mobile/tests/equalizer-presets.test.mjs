import assert from 'node:assert/strict'
import { test } from 'node:test'

import { readPresets, savePreset } from '../src/lib/config/equalizerPresets.ts'

await test('save and replace a named preset without changing the original gain array', () => {
	const gains = [3, -2]
	const first = savePreset([], ' 夜听 ', gains)
	gains[0] = 9
	assert.deepEqual(first[0].gains, [3, -2, 0, 0, 0, 0, 0, 0, 0, 0])
	const second = savePreset(first, '播客', [2])
	const updated = savePreset(second, '夜听', [5])
	assert.deepEqual(
		updated.map(({ name }) => name),
		['夜听', '播客'],
	)
	assert.deepEqual(readPresets(JSON.stringify(updated)), updated)
})

await test('older or malformed storage does not prevent valid presets from loading', () => {
	assert.deepEqual(readPresets(undefined), [])
	assert.deepEqual(readPresets('{bad json'), [])
	assert.deepEqual(
		readPresets('[null, {"name":"  "}, {"name":"试听","gains":[99,-99,null]}]'),
		[{ name: '试听', gains: [12, -12, 0, 0, 0, 0, 0, 0, 0, 0] }],
	)
})
