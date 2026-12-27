import type { ExtractedPalette } from '@bbplayer/image-theme-colors'
import Color from 'color'
import type { MD3Colors } from 'react-native-paper/lib/typescript/types'

export function playbackColors(
	base: MD3Colors,
	palette: ExtractedPalette | null,
	dark: boolean,
): MD3Colors {
	const seed = palette?.vibrant ?? palette?.muted ?? palette?.dominant
	if (!seed || !/^#[0-9a-f]{6}$/i.test(seed.hex)) return base
	const source = Color(seed.hex).hsl()
	const hue = source.saturationl() < 8 ? 28 : source.hue()
	const tone = (s: number, l: number) => Color.hsl(hue, s, l).hex()
	const surface = tone(23, dark ? 10 : 97)
	const raised = tone(29, dark ? 18 : 91)
	const text = tone(22, dark ? 94 : 12)
	const primary = tone(60, dark ? 80 : 26)
	const onPrimary = dark ? '#101010' : '#FFFFFF'
	return {
		...base,
		background: surface,
		surface,
		primary,
		onPrimary,
		onBackground: text,
		onSurface: text,
		onSurfaceVariant: tone(15, dark ? 77 : 32),
		primaryContainer: tone(42, dark ? 25 : 87),
		onPrimaryContainer: text,
		secondaryContainer: raised,
		onSecondaryContainer: text,
		surfaceVariant: raised,
		outlineVariant: tone(16, dark ? 33 : 80),
		elevation: {
			...base.elevation,
			level1: tone(24, dark ? 14 : 94),
			level2: raised,
			level3: tone(30, dark ? 21 : 89),
			level4: tone(30, dark ? 23 : 88),
			level5: tone(30, dark ? 25 : 87),
		},
	}
}
