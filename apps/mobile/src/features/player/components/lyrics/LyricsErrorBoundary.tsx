import * as Clipboard from 'expo-clipboard'
import { Component, type ReactNode } from 'react'
import { StyleSheet, View } from 'react-native'
import { Button, Text } from 'react-native-paper'

import { flatErrorMessage } from '@/utils/log'
import toast from '@/utils/toast'

type Props = { trackKey?: string; children: ReactNode }
type State = { error: Error | null; trackKey?: string }

export class LyricsErrorBoundary extends Component<Props, State> {
	state: State = { error: null, trackKey: this.props.trackKey }

	static getDerivedStateFromProps(props: Props, state: State) {
		return props.trackKey === state.trackKey
			? null
			: { trackKey: props.trackKey, error: null }
	}

	static getDerivedStateFromError(error: unknown) {
		return { error: error instanceof Error ? error : new Error(String(error)) }
	}

	render() {
		const { error } = this.state
		if (!error) return this.props.children

		return (
			<View style={styles.container}>
				<Text variant='titleMedium'>歌词显示出错</Text>
				<Button onPress={() => this.setState({ error: null })}>重试</Button>
				<Button
					onPress={async () => {
						try {
							const copied = await Clipboard.setStringAsync(
								flatErrorMessage(error),
							)
							toast.show(copied ? '已复制错误信息' : '复制失败')
						} catch {
							toast.show('复制失败')
						}
					}}
				>
					复制错误信息
				</Button>
			</View>
		)
	}
}

const styles = StyleSheet.create({
	container: { flex: 1, alignItems: 'center', justifyContent: 'center' },
})
