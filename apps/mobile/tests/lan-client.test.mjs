import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire, stripTypeScriptTypes } from 'node:module'
import { test } from 'node:test'
import vm from 'node:vm'

const require = createRequire(new URL('../package.json', import.meta.url))
const { Buffer: mobileBuffer } = require('buffer/')
const imports = {
	'@bbplayer/native':
		'{ discoverLANPeersAsync, requestLANSyncAsync, requestCloudSyncAsync }',
	'@bbplayer/orpheus': '{ Orpheus }',
	buffer: '{ Buffer }',
	'expo-secure-store': 'SecureStore',
	'expo-sqlite': 'SQLite',
	'react-native': '{ AppState }',
	'@/lib/backup/automatic': '{ createProtectionBackup }',
	'@/lib/config/queryClient': '{ queryClient }',
	'@/lib/db/db': '{ expoDb, libraryRestoreGate, restoreDatabase }',
	'./localRecording':
		'{ LocalSyncRecorder, localRecorder, rebaselineLocalSync }',
}
const source = stripTypeScriptTypes(
	readFileSync(new URL('../src/lib/sync/client.ts', import.meta.url), 'utf8'),
)
	.replace(
		/^import[\s\S]*?from ['"]([^'"]+)['"];?$/gm,
		(_, id) => `const ${imports[id]} = deps[${JSON.stringify(id)}]`,
	)
	.replace(/^export /gm, '')
const gateSource = stripTypeScriptTypes(
	readFileSync(
		new URL('../src/lib/db/restoreGate.ts', import.meta.url),
		'utf8',
	),
).replace(/^export /gm, '')
const createRestoreGate = new vm.Script(
	gateSource + ';createRestoreGate',
).runInNewContext()
const serverID = '00000000-0000-0000-0000-000000000001'
const serverActor = '00000000-0000-0000-0000-000000000002'
const endpoint = 'https://192.168.0.2:4321'
const offer = {
	version: 1,
	serverID,
	endpoint,
	pin: 'a'.repeat(64),
	secret: '_'.repeat(43),
}
const invitation =
	'bbplayer-personal://settings/lan-sync?pair=' +
	Buffer.from(JSON.stringify(offer)).toString('base64url')
