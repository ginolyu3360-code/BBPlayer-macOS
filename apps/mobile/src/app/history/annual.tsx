import { useQuery } from '@tanstack/react-query'
import { useIsFocused, useRouter } from 'expo-router'
import { useState } from 'react'
import { ScrollView, StyleSheet, View } from 'react-native'
import {
	ActivityIndicator,
	Appbar,
	Button,
	List,
	Menu,
	Surface,
	Text,
	useTheme,
} from 'react-native-paper'
import { useSafeAreaInsets } from 'react-native-safe-area-context'

import { formatListeningTime } from '@/features/history/annualListening'
import {
	getAnnualListening,
	getAnnualListeningYears,
} from '@/features/history/annualListeningQuery'
import useCurrentTrackId from '@/hooks/player/useCurrentTrackId'
import { trackKeys } from '@/hooks/queries/db/track'

export default function AnnualHistoryPage() {
	const router = useRouter()
	const focused = useIsFocused()
	const { colors } = useTheme()
	const insets = useSafeAreaInsets()
	const trackId = useCurrentTrackId()
	const currentYear = new Date().getFullYear()
	const [year, setYear] = useState(currentYear)
	const [selecting, setSelecting] = useState(false)
	const years = useQuery({
		queryKey: [...trackKeys.history(), 'annual-years', currentYear],
		queryFn: () => getAnnualListeningYears(currentYear),
		enabled: focused,
	})
	const report = useQuery({
		queryKey: [...trackKeys.history(), 'annual', year],
		queryFn: () => getAnnualListening(year),
		enabled: focused,
	})
	const data = report.data
	const maxMonth = Math.max(1, ...(data?.months ?? []))

	return (
		<View style={[styles.container, { backgroundColor: colors.background }]}>
			<Appbar.Header elevated>
				<Appbar.BackAction onPress={() => router.back()} />
				<Appbar.Content title='年度听歌报告' />
			</Appbar.Header>
			<ScrollView
				contentContainerStyle={[
					styles.content,
					{ paddingBottom: insets.bottom + (trackId ? 90 : 24) },
				]}
			>
				<View style={styles.heading}>
					<Text variant='bodyMedium'>本机播放记录</Text>
					<Menu
						visible={selecting}
						onDismiss={() => setSelecting(false)}
						anchor={
							<Button
								icon='calendar'
								onPress={() => setSelecting(true)}
							>
								{year} 年
							</Button>
						}
					>
						{(years.data ?? [currentYear]).map((value) => (
							<Menu.Item
								key={value}
								title={`${value} 年`}
								onPress={() => {
									setYear(value)
									setSelecting(false)
								}}
							/>
						))}
					</Menu>
				</View>
				{report.isError || years.isError ? (
					<Button
						onPress={() => {
							void report.refetch()
							void years.refetch()
						}}
					>
						读取失败，重试
					</Button>
				) : report.isPending ? (
					<ActivityIndicator accessibilityLabel='正在统计播放记录' />
				) : !data?.plays ? (
					<Text variant='titleMedium'>这一年还没有播放记录。</Text>
				) : (
					<>
						<Surface
							style={styles.card}
							elevation={1}
						>
							<Text variant='labelLarge'>累计收听</Text>
							<Text variant='headlineMedium'>
								{formatListeningTime(data.seconds)}
							</Text>
							<Text>
								{data.plays} 次播放 · {data.completed} 次完整播放 ·{' '}
								{data.trackCount} 首歌
							</Text>
							<Text>
								{data.activeDays} 天有收听 · 最长连续 {data.longestStreak} 天
							</Text>
						</Surface>
						<Text variant='titleMedium'>每月收听</Text>
						<View style={styles.chart}>
							{data.months.map((seconds, index) => {
								const month = index + 1
								return (
									<View
										key={month}
										style={styles.month}
										accessible
										accessibilityLabel={`${month} 月，${formatListeningTime(seconds)}`}
									>
										<View
											style={{
												width: '70%',
												height: seconds
													? Math.max(3, (78 * seconds) / maxMonth)
													: 1,
												backgroundColor: seconds
													? colors.primary
													: colors.outlineVariant,
												borderRadius: 3,
											}}
										/>
										<Text variant='labelSmall'>{month}</Text>
									</View>
								)
							})}
						</View>
						{[
							{ heading: '歌曲排行 · 按时长', items: data.topTracks },
							{ heading: '歌手排行 · 按时长', items: data.topArtists },
						].map(
							({ heading, items }) =>
								items.length > 0 && (
									<View key={heading}>
										<Text variant='titleMedium'>{heading}</Text>
										{items.map((item, index) => (
											<List.Item
												key={item.id}
												title={`${index + 1}. ${item.title}`}
												description={[
													item.artist,
													`${formatListeningTime(item.seconds)} · ${item.plays} 次`,
												]
													.filter(Boolean)
													.join(' · ')}
											/>
										))}
									</View>
								),
						)}
					</>
				)}
			</ScrollView>
		</View>
	)
}

const styles = StyleSheet.create({
	container: { flex: 1 },
	content: { padding: 20, gap: 18 },
	heading: {
		flexDirection: 'row',
		justifyContent: 'space-between',
		alignItems: 'center',
	},
	card: { padding: 18, gap: 8, borderRadius: 16 },
	chart: { flexDirection: 'row', alignItems: 'flex-end', minHeight: 96 },
	month: { flex: 1, alignItems: 'center', gap: 5 },
})
