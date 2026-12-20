import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire, stripTypeScriptTypes } from 'node:module'
import { test } from 'node:test'
import vm from 'node:vm'

const require = createRequire(new URL('../package.json', import.meta.url))
const { decode } = require('he')
const { ok, ResultAsync } = require('neverthrow')
const log = { extend: () => ({ debug() {}, error() {} }) }

function loadModule(file, value, dependencies = {}) {
	const source = readFileSync(
		new URL('../src/' + file, import.meta.url),
		'utf8',
	)
		.replace(/^import .*$/gm, '')
		.replace(/^export /gm, '')
	return vm.runInNewContext(stripTypeScriptTypes(source) + '\n' + value, {
		log,
		...dependencies,
	})
}

const matchSearchStrategies = loadModule(
	'utils/search.ts',
	'matchSearchStrategies',
	{ URL },
)

void test('bare BV IDs and IDs in video links preserve the case of the video identifier', async () => {
	for (const input of [
		'  BV1Zu411x7mc  ',
		'bv1Zu411x7mc',
		'https://www.bilibili.com/video/BV1Zu411x7mc',
		'https://www.bilibili.com/?bvid=BV1Zu411x7mc',
		'https://www.bilibili.com/#BV1Zu411x7mc',
	]) {
		const result = await matchSearchStrategies(input)
		assert.equal(result.type, 'BVID')
		assert.equal(result.bvid, 'BV1Zu411x7mc')
	}
})

const matching = loadModule(
	'utils/matching.ts',
	'({ cleanString, gaussian, lcsScore })',
)
const parseDurationString = loadModule('utils/time.ts', 'parseDurationString', {
	dayjs: { extend() {}, locale() {} },
	relativeTime: undefined,
})
const song = {
	title: 'Evening Train',
	artists: ['The Band'],
	duration: 180_000,
}
const video = (bvid, typeid, title = song.title, duration = '03:00') => ({
	bvid,
	typeid,
	title,
	duration,
})

async function matchFixture(results) {
	const service = loadModule(
		'lib/services/externalPlaylistService.ts',
		'externalPlaylistService',
		{
			...matching,
			parseDurationString,
			decode,
			ResultAsync,
			setTimeout,
			clearTimeout,
			AbortController,
			bilibiliApi: { searchVideos: async () => ok({ result: results }) },
		},
	)
	const result = await service.matchExternalPlaylist([song], () => {})
	assert.equal(result.isOk(), true)
	return result.value[0].matchedVideo
}

void test('automatic matching skips blocked sections and favors a relevant result in a preferred section', async () => {
	const matched = await matchFixture([
		video('blocked', '29'),
		video('normal', '30'),
		video('unrelated', 130, 'A Different Song'),
		video('wrong-duration', '193', song.title, '05:00'),
		video('preferred', '130', 'Evening Train (Official)'),
	])
	assert.equal(matched.bvid, 'preferred')
})

void test('automatic matching keeps the first eligible result if preferred results do not match the title', async () => {
	const matched = await matchFixture([
		video('blocked-string', '29'),
		video('blocked-number', 31),
		video('normal', 30),
		video('unrelated', '193', 'A Different Song'),
	])
	assert.equal(matched.bvid, 'normal')
})
