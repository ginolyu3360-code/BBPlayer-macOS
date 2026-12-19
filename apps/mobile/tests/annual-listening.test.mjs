import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import { test } from 'node:test'
import vm from 'node:vm'

import { sql } from 'drizzle-orm'

import * as stats from '../src/features/history/annualListening.ts'

import { syncServiceFixture } from './helpers/syncServiceFixture.mjs'

await test('annual report reads real local history, including snapshot labels and partial plays', () => {
	const { db, driver, raw, replaceSongSource } = syncServiceFixture()
	try {
		const source = stripTypeScriptTypes(
			readFileSync(
				new URL(
					'../src/features/history/annualListeningQuery.ts',
					import.meta.url,
				),
				'utf8',
			),
		)
			.replace(/^import[\s\S]*?from '[^']+'$/gm, '')
			.replace(/^export /gm, '')
		const { getAnnualListening, getAnnualListeningYears } = new vm.Script(
			`${source};({getAnnualListening,getAnnualListeningYears})`,
		).runInNewContext({ db: driver, sql, ...stats })

		db.exec(`INSERT INTO artists(id,name,source,remote_id) VALUES(1,'Original artist','bilibili','100');
			INSERT INTO tracks(id,unique_key,title,source,artist_id)
			VALUES(1,'bilibili::first','Original title','bilibili',1),
			      (2,'local::second','Other song','local',NULL),
			      (3,'bilibili::replacement','Replacement title','bilibili',1);
			INSERT INTO bilibili_metadata(track_id,bvid,is_multi_page)
			VALUES(1,'first',0),(3,'replacement',0)`)
		const insert = db.prepare(
			'INSERT INTO play_history(track_id,start_time,duration_played,completed) VALUES (?,?,?,?)',
		)
		insert.run(1, new Date(2023, 11, 31, 23, 59).getTime(), 99, 1)
		insert.run(2, new Date(2024, 0, 1, 0, 0).getTime(), 8, 0)
		insert.run(1, new Date(2024, 2, 9, 23, 59).getTime(), 15, 0)
		insert.run(1, new Date(2024, 2, 10, 23, 59).getTime(), 25, 1)
		replaceSongSource(raw, 1, 3)
		insert.run(3, new Date(2024, 2, 11, 0, 0).getTime(), 12, 1)
		insert.run(3, new Date(2025, 0, 1, 0, 0).getTime(), 200, 1)
		db.exec(
			"UPDATE tracks SET title='Renamed later' WHERE id=3; UPDATE artists SET name='Renamed artist' WHERE id=1",
		)

		const result = getAnnualListening(2024)
		assert.equal(result.seconds, 60)
		assert.equal(result.plays, 4)
		assert.equal(result.completed, 2)
		assert.equal(result.activeDays, 4)
		assert.equal(result.longestStreak, 3)
		assert.equal(result.months[0], 8)
		assert.equal(result.months[2], 52)
		assert.equal(result.topTracks[0].title, 'Replacement title')
		assert.equal(result.topTracks[0].plays, 3)
		assert.equal(result.topArtists[0].title, 'Original artist')
		assert.equal(result.topArtists[0].seconds, 52)
		assert.equal(result.trackCount, 2)
		assert.deepEqual(getAnnualListeningYears(2026), [2026, 2025, 2024, 2023])
		assert.equal(getAnnualListening(2026).plays, 0)
	} finally {
		db.close()
	}
})