const profileKey = 'bbplayer-lan-peer-v1'
function harness({
	rejectPair = false,
	cloudReply = 'normal',
	cloudOperations = [{ id: 'local' }],
} = {}) {
	const events = [],
		requests = [],
		meta = new Map(),
		stored = new Map()
	let nextID = 10,
		failing = false,
		deleteFails = false,
		cloudSent = false
	const cloudUploaded = new Set()
	const cloudOutbox = () =>
		cloudOperations.filter((op) => !cloudUploaded.has(op.id))
	const database = {
		getFirstSync(sql, args) {
			if (sql.includes('randomblob'))
				return {
					id: '00000000-0000-0000-0000-' + String(nextID++).padStart(12, '0'),
				}
			const key = sql.includes('key=?')
				? args[0]
				: /key='([^']+)'/.exec(sql)?.[1]
			return meta.has(key) ? { value: meta.get(key) } : null
		},
		runSync(sql, args) {
			if (sql.startsWith('INSERT INTO sync_meta')) meta.set(args[0], args[1])
			if (sql.startsWith('DELETE FROM playlist_tracks'))
				events.push('network reset')
		},
		withTransactionSync: (body) => body(),
	}
	const gate = createRestoreGate(database)
	class LocalSyncRecorder {
		seedIfEmpty() {}
	}
	const deps = {
		'@bbplayer/native': {
			discoverLANPeersAsync: async () => [],
			requestCloudSyncAsync: async (origin, actor, bearer, payload) => {
				const body = JSON.parse(payload)
				assert.equal(origin, 'https://example.invalid')
				assert.equal(actor, meta.get('actor'))
				assert.equal(bearer, 'c'.repeat(43))
				assert.equal(body.serverID, serverID)
				gate.assertReady()
				requests.push({ path: '/v1/cloud/sync', body })
				if (failing) throw new Error('unreachable')
				if (cloudReply === '409') throw new Error('409')
				const operations = cloudSent ? [] : [{ id: 'remote' }]
				cloudSent = true
				return JSON.stringify({
					version: 1,
					deviceID: serverID,
					actor: cloudReply === 'wrongRealm' ? serverActor : serverID,
					operations,
					acknowledged:
						cloudReply === 'badAck'
							? ['unknown']
							: cloudReply === 'missingAck'
								? []
								: body.operations.map((op) => op.id),
					remaining: false,
				})
			},
			requestLANSyncAsync: async (_endpoint, pin, path, bearer, payload) => {
				const body = JSON.parse(payload)
				assert.equal(pin, offer.pin)
				requests.push({ path, body })
				if (path === '/v1/pair') {
					if (rejectPair) throw new Error('401')
					events.push('paired')
					return JSON.stringify({
						version: 1,
						deviceID: serverID,
						actor: serverActor,
						token: 'b'.repeat(43),
					})
				}
				assert.equal(bearer, 'b'.repeat(43))
				if (path === '/v1/revoke') return '{}'
				assert.throws(gate.assertReady)
				if (failing) throw new Error('unreachable')
				return JSON.stringify({
					version: 1,
					deviceID: serverID,
					actor: serverActor,
					operations: body.acknowledged.length ? [] : [{ id: 'op' }],
					acknowledged: [],
					remaining: false,
				})
			},
		},
		'@bbplayer/orpheus': {
			Orpheus: {
				pause: async () => {
					events.push('paused')
				},
			},
		},
		buffer: { Buffer: mobileBuffer },
		'expo-secure-store': {
			getItemAsync: async (key) => stored.get(key),
			setItemAsync: async (key, value) => {
				stored.set(key, value)
			},
			deleteItemAsync: async (key) => {
				if (deleteFails) throw new Error('key store unavailable')
				stored.delete(key)
			},
		},
		'expo-sqlite': { addDatabaseChangeListener: () => ({ remove() {} }) },
		'react-native': {
			AppState: {
				currentState: 'active',
				addEventListener: () => ({ remove() {} }),
			},
		},
		'@/lib/backup/automatic': {
			createProtectionBackup: async () => {
				events.push('backup')
			},
		},
		'@/lib/config/queryClient': {
			queryClient: {
				invalidateQueries: async () => {
					events.push('refresh')
				},
			},
		},
		'@/lib/db/db': {
			expoDb: gate.database,
			libraryRestoreGate: gate,
			restoreDatabase: database,
		},
		'./localRecording': {
			LocalSyncRecorder,
			rebaselineLocalSync: () => {
				events.push('rebaseline')
				meta.set('actor', serverActor)
			},
			localRecorder: () =>
				meta.has('actor')
					? {
							actor: meta.get('actor'),
							engine: {
								outbox: cloudOutbox,
								cloudSnapshot: () => ({
									revision: { [meta.get('actor')]: 1 },
									confirmed: cloudUploaded.size
										? [...cloudUploaded, 'remote']
										: [],
									operations: cloudOutbox(),
								}),
								receiveCloudPage: (ops, _peer, ids) => {
									for (const id of ids) cloudUploaded.add(id)
									return ops.map((op) => op.id)
								},
								receive: (ops) => ops.map((op) => op.id),
								acknowledge: (_peer, ids) => {
									for (const id of ids) cloudUploaded.add(id)
								},
							},
						}
					: undefined,
		},
	}
	const api = new vm.Script(
		source +
			';({pairWithMac,parsePairingOffer,synchronizeLAN,disconnectLAN,getLANStatus,connectCloud,startLANScheduler,rebuildLocalSyncIdentity})',
	).runInNewContext({
		deps,
		URL,
		setTimeout,
		clearTimeout,
		setInterval,
		clearInterval,
	})
	return {
		...api,
		events,
		requests,
		stored,
		meta,
		gate,
		setCloudReply: (v) => {
			cloudReply = v
		},
		setOffline: (v) => {
			failing = v
		},
		setDeleteFails: (v) => {
			deleteFails = v
		},
	}
}
void test('first sync decodes the QR with the Android buffer library and waits for ACK before requiring restart', async () => {
	const h = harness()
	assert.equal(h.parsePairingOffer(invitation).serverID, serverID)
	assert.throws(() => h.parsePairingOffer(invitation + '&extra=yes'))
	await h.pairWithMac(invitation)
	assert.deepEqual(h.events, ['backup', 'paired', 'paused', 'network reset'])
	const sync = h.requests.filter((request) => request.path === '/v1/sync')
	assert.deepEqual(
		sync.map((request) => request.body.acknowledged),
		[[], ['op']],
	)
	assert.ok(sync.every((request) => request.body.operations.length === 0))
	assert.equal(h.getLANStatus().restartRequired, true)
	assert.equal(h.meta.get('accept-mac-baseline'), 'false')
	assert.throws(h.gate.assertReady)
})
void test('authentication failure leaves the phone database open and unchanged', async () => {
	const h = harness({ rejectPair: true })
	await assert.rejects(h.pairWithMac(invitation), /401/)
	assert.deepEqual(h.events, ['backup'])
	assert.equal(h.stored.has(profileKey), false)
	assert.equal(h.getLANStatus().initializing, false)
	h.gate.assertReady()
})
void test('failed initial transfer retains the edit gate and can resume without resetting again', async () => {
	const h = harness()
	h.setOffline(true)
	await h.pairWithMac(invitation)
	assert.equal(h.getLANStatus().initializing, true)
	assert.equal(h.getLANStatus().restartRequired, false)
	assert.throws(h.gate.assertReady)
	h.setOffline(false)
	await h.synchronizeLAN()
	assert.equal(h.getLANStatus().restartRequired, true)
	assert.equal(h.events.filter((e) => e === 'network reset').length, 1)
})
void test('cancelling a partial seed requires restart only after durable unpairing', async () => {
	const h = harness()
	h.setOffline(true)
	await h.pairWithMac(invitation)
	h.setDeleteFails(true)
	await assert.rejects(h.disconnectLAN(), /key store/)
	assert.equal(h.getLANStatus().restartRequired, false)
	assert.equal(h.stored.has(profileKey), true)
	h.setDeleteFails(false)
	await h.disconnectLAN()
	assert.equal(h.stored.has(profileKey), false)
	assert.equal(h.getLANStatus().restartRequired, true)
	assert.throws(h.gate.assertReady)
})

