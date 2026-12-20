import { LegendList } from '@legendapp/list/react-native'
import { memo, useCallback, useState } from 'react'
import { RefreshControl, StyleSheet, View } from 'react-native'
import { Button, Text, useTheme } from 'react-native-paper'

import { DataFetchingError } from '@/features/library/shared/DataFetchingError'
import TabDisable from '@/features/library/shared/TabDisabled'
import { MultiPageVideosListSkeleton } from '@/features/library/skeletons/LibraryTabSkeleton'
import useCurrentTrack from '@/hooks/player/useCurrentTrack'
import {
	useGetFavoritePlaylists,
	useInfiniteFavoriteList,
} from '@/hooks/queries/bilibili/favorite'
import { usePersonalInformation } from '@/hooks/queries/bilibili/user'
import useAppStore from '@/hooks/stores/useAppStore'
import type { BilibiliFavoriteListContent } from '@/types/apis/bilibili'

import MultiPageVideosItem from './MultiPageVideosItem'

const renderPlaylistItem = ({
	item,
}: {
	item: BilibiliFavoriteListContent
}) => <MultiPageVideosItem item={item} />

const MultiPageVideosListComponent = memo(() => {
	const { colors } = useTheme()
	const haveTrack = useCurrentTrack()
	const [refreshing, setRefreshing] = useState(false)
	const enable = useAppStore((state) => state.hasBilibiliCookie())

	const {
		data: userInfo,
		isPending: userInfoIsPending,
		refetch: refetchUserInfo,
	} = usePersonalInformation()
	const {
		data: playlists,
		isPending: playlistsIsPending,
		isError: playlistsIsError,
		isRefetching: playlistsIsRefetching,
		refetch: refetchPlaylists,
	} = useGetFavoritePlaylists(userInfo?.mid)
	const mpFolderId = playlists?.find((item) =>
		item.title.startsWith('[mp]'),
	)?.id
	const {
		data: favoriteData,
		isError: isFavoriteDataError,
		isPending: isFavoriteDataPending,
		isRefetching: isFavoriteDataRefetching,
		fetchNextPage,
		refetch: refetchFavoriteData,
		hasNextPage,
	} = useInfiniteFavoriteList(mpFolderId)

	const keyExtractor = useCallback(
		(item: BilibiliFavoriteListContent) => item.bvid,
		[],
	)

	const onRefresh = async () => {
		setRefreshing(true)
		try {
			await Promise.all([refetchPlaylists(), refetchFavoriteData()])
		} finally {
			setRefreshing(false)
		}
	}

	if (!enable) {
		return <TabDisable />
	}

	if (userInfoIsPending || (userInfo?.mid && playlistsIsPending)) {
		return <MultiPageVideosListSkeleton />
	}

	if (!userInfo?.mid || playlistsIsError) {
		return (
			<DataFetchingError
				text='加载失败'
				onRetry={() => {
					void (userInfo?.mid ? refetchPlaylists() : refetchUserInfo())
				}}
			/>
		)
	}

	if (!mpFolderId) {
		return (
			<View style={styles.noMpContainer}>
				<Text
					variant='titleMedium'
					style={styles.noMpText}
				>
					未找到分&thinsp;P&thinsp;视频收藏夹，请先创建一个收藏夹，并以&thinsp;[mp]&thinsp;开头
				</Text>
				<Button
					mode='contained-tonal'
					loading={playlistsIsRefetching}
					disabled={playlistsIsRefetching}
					onPress={() => {
						void refetchPlaylists()
					}}
				>
					刷新
				</Button>
			</View>
		)
	}

	if (isFavoriteDataPending) {
		return <MultiPageVideosListSkeleton />
	}

	if (isFavoriteDataError) {
		return (
			<DataFetchingError
				text='加载失败'
				onRetry={() => {
					void refetchFavoriteData()
				}}
			/>
		)
	}

	return (
		<View style={styles.container}>
			<View style={styles.headerContainer}>
				<Text
					variant='titleMedium'
					style={styles.headerTitle}
				>
					分P视频
				</Text>
				<Text variant='bodyMedium'>
					{favoriteData.pages[0]?.info?.media_count ?? 0}
					&thinsp;个分&thinsp;P&thinsp;视频
				</Text>
			</View>
			<LegendList
				contentContainerStyle={{ paddingBottom: haveTrack ? 90 : 10 }}
				showsVerticalScrollIndicator={false}
				data={favoriteData.pages.flatMap((page) => page.medias ?? []) ?? []}
				renderItem={renderPlaylistItem}
				recycleItems
				keyExtractor={keyExtractor}
				refreshControl={
					<RefreshControl
						refreshing={
							refreshing || playlistsIsRefetching || isFavoriteDataRefetching
						}
						onRefresh={onRefresh}
						colors={[colors.primary]}
						progressViewOffset={50}
					/>
				}
				ListEmptyComponent={
					<Text style={styles.emptyList}>没有分&thinsp;P&thinsp;视频</Text>
				}
				onEndReached={hasNextPage ? () => fetchNextPage() : undefined}
			/>
		</View>
	)
})

const styles = StyleSheet.create({
	container: {
		flex: 1,
		marginHorizontal: 16,
	},
	headerContainer: {
		height: 48,
		marginBottom: 8,
		flexDirection: 'row',
		alignItems: 'center',
		justifyContent: 'space-between',
	},
	headerTitle: {
		fontWeight: 'bold',
	},
	noMpContainer: {
		flex: 1,
		alignItems: 'center',
		justifyContent: 'center',
		gap: 12,
	},
	noMpText: {
		textAlign: 'center',
	},
	emptyList: {
		textAlign: 'center',
	},
})

MultiPageVideosListComponent.displayName = 'MultiPageVideosListComponent'

export default MultiPageVideosListComponent
