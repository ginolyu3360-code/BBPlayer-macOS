package expo.modules.orpheus.audio

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

@UnstableApi
class EqualizerAudioProcessorTest {
    @Test fun emptyDrainInputBeforeFirstPcmBufferDoesNotInterruptPlayback() {
        val processor = EqualizerAudioProcessor()
        processor.configure(AudioProcessor.AudioFormat(48_000, 2, C.ENCODING_PCM_16BIT))
        processor.flush(AudioProcessor.StreamMetadata.DEFAULT)

        processor.queueInput(AudioProcessor.EMPTY_BUFFER)
        assertFalse(processor.output.hasRemaining())

        val pcm = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        pcm.putShort(1200).putShort(-800).flip()
        processor.queueInput(pcm)
        val output = processor.output
        assertEquals(1200, output.short.toInt())
        assertEquals(-800, output.short.toInt())
        assertFalse(output.hasRemaining())

        processor.queueInput(AudioProcessor.EMPTY_BUFFER)
        assertFalse(processor.output.hasRemaining())
    }
}