void test('cloud connects without resetting the library, uses its own transport and ACKs remote state', async () => {
	const h = harness()
	h.meta.set('actor', '00000000-0000-0000-0000-000000000003')
	await h.connectCloud('https://example.invalid', serverID, 'c'.repeat(43))
	assert.equal(h.getLANStatus().connected, true)
	assert.equal(h.getLANStatus().cloud, true)
	assert.deepEqual(h.events, ['backup', 'refresh'])
	assert.equal(h.requests.length, 2)
	assert.deepEqual(h.requests[1].body.acknowledged, ['remote'])
	assert.deepEqual(h.requests[0].body.confirmed, [])
	assert.deepEqual(h.requests[1].body.confirmed, ['local', 'remote'])
	assert.equal(h.meta.get('transport-acks'), undefined)
	assert.equal(h.meta.get('transport-acks-cloud:' + serverID), '[]')
	await h.disconnectLAN()
	assert.equal(h.getLANStatus().paired, false)
	assert.equal(h.requests.length, 2)
})
void test('cloud rejects a wrong realm or unsolicited ACK and keeps pending local changes', async () => {
	for (const cloudReply of ['wrongRealm', 'badAck', 'missingAck']) {
		const h = harness({ cloudReply })
		h.meta.set('actor', '00000000-0000-0000-0000-000000000003')
		await h.connectCloud('https://example.invalid', serverID, 'c'.repeat(43))
		assert.equal(h.getLANStatus().connected, false)
		assert.deepEqual(h.events, ['backup'])
		await h.synchronizeLAN()
		assert.equal(h.requests[1].body.operations[0].id, 'local')
	}
})
void test('cloud refuses plaintext and never generates or replaces the local actor', async () => {
	const h = harness()
	await assert.rejects(
		h.connectCloud('https://example.invalid', serverID, 'c'.repeat(43)),
	)
	h.meta.set('actor', '00000000-0000-0000-0000-000000000003')
	await assert.rejects(
		h.connectCloud('http://example.invalid', serverID, 'c'.repeat(43)),
	)
	assert.equal(h.events.length, 0)
	assert.equal(h.requests.length, 0)
})

