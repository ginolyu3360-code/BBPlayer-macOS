package expo.modules.orpheus.audio

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.os.Build
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink

/** Observes resources created by Media3 without configuring a renderer or opening an output. */
@UnstableApi
internal class AudioPlaybackDiagnostics : AnalyticsListener {
    private val decoders = mutableListOf<String>()
    private val outputs = mutableListOf<AudioOutput>()

    val decoder: String? get() = decoders.lastOrNull()
    val output: AudioOutput? get() = outputs.lastOrNull()

    override fun onAudioDecoderInitialized(
        eventTime: AnalyticsListener.EventTime,
        decoderName: String,
        initializedTimestampMs: Long,
        initializationDurationMs: Long,
    ) {
        decoders.add(decoderName)
    }

    override fun onAudioDecoderReleased(eventTime: AnalyticsListener.EventTime, decoderName: String) {
        decoders.remove(decoderName)
    }

    override fun onAudioTrackInitialized(
        eventTime: AnalyticsListener.EventTime,
        audioTrackConfig: AudioSink.AudioTrackConfig,
    ) {
        outputs.add(AudioOutput.from(audioTrackConfig))
    }

    override fun onAudioTrackReleased(
        eventTime: AnalyticsListener.EventTime,
        audioTrackConfig: AudioSink.AudioTrackConfig,
    ) {
        // A delayed release for the old output must not clear a replacement with the same format.
        outputs.remove(AudioOutput.from(audioTrackConfig))
    }
}

@UnstableApi
internal data class AudioOutput(
    val encoding: Int,
    val sampleRate: Int,
    val channelMask: Int,
    val offload: Boolean,
    private val tunneling: Boolean,
    private val bufferSize: Int,
) {
    val mode: String get() = when {
        offload -> "offload"
        Util.isEncodingLinearPcm(encoding) -> "pcm"
        else -> "passthrough"
    }
    val channels: Int get() = if (channelMask > AudioFormat.CHANNEL_OUT_DEFAULT) {
        Integer.bitCount(channelMask)
    } else 0
    val encodingLabel: String get() = when (encoding) {
        C.ENCODING_PCM_8BIT -> "PCM 8-bit"
        C.ENCODING_PCM_16BIT -> "PCM 16-bit"
        C.ENCODING_PCM_24BIT -> "PCM 24-bit"
        C.ENCODING_PCM_32BIT -> "PCM 32-bit"
        C.ENCODING_PCM_FLOAT -> "PCM Float32"
        C.ENCODING_AAC_LC -> "AAC-LC"
        C.ENCODING_AC3 -> "AC-3"
        C.ENCODING_E_AC3 -> "E-AC-3"
        else -> "Android format " + encoding
    }

    companion object {
        fun from(config: AudioSink.AudioTrackConfig) = AudioOutput(
            config.encoding, config.sampleRate, config.channelConfig,
            config.offload, config.tunneling, config.bufferSize,
        )
    }
}

/** Android reports the routes it would use for these attributes, not a per-player route. */
internal fun expectedMediaRoutes(context: Context, attributes: AudioAttributes): List<String> {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return emptyList()
    val audioManager = context.getSystemService(AudioManager::class.java) ?: return emptyList()
    val devices = try {
        audioManager.getAudioDevicesForAttributes(attributes)
    } catch (_: SecurityException) {
        return emptyList()
    }
    return devices.map { device ->
        when (device.type) {
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER,
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER_SAFE -> "扬声器"
            AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "听筒"
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET -> "有线耳机"
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_BLE_SPEAKER -> "蓝牙"
            AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET,
            AudioDeviceInfo.TYPE_USB_ACCESSORY -> "USB 音频"
            AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_HDMI_ARC, AudioDeviceInfo.TYPE_HDMI_EARC -> "HDMI"
            AudioDeviceInfo.TYPE_HEARING_AID -> "助听设备"
            else -> "设备类型 " + device.type
        }
    }.distinct()
}
