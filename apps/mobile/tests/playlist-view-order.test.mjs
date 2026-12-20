import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import { test } from 'node:test'
import vm from 'node:vm'

import {
	readPlaylistSort,
	sortPlaylistTracks,
} from '../src/features/playlist/local/sort.ts'

import { syncServiceFixture } from './helpers/syncServiceFixture.mjs'

const tracks = [
	{
		uniqueKey: 'ten',
		title: 'Song 10',
		duration: 0,
		artist: null,
		source: 'local',
	},
	{
		uniqueKey: 'two',
		title: 'Song 2',
		duration: 120,
		artist: { name: 'Beta' },
		source: 'local',
	},
	{
		uniqueKey: 'second-two',
		title: 'song 2',
		duration: 120,
		artist: { name: 'Alpha' },
		source: 'local',
	},
	{
		uniqueKey: 'one',
		title: 'Song 1',
		duration: 90,
		artist: null,
		source: 'local',
	},
]
const keys = (items) => Array.from(items, (item) => item.uniqueKey)

void test('local playlist sorts naturally, puts unknown values last and preserves manual ties', () => {
	assert.equal(readPlaylistSort('invalid'), 'manual')
	assert.equal(readPlaylistSort('duration-desc'), 'duration-desc')
	assert.deepEqual(keys(sortPlaylistTracks(tracks, 'title-asc')), [
		'one',
		'two',
		'second-two',
		'ten',
	])
	assert.deepEqual(keys(sortPlaylistTracks(tracks, 'title-desc')), [
		'ten',
		'two',
		'second-two',
		'one',
	])
	assert.deepEqual(keys(sortPlaylistTracks(tracks, 'artist-asc')), [
		'second-two',
		'two',
		'ten',
		'one',
	])
	assert.deepEqual(keys(sortPlaylistTracks(tracks, 'duration-desc')), [
		'two',
		'second-two',
		'one',
		'ten',
	])
	assert.deepEqual(keys(sortPlaylistTracks(tracks, 'duration-asc')), [
		'one',
		'two',
		'second-two',
		'ten',
	])
	assert.deepEqual(keys(tracks), ['ten', 'two', 'second-two', 'one'])
})

void test('play all and individual track playback use the displayed full playlist order', async () => {
	const source = readFileSync(
		new URL(
			'../src/features/playlist/local/hooks/useLocalPlaylistPlayer.ts',
			import.meta.url,
		),
		'utf8',
	)
		.replace(/^import .*$/gm, '')
		.replace(/^export /gm, '')
	const queued = []
	let databaseReads = 0
	const useLocalPlaylistPlayer = vm.runInNewContext(
		stripTypeScriptTypes(source) + '\nuseLocalPlaylistPlayer',
		{
			useCallback: (callback) => callback,
			useMMKVBoolean: () => [true, () => {}],
			storage: {},
			playlistService: {
				getPlaylistTracks: async () => {
					databaseReads++
					return { isErr: () => false, value: tracks }
				},
			},
			addToQueue: async (options) => {
				queued.push(options)
			},
		},
	)
	const invalid = {
		uniqueKey: 'invalid',
		title: 'Song 0',
		duration: 30,
		source: 'bilibili',
		bilibiliMetadata: { videoIsValid: false },
	}
	const ordered = sortPlaylistTracks([...tracks, invalid], 'title-asc')
	const sortedPlayer = useLocalPlaylistPlayer(7, false, undefined, ordered)
	await sortedPlayer.playAll()
	sortedPlayer.handleTrackPress(tracks[1])
	assert.deepEqual(keys(queued[0].tracks), ['one', 'two', 'second-two', 'ten'])
	assert.deepEqual(keys(queued[1].tracks), keys(queued[0].tracks))
	assert.equal(queued[1].startFromKey, 'two')
	assert.equal(databaseReads, 0)

	await useLocalPlaylistPlayer(7, false).playAll()
	assert.deepEqual(keys(queued[2].tracks), keys(tracks))
	assert.equal(databaseReads, 1)
})

void test('playlist metadata provides the stable identity used by the device-local sort preference', async () => {
	const { db, playlists } = syncServiceFixture()
	try {
		const playlistId = Number(
			db
				.prepare(
					"INSERT INTO playlists (title, type) VALUES ('Fixture', 'local')",
				)
				.run().lastInsertRowid,
		)
		const identity = db
			.prepare('SELECT id FROM playlist_identities WHERE playlist_id = ?')
			.get(playlistId)
		const result = await playlists.getPlaylistMetadata(playlistId)
		assert.equal(result.isOk(), true)
		assert.equal(result.value.playlistIdentity, identity.id)
	} finally {
		db.close()
	}
})