void test('stored profile is not overwritten while startup has not loaded it', async () => {
	const h = harness()
	h.meta.set('actor', '00000000-0000-0000-0000-000000000003')
	h.stored.set(profileKey, 'existing-profile')
	await assert.rejects(
		h.connectCloud('https://example.invalid', serverID, 'c'.repeat(43)),
		/已有/,
	)
	await assert.rejects(h.pairWithMac(invitation), /已有/)
	assert.equal(h.stored.get(profileKey), 'existing-profile')
	assert.deepEqual(h.events, [])
	assert.deepEqual(h.requests, [])
})

void test('cloud sends one operation exceeding the page target without starving it or its successor', async () => {
	const large = { id: 'large', value: { text: 'x'.repeat(140 * 1024) } }
	assert.ok(Buffer.byteLength(JSON.stringify(large)) > 128 * 1024)
	const h = harness({
		cloudOperations: [{ id: 'before' }, large, { id: 'after' }],
	})
	h.meta.set('actor', '00000000-0000-0000-0000-000000000003')
	await h.connectCloud('https://example.invalid', serverID, 'c'.repeat(43))
	assert.equal(h.getLANStatus().connected, true)
	assert.deepEqual(
		h.requests.map(({ body }) => body.operations.map((op) => op.id)),
		[['before'], ['large'], ['after']],
	)
})

void test('malformed persisted profile is visible and can be cleared without contacting a peer', async () => {
	const h = harness()
	h.stored.set(profileKey, '{broken')
	const stop = h.startLANScheduler()
	try {
		await new Promise(setImmediate)
		assert.equal(h.getLANStatus().configurationProblem, true)
		assert.equal(h.getLANStatus().paired, true)
		await h.disconnectLAN()
		assert.equal(h.stored.has(profileKey), false)
		assert.equal(h.getLANStatus().paired, false)
		assert.equal(h.requests.length, 0)
	} finally {
		stop()
	}
})
void test('saved cloud profile resumes, 409 blocks automatic attempts, explicit retry resumes', async () => {
	const h = harness({ cloudReply: '409' })
	const actor = '00000000-0000-0000-0000-000000000003'
	h.meta.set('actor', actor)
	h.stored.set(
		profileKey,
		JSON.stringify({
			version: 1,
			transport: 'cloud',
			serverID,
			serverActor: serverID,
			actor,
			deviceID: actor,
			endpoint: 'https://example.invalid',
			pin: '',
			token: 'c'.repeat(43),
		}),
	)
	const stop = h.startLANScheduler()
	try {
		await new Promise(setImmediate)
		assert.equal(h.getLANStatus().blocked, true)
		assert.equal(h.getLANStatus().endpoint, 'https://example.invalid')
		assert.equal(h.requests.length, 1)
		await h.synchronizeLAN(false)
		assert.equal(h.requests.length, 1)
		h.setCloudReply('normal')
		await h.synchronizeLAN()
		assert.equal(h.getLANStatus().blocked, false)
		assert.equal(h.getLANStatus().connected, true)
	} finally {
		stop()
	}
})
void test('explicit identity recovery requires no saved profile and backs up before rebuilding', async () => {
	const h = harness()
	h.stored.set(profileKey, 'old')
	await assert.rejects(h.rebuildLocalSyncIdentity())
	assert.deepEqual(h.events, [])
	h.stored.delete(profileKey)
	await h.rebuildLocalSyncIdentity()
	assert.deepEqual(h.events, ['backup', 'rebaseline'])
	await assert.rejects(h.rebuildLocalSyncIdentity())
})
