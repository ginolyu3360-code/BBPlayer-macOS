import { useRouter } from 'expo-router'
import { ScrollView, StyleSheet, View } from 'react-native'
import { Appbar } from 'react-native-paper'
import { useSafeAreaInsets } from 'react-native-safe-area-context'

import { AudioDiagnosticsDetails } from '@/components/AudioDiagnostics'

export default function PlaybackStatusPage() {
	const router = useRouter()
	const insets = useSafeAreaInsets()
	return (
		<View style={styles.container}>
			<Appbar.Header>
				<Appbar.BackAction onPress={() => router.back()} />
				<Appbar.Content title='播放状态' />
			</Appbar.Header>
			<ScrollView
				contentContainerStyle={{
					paddingTop: 12,
					paddingBottom: insets.bottom + 16,
				}}
			>
				<AudioDiagnosticsDetails />
			</ScrollView>
		</View>
	)
}

const styles = StyleSheet.create({ container: { flex: 1 } })
