package dev.storyforge.media_engine

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.AudioProcessor.UnhandledAudioFormatException
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.min

/**
 * Fades one audio item in at its start and out at its end, so a cut never clicks.
 * One instance per item: it counts frames from the item's start.
 */
@UnstableApi
internal class FadeAudioProcessor(private val fadeMs: Int, private val itemDurationUs: Long) : BaseAudioProcessor() {
    private var frameIndex = 0L
    private var totalFrames = 0L
    private var fadeFrames = 0L

    @Throws(UnhandledAudioFormatException::class)
    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT) {
            throw UnhandledAudioFormatException(inputAudioFormat)
        }
        fadeFrames = inputAudioFormat.sampleRate * fadeMs.toLong() / 1000
        totalFrames = itemDurationUs * inputAudioFormat.sampleRate / 1_000_000
        return inputAudioFormat
    }

    override fun isActive(): Boolean = fadeMs > 0 && super.isActive()

    override fun onFlush() {
        frameIndex = 0
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val channels = inputAudioFormat.channelCount
        val float = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
        val bytesPerFrame = channels * (if (float) 4 else 2)
        val frames = inputBuffer.remaining() / bytesPerFrame
        val out = replaceOutputBuffer(frames * bytesPerFrame).order(ByteOrder.nativeOrder())
        val input = inputBuffer.order(ByteOrder.nativeOrder())
        repeat(frames) {
            var gain = 1.0
            if (fadeFrames > 0) {
                gain = min(1.0, (frameIndex + 1).toDouble() / fadeFrames)
                if (totalFrames > 0) gain = min(gain, ((totalFrames - frameIndex).coerceAtLeast(0)).toDouble() / fadeFrames)
            }
            repeat(channels) {
                if (float) {
                    out.putFloat((input.getFloat() * gain).toFloat())
                } else {
                    out.putShort((input.getShort() * gain).toInt().coerceIn(-32768, 32767).toShort())
                }
            }
            frameIndex++
        }
        out.flip()
    }
}
