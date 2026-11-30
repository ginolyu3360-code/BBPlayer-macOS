import * as Sentry from '@sentry/react-native'
import * as Application from 'expo-application'
import Constants from 'expo-constants'
import { err, ok, type Result } from 'neverthrow'
import { fetch, prefetchOnAppStart } from 'react-native-nitro-fetch'

import { isPersonalBuild } from '@/lib/config/personalBuild'

const getPersonalRepository = (): string | undefined => {
	const repository: unknown =
		Constants.expoConfig?.extra?.personalUpdateRepository
	if (
		typeof repository !== 'string' ||
		!/^[a-z\d-]+\/BBPlayer-macOS$/i.test(repository)
	)
		return
	return repository
}

const UPDATE_PREFETCH_KEY = 'update-manifest'

export interface ReleaseInfo {
	version: string
	notes: string
	listed_notes?: string[]
	url: string
	downloads?: UpdateDownloads
	build?: number
	forced: boolean
}

export interface UpdateDownloads {
	android?: Record<string, string>
}

export interface UpdateManifest {
	version: string
	notes?: string
	listed_notes?: string[]
	url: string
	downloads?: UpdateDownloads
	forced?: boolean
}

export function registerUpdatePrefetch(): void {
	const manifestUrl = getManifestUrl()
	if (!manifestUrl || isPersonalBuild) return
	void prefetchOnAppStart(manifestUrl, { prefetchKey: UPDATE_PREFETCH_KEY })
}

const getManifestUrl = (): string | undefined => {
	if (isPersonalBuild) {
		const repository = getPersonalRepository()
		return (
			repository &&
			`https://github.com/${repository}/releases/latest/download/bbplayer-android-update.json`
		)
	}
	const extra = Constants?.expoConfig?.extra as
		| { updateManifestUrl?: string }
		| undefined
	return extra?.updateManifestUrl
}

const toError = (e: unknown): Error =>
	e instanceof Error ? e : new Error(String(e))

const normalizeVersion = (v?: string | null): string => {
	if (!v) return '0.0.0'
	return v.startsWith('v') ? v.slice(1) : v
}

export const compareSemver = (a: string, b: string): number => {
	const pa = normalizeVersion(a)
		.split('.')
		.map((n) => parseInt(n, 10) || 0)
	const pb = normalizeVersion(b)
		.split('.')
		.map((n) => parseInt(n, 10) || 0)
	for (let i = 0; i < Math.max(pa.length, pb.length); i++) {
		const ai = pa[i] ?? 0
		const bi = pb[i] ?? 0
		if (ai > bi) return 1
		if (ai < bi) return -1
	}
	return 0
}

export async function fetchLatestRelease(): Promise<
	Result<ReleaseInfo, Error>
