import { discoverLANPeersAsync } from '@bbplayer/native'
import { useLocalSearchParams, useRouter } from 'expo-router'
import { useCallback, useEffect, useState, useSyncExternalStore } from 'react'
import { ScrollView, View } from 'react-native'
import {
	Appbar,
	Card,
	List,
	Text,
	TextInput,
	useTheme,
} from 'react-native-paper'
import { useSafeAreaInsets } from 'react-native-safe-area-context'

import Button from '@/components/common/Button'
import { alert } from '@/components/modals/AlertModal'
import { queryClient } from '@/lib/config/queryClient'
import { expoDb, libraryRestoreGate } from '@/lib/db/db'
import {
	connectCloud,
	disconnectLAN,
	getLANStatus,
	rebuildLocalSyncIdentity,
	pairWithMac,
	subscribeLANStatus,
	synchronizeLAN,
} from '@/lib/sync/client'
import { localRecorder } from '@/lib/sync/localRecording'
import type { SyncConflict, SyncOperation } from '@/lib/sync/protocol'
import toast from '@/utils/toast'

function describe(operation: SyncOperation): string {
	if (operation.value.text) return '标题：' + operation.value.text
	if (operation.value.source)
		return (
			'来源：' +
			operation.value.source.track.title +
			' · ' +
			operation.value.source.track.bvid
		)
	if (operation.value.lyrics)
		return `歌词（${operation.value.lyrics.lines.length} 行，偏移 ${operation.value.lyrics.offset} 秒）`
	if (operation.value.order)
		return `歌曲顺序（${operation.value.order.length} 首）`
	return operation.field === 'deleted'
		? operation.value.flag
			? '删除歌单'
			: '保留歌单'
		: operation.value.flag
			? '保留修改'
			: '确认移除'
}
export default function LANSyncSettings() {
	const router = useRouter(),
		params = useLocalSearchParams<{ pair?: string }>(),
		theme = useTheme(),
		insets = useSafeAreaInsets()
	const status = useSyncExternalStore(subscribeLANStatus, getLANStatus)
	const [pairing, setPairing] = useState(''),
		[discovering, setDiscovering] = useState(false),
		[found, setFound] = useState<{ name: string; endpoint: string }[]>([])
	const [conflicts, setConflicts] = useState<SyncConflict[]>([])
	const [cloudEndpoint, setCloudEndpoint] = useState('')
	const [cloudRealm, setCloudRealm] = useState('')
	const [cloudToken, setCloudToken] = useState('')
	const unavailable = status.initializing || status.restartRequired
	let actorID = '',
		ready = false
	if (!unavailable) {
		try {
			libraryRestoreGate.assertReady()
			actorID = localRecorder(expoDb)?.actor ?? ''
			ready = true
		} catch {
			// A restore may have closed the database before the status updates.
		}
	}
	const refresh = useCallback(() => {
		try {
			setConflicts(
				unavailable ? [] : (localRecorder(expoDb)?.engine.conflicts() ?? []),
			)
		} catch {
			setConflicts([])
		}
	}, [unavailable])
	const configurationLocked =
		status.busy || status.loadingProfile || status.restartRequired
	useEffect(() => {
		if (params.pair)
			setPairing('bbplayer-personal://settings/lan-sync?pair=' + params.pair)
	}, [params.pair])
	useEffect(() => {
		refresh()
	}, [refresh, status])
	const connect = () =>
		alert(
			'以 Mac 资料库开始同步？',
			'手机本地歌单中的网络歌曲和喜欢将采用 Mac 基准，已有纯网络本地歌单会被替换。原始音频、含原始音频的歌单和播放历史保留，播放会暂停，并先创建保护备份。首次接收完成后需重启一次，之后两端修改会双向同步。',
			[
				{ text: '取消' },
				{
					text: '备份并配对',
					onPress: () => {
						void pairWithMac(pairing)
							.then(() => {
								setPairing('')
							})
							.catch(() => toast.error('配对未完成，请查看页面上的连接状态'))
					},
				},
			],
		)
	const discover = async () => {
		setDiscovering(true)
		try {
			setFound(await discoverLANPeersAsync())
		} catch {
			toast.error('未能发现设备，请使用 Mac 配对码')
		} finally {
			setDiscovering(false)
		}
	}
	const resolve = (conflict: SyncConflict, variant: SyncOperation) => {
		try {
			localRecorder(expoDb)?.engine.resolveConflict(conflict, variant.id)
			refresh()
			void queryClient.invalidateQueries({ queryKey: ['db'] })
			void synchronizeLAN(false)
		} catch {
			toast.error('冲突内容可能已更新，请刷新后重新选择')
		}
	}
	return (
		<View style={{ flex: 1, backgroundColor: theme.colors.background }}>
			<Appbar.Header>
				<Appbar.BackAction onPress={() => router.back()} />
				<Appbar.Content title='设备间同步' />
			</Appbar.Header>
			<ScrollView
				contentContainerStyle={{
					padding: 16,
					gap: 16,
					paddingBottom: insets.bottom + 100,
				}}
			>
				<Text>
					支持局域网或独立云端同步网络歌单、应用内喜欢和手动歌词。原始音频、下载、历史、进度、设置和登录信息不发送到另一台设备。
				</Text>
				<Card>
					<Card.Content>
						<Text variant='titleMedium'>
							{status.loadingProfile ? '正在读取同步配置' : status.message}
						</Text>
						{status.cloud && (
							<Text>
								云端 · {status.endpoint} · {status.serverID}
							</Text>
						)}
						{status.blocked && !status.configurationProblem && (
							<Text>自动同步已暂停；修正问题后手动重试。</Text>
						)}
					</Card.Content>
					<Card.Actions>
						<Button
							disabled={
								configurationLocked ||
								!status.paired ||
								status.configurationProblem
							}
							loading={status.busy}
							onPress={() => void synchronizeLAN()}
						>
							{status.blocked ? '手动重试' : '立即同步'}
						</Button>
						{status.paired && (
							<Button
								disabled={configurationLocked}
								onPress={() =>
									alert(
										'清除设备同步配置？',
										status.configurationProblem
											? '仅清除本机配置，不删除资料；服务端授权需另行撤销。'
											: status.cloud
												? '手机会停止连接；在服务器配置中撤销该设备令牌后，服务端访问也会停止。'
												: '手机会停止连接。Mac 离线时，请在 Mac 上也撤销该设备的连接权限。',
										[
											{ text: '取消' },
											{
												text: '断开',
												onPress: () =>
													void disconnectLAN().catch(() =>
														toast.error('无法清除配对，请重试'),
													),
											},
										],
									)
								}
							>
								{status.configurationProblem ? '清除旧配置' : '断开配对'}
							</Button>
						)}
					</Card.Actions>
				</Card>
				<Text variant='titleMedium'>与 Mac 配对</Text>
				<Text>
					在 Mac
					设置的“设备间同步”中生成配对码。可用系统相机扫描二维码打开此页，也可粘贴
					Mac 复制的配对内容。配对码只能使用一次，五分钟后失效。
				</Text>
				<TextInput
					label='粘贴配对内容'
					value={pairing}
					onChangeText={setPairing}
					multiline
					autoCapitalize='none'
					autoCorrect={false}
					disabled={configurationLocked}
				/>
				<Button
					mode='contained'
					onPress={connect}
					disabled={
						!pairing.trim() ||
						configurationLocked ||
						status.cloud ||
						status.configurationProblem ||
						!ready
					}
				>
					确认基准并配对
				</Button>
				<Button
					mode='outlined'
					loading={discovering}
					disabled={
						discovering ||
						configurationLocked ||
						status.cloud ||
						status.configurationProblem
					}
					onPress={() => void discover()}
				>
					查找同一网络中的 Mac
				</Button>
				{found.map((peer) => (
					<List.Item
						key={peer.endpoint}
						title={peer.name}
						description={peer.endpoint}
					/>
				))}
				{found.length > 0 && (
					<Text>发现的地址仅供参考，仍需通过 Mac 配对码验证身份。</Text>
				)}
				<Text variant='titleMedium'>云端同步</Text>
				<Text>
					先断开局域网连接。使用服务器管理员配置的地址、资料库 ID
					和此设备专用令牌。连接前备份，不替换本地资料库；遇到身份冲突会停止。
				</Text>
				<Text selectable>设备同步身份：{actorID || '同步已暂停'}</Text>
				{ready && !actorID && !status.paired && !status.loadingProfile && (
					<Button
						mode='outlined'
						disabled={configurationLocked}
						onPress={() =>
							alert(
								'重新建立本地同步身份？',
								'先备份，再以当前本地资料建立新的同步身份。不要直接复用旧云端资料库，需由管理员协调迁移。',
								[
									{ text: '取消' },
									{
										text: '备份并建立',
										onPress: () =>
											void rebuildLocalSyncIdentity().catch(() =>
												toast.error('未能建立同步身份，请检查备份和资料库状态'),
											),
									},
								],
							)
						}
					>
						重新建立本地同步身份
					</Button>
				)}
				<TextInput
					label='HTTPS 服务器地址'
					value={cloudEndpoint}
					onChangeText={setCloudEndpoint}
					autoCapitalize='none'
					autoCorrect={false}
					disabled={status.paired || configurationLocked}
				/>
				<TextInput
					label='服务器资料库 ID'
					value={cloudRealm}
					onChangeText={setCloudRealm}
					autoCapitalize='none'
					autoCorrect={false}
					disabled={status.paired || configurationLocked}
				/>
				<TextInput
					label='设备访问令牌'
					value={cloudToken}
					onChangeText={setCloudToken}
					secureTextEntry
					autoCapitalize='none'
					autoCorrect={false}
					disabled={status.paired || configurationLocked}
				/>
				<Button
					mode='contained'
					disabled={
						status.paired ||
						configurationLocked ||
						!actorID ||
						!cloudEndpoint.trim() ||
						!cloudRealm.trim() ||
						!cloudToken
					}
					onPress={() =>
						void connectCloud(
							cloudEndpoint.trim(),
							cloudRealm.trim(),
							cloudToken,
						)
							.then(() => setCloudToken(''))
							.catch(() =>
								toast.error('云同步连接配置或备份失败，请检查输入和资料库状态'),
							)
					}
				>
					备份并连接云端
				</Button>
				{conflicts.length > 0 && (
					<Text variant='titleMedium'>需要选择的修改</Text>
				)}
				{conflicts.map((conflict, index) => (
					<Card key={conflict.entity + '|' + conflict.field}>
						<Card.Content>
							<Text variant='titleMedium'>冲突 {index + 1}</Text>
							{conflict.variants.map((variant) => (
								<View
									key={variant.id}
									style={{ marginTop: 12, gap: 6 }}
								>
									<Text>{describe(variant)}</Text>
									{variant.value.lyrics && (
										<Text numberOfLines={8}>
											{variant.value.lyrics.lines
												.map((line) => line.text)
												.join('\n')}
										</Text>
									)}
									{variant.value.order && (
										<Text numberOfLines={8}>
											{variant.value.order
												.map(
													(id) =>
														expoDb.getFirstSync<{ title: string }>(
															'SELECT t.title FROM library_songs s JOIN tracks t ON t.unique_key=s.active_source_key WHERE UPPER(s.id)=?',
															[id],
														)?.title ?? '未找到的歌曲',
												)
												.join(' → ')}
										</Text>
									)}
									<Button
										mode='outlined'
										disabled={configurationLocked}
										onPress={() => resolve(conflict, variant)}
									>
										采用此版本
									</Button>
								</View>
							))}
						</Card.Content>
					</Card>
				))}
			</ScrollView>
		</View>
	)
}
