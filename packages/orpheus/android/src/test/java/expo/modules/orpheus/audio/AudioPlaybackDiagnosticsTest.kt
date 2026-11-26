package expo.modules.orpheus.audio

import androidx.media3.common.C
import androidx.media3.common.Timeline
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

@UnstableApi
class AudioPlaybackDiagnosticsTest {
    private val time = AnalyticsListener.EventTime(0, Timeline.EMPTY, 0, null, 0, Timeline.EMPTY, 0, null, 0, 0)

    @Test
    fun releasingOldResourcesDoesNotHideIdenticalReplacements() {
        val diagnostics = AudioPlaybackDiagnostics()
        fun stereoPcm() = AudioSink.AudioTrackConfig(C.ENCODING_PCM_16BIT, 48_000, 12, false, false, 4096)

        diagnostics.onAudioDecoderInitialized(time, "fixture-decoder", 0, 0)
        diagnostics.onAudioDecoderInitialized(time, "fixture-decoder", 0, 0)
        diagnostics.onAudioTrackInitialized(time, stereoPcm())
        diagnostics.onAudioTrackInitialized(time, stereoPcm())

        diagnostics.onAudioDecoderReleased(time, "fixture-decoder")
        diagnostics.onAudioTrackReleased(time, stereoPcm())
        assertEquals("fixture-decoder", diagnostics.decoder)
        assertEquals("pcm", diagnostics.output?.mode)
        assertEquals(48_000, diagnostics.output?.sampleRate)
        assertEquals(2, diagnostics.output?.channels)

        diagnostics.onAudioDecoderReleased(time, "fixture-decoder")
        diagnostics.onAudioTrackReleased(time, stereoPcm())
        assertNull(diagnostics.decoder)
        assertNull(diagnostics.output)
    }

    @Test
    fun compressedOutputDistinguishesPassthroughAndOffload() {
        val passthrough = AudioSink.AudioTrackConfig(C.ENCODING_E_AC3, 48_000, 12, false, false, 4096)
        val offload = AudioSink.AudioTrackConfig(C.ENCODING_AAC_LC, 48_000, 12, false, true, 4096)
        assertEquals("passthrough", AudioOutput.from(passthrough).mode)
        assertEquals("offload", AudioOutput.from(offload).mode)
    }
}