> {
	try {
		const manifestUrl = getManifestUrl()
		if (!manifestUrl) {
			return err(new Error('未在 app.config 中配置更新渠道 updateManifestUrl'))
		}
		const res = isPersonalBuild
			? await fetch(manifestUrl, { cache: 'no-store' })
			: await Sentry.startSpan(
					{ name: 'http:fetch:update-manifest', op: 'http' },
					() =>
						fetch(manifestUrl, {
							cache: 'no-store',
							headers: { prefetchKey: UPDATE_PREFETCH_KEY },
						}),
				)
		if (isPersonalBuild && res.status === 404) {
			return ok({
				version: '0.0.0',
				build: 0,
				url: '',
				notes: '',
				forced: false,
			})
		}
		if (!res.ok) {
			return err(new Error(`拉取更新信息: ${res.status} ${res.statusText}`))
		}
		const json: unknown = await res.json()
		if (typeof json !== 'object' || json === null) {
			return err(new Error('更新信息格式错误'))
		}
		const obj = json as Record<string, unknown>
		if (isPersonalBuild) {
			const repository = getPersonalRepository()
			const { version, build, url, notes } = obj
			if (
				!repository ||
				typeof version !== 'string' ||
				!/^\d+\.\d+\.\d+$/.test(version) ||
				typeof build !== 'number' ||
				!Number.isSafeInteger(build) ||
				build <= 0 ||
				obj.applicationId !== 'com.bbplayer.personal' ||
				typeof url !== 'string' ||
				!isPersonalApkUrl(url, repository)
			) {
				return err(new Error('个人版更新信息格式有误'))
			}
			return ok({
				version,
				build,
				url,
				notes: typeof notes === 'string' ? notes : '',
				forced: false,
			})
		}
		const version = obj.version
		const url = obj.url
		if (typeof version !== 'string' || typeof url !== 'string') {
			return err(new Error('更新信息格式错误'))
		}
		const notes = typeof obj.notes === 'string' ? obj.notes : ''
		const listed_notes =
			Array.isArray(obj.listed_notes) &&
			obj.listed_notes.every((i) => typeof i === 'string')
				? obj.listed_notes
				: undefined
		const forced = typeof obj.forced === 'boolean' ? obj.forced : false
		const downloads =
			typeof obj.downloads === 'object' && obj.downloads !== null
				? parseDownloads(obj.downloads)
				: undefined
		const releaseInfo = {
			version: normalizeVersion(version),
			url,
			notes,
			listed_notes,
			downloads,
			forced,
		}
		return ok(releaseInfo)
	} catch (e) {
		return err(toError(e))
	}
}

/**
 * 检查是否有新版本
 * @returns 如果没有新的版本，返回的 update 为 null
 */
export async function checkForAppUpdate(): Promise<
	Result<{ update: ReleaseInfo | null; currentVersion: string }, Error>
> {
	const currentVersion = normalizeVersion(
		Application.nativeApplicationVersion ?? '0.0.0',
	)
	const latest = await fetchLatestRelease()
	if (latest.isErr()) return err(latest.error)
	const info = latest.value
	const currentBuild = Number(Application.nativeBuildVersion)
	if (
		isPersonalBuild &&
		(!Number.isSafeInteger(currentBuild) || currentBuild <= 0)
	) {
		return err(new Error('无法读取当前 Android 构建号'))
	}
	const isNewer = isPersonalBuild
		? (info.build ?? 0) > currentBuild
		: compareSemver(info.version, currentVersion) > 0
	if (!isNewer) {
		return ok({ update: null, currentVersion })
	}
	return ok({ update: info, currentVersion })
}

const parseDownloads = (value: object): UpdateDownloads | undefined => {
	const downloads = value as Record<string, unknown>
	const android = parseStringRecord(downloads.android)
	if (!android) return undefined
	return { android }
}

const parseStringRecord = (
	value: unknown,
): Record<string, string> | undefined => {
	if (typeof value !== 'object' || value === null || Array.isArray(value)) {
		return undefined
	}

	const entries = Object.entries(value)
		.filter(([, v]) => typeof v === 'string')
		.map(([k, v]) => [k, v] as const)

	if (entries.length === 0) return undefined
	return Object.fromEntries(entries)
}

function isPersonalApkUrl(value: string, repository: string): boolean {
	try {
		const url = new URL(value)
		const parts = url.pathname.split('/')
		return (
			url.origin === 'https://github.com' &&
			!url.username &&
			!url.password &&
			!url.search &&
			!url.hash &&
			parts.length === 7 &&
			parts.slice(1, 3).join('/').toLowerCase() === repository.toLowerCase() &&
			parts[3] === 'releases' &&
			parts[4] === 'download' &&
			/^[a-zA-Z0-9][a-zA-Z0-9._-]*$/.test(parts[5] ?? '') &&
			/^[a-zA-Z0-9][a-zA-Z0-9._-]*\.apk$/.test(parts[6] ?? '')
		)
	} catch {
		return false
	}
}
