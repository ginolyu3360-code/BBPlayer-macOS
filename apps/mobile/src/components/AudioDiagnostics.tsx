import { Orpheus } from '@bbplayer/orpheus'
import { useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { Button, List, Text } from 'react-native-paper'

type Snapshot = Awaited<ReturnType<typeof Orpheus.getStreamInfo>>

const qualityLabels = { aac: '常规 AAC', lossless: '无损', dolby: 'Dolby' }
const outputModes = {
	pcm: 'PCM',
	passthrough: '压缩直通',
	offload: '硬件卸载（Offload）',
}

function formatAudio(
	label: string,
	sampleRate: number,
	channels: number,
	bitrate = 0,
) {
	return [
		label,
		sampleRate > 0 ? sampleRate / 1000 + ' kHz' : '',
		channels > 0 ? channels + ' 声道' : '',
		bitrate > 0 ? Math.round(bitrate / 1000) + ' kbps' : '',
	]
		.filter(Boolean)
		.join(' · ')
}

export default function AudioDiagnostics() {
	const [expanded, setExpanded] = useState(false)
	const [info, setInfo] = useState<Snapshot>()
	const [loading, setLoading] = useState(false)
	const [failed, setFailed] = useState(false)
	const output = info?.outputMode
		? formatAudio(
				info.outputMode === 'pcm'
					? info.outputEncoding || 'PCM'
					: [outputModes[info.outputMode], info.outputEncoding]
							.filter(Boolean)
							.join(' · '),
				info.outputSampleRate,
				info.outputChannels,
			)
		: '尚未初始化'

	const refresh = async () => {
		setLoading(true)
		setFailed(false)
		try {
			setInfo(await Orpheus.getStreamInfo())
		} catch {
			setInfo(undefined)
			setFailed(true)
		} finally {
			setLoading(false)
		}
	}

	return (
		<List.Accordion
			title='音频诊断'
			expanded={expanded}
			onPress={() => {
				setExpanded(!expanded)
				if (!expanded && !loading) void refresh()
			}}
		>
			<View style={styles.details}>
				{failed && <Text>无法读取播放状态。</Text>}
				{info && (
					<>
						{!info.hasTrack && <Text>先播放一首歌，再刷新查看音轨。</Text>}
						{info.hasTrack && (
							<>
								<Text>
									播放状态：{info.isPlaying ? '正在播放' : '尚未开始或已暂停'}
								</Text>
								{info.requestedQuality && (
									<Text>请求音轨：{qualityLabels[info.requestedQuality]}</Text>
								)}
								<Text selectable>
									输入：
									{formatAudio(
										info.codec || info.mime,
										info.sampleRate,
										info.channels,
										info.bitrate,
									) || '尚未读取到音轨'}
								</Text>
								<Text selectable>解码器：{info.decoder || '未报告'}</Text>
								<Text selectable>播放器输出：{output}</Text>
								<Text>
									均衡器：
									{!info.equalizerEnabled
										? '关闭'
										: info.equalizerStatus === 1
											? '工作中'
											: info.equalizerStatus < 0
												? '当前输出不支持'
												: '等待音频输出'}
								</Text>
								{info.fallbackReason === 'playback_error' && (
									<Text>所选音轨播放出错，已尝试用常规 AAC 重试。</Text>
								)}
								{info.fallbackReason === 'aac_instead_of_requested' && (
									<Text>
										请求了高规格音轨，实际读到
										AAC。来源、解码能力或缓存可能影响了选择。
									</Text>
								)}
							</>
						)}
						<Text>
							系统预计输出：{info.expectedRoutes.join('、') || '系统未提供'}
						</Text>
					</>
				)}
				<Button
					loading={loading}
					disabled={loading}
					onPress={() => {
						void refresh()
					}}
				>
					刷新
				</Button>
			</View>
		</List.Accordion>
	)
}

const styles = StyleSheet.create({
	details: { paddingHorizontal: 16, paddingBottom: 8, gap: 6 },
})
