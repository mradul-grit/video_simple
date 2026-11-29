package dev.storyforge.media_engine

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.AudioProcessor.StreamMetadata
import androidx.media3.common.audio.AudioProcessor.UnhandledAudioFormatException
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/** Background music settings from the plan, with speech ranges in output seconds. */
internal data class PlanMusic(
    val path: String,
    val volume: Double,
    val fadeOutS: Double,
    val duckDb: Double,
    val speech: List<Pair<Double, Double>>,
)

/**
 * Music gain over the output timeline: [PlanMusic.volume] in gaps, lowered by
 * [PlanMusic.duckDb] while someone speaks (150 ms ramps), a 0.6 s fade-in and a fade-out at the end.
 */
internal class MusicEnvelope(private val music: PlanMusic, private val totalS: Double) {
    private val duck = 10.0.pow(music.duckDb / 20)
    private val speech = music.speech.sortedBy { it.first }

    /** 0..1 how much speech is ducking the music at [t]. */
    private fun speaking(t: Double): Double {
        var lo = 0
        var hi = speech.size - 1
        var near = -1
        while (lo <= hi) { // last range starting before t + ramp
            val mid = (lo + hi) / 2
            if (speech[mid].first <= t + RAMP) { near = mid; lo = mid + 1 } else hi = mid - 1
        }
        var best = 0.0
        for (i in max(0, near - 1)..min(speech.size - 1, near + 1)) {
            if (i < 0) continue
            val (a, b) = speech[i]
            val w = when {
                t in a..b -> 1.0
                t < a -> 1 - (a - t) / RAMP // ramp down into speech
                else -> 1 - (t - b) / RAMP // ramp back up after it
            }
            best = max(best, w.coerceIn(0.0, 1.0))
        }
        return best
    }

    fun gain(t: Double): Double {
        val ducked = 1 - speaking(t) * (1 - duck)
        val fadeIn = min(1.0, t / 0.6)
        val fadeOut = if (music.fadeOutS > 0) ((totalS - t) / music.fadeOutS).coerceIn(0.0, 1.0) else 1.0
        return music.volume * ducked * fadeIn * fadeOut
    }

    private companion object {
        const val RAMP = 0.15
    }
}

/** Applies [MusicEnvelope] to one music item that starts at [itemStartS] on the output timeline. */
@UnstableApi
internal class MusicDuckProcessor(private val envelope: MusicEnvelope, private val itemStartS: Double) : BaseAudioProcessor() {
    private var frameIndex = 0L
    private var rate = 48_000

    @Throws(UnhandledAudioFormatException::class)
    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT) {
            throw UnhandledAudioFormatException(inputAudioFormat)
        }
        rate = inputAudioFormat.sampleRate
        return inputAudioFormat
    }

    override fun onFlush(streamMetadata: StreamMetadata) {
        // After a seek the stream resumes at this position within the item.
        frameIndex = streamMetadata.positionOffsetUs * rate / 1_000_000
    }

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
        val block = max(1, rate / 100) // gain updated every 10 ms
        var gain = 0.0
        for (f in 0 until frames) {
            if (f % block == 0) gain = envelope.gain(itemStartS + (frameIndex + f).toDouble() / rate)
            repeat(channels) {
                if (float) {
                    out.putFloat((input.getFloat() * gain).toFloat())
                } else {
                    out.putShort((input.getShort() * gain).toInt().coerceIn(-32768, 32767).toShort())
                }
            }
        }
        frameIndex += frames
        out.flip()
    }
}
