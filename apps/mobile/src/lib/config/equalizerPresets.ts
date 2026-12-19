export interface EqualizerPreset {
	name: string
	gains: number[]
}

export function normalizePresetName(name: string) {
	return Array.from(name.trim()).slice(0, 24).join('')
}

function normalizeGains(gains: readonly unknown[]) {
	return Array.from({ length: 10 }, (_, index) => {
		const value = gains[index]
		return typeof value === 'number' && Number.isFinite(value)
			? Math.max(-12, Math.min(12, value))
			: 0
	})
}

export function savePreset(
	presets: readonly EqualizerPreset[],
	name: string,
	gains: readonly unknown[],
): EqualizerPreset[] {
	const normalized = normalizePresetName(name)
	if (!normalized) return [...presets]
	const saved = { name: normalized, gains: normalizeGains(gains) }
	if (presets.some((preset) => preset.name === normalized)) {
		return presets.map((preset) =>
			preset.name === normalized ? saved : preset,
		)
	}
	return [...presets, saved]
}

export function readPresets(raw: string | undefined): EqualizerPreset[] {
	try {
		const data: unknown = JSON.parse(raw ?? '[]')
		if (!Array.isArray(data)) return []
		let presets: EqualizerPreset[] = []
		for (const entry of data as unknown[]) {
			if (!entry || typeof entry !== 'object') continue
			if (!('name' in entry) || typeof entry.name !== 'string') continue
			if (!('gains' in entry) || !Array.isArray(entry.gains)) continue
			presets = savePreset(presets, entry.name, entry.gains)
		}
		return presets
	} catch {
		return []
	}
}
