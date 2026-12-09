package dev.storyforge.media_engine

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import kotlinx.coroutines.ensureActive
import java.nio.ByteOrder
import kotlin.coroutines.coroutineContext
import kotlin.math.PI
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min

/** What the sound of a reference says about its style. Null fields are Not_Measured. */
internal data class AudioStyle(
    /** No audio track, or nothing but silence. */
    val silent: Boolean,
    val hasSpeech: Boolean,
    val medianKeptPauseS: Double?,
    val hasMusic: Boolean,
    /** Music level relative to speech, in dB. */
    val musicLevelDb: Double?,
    /** "ducked" or "steady"; null without music and speech. */
    val duckClass: String?,
    val duckDepthDb: Double?,
    val hasSoundEffects: Boolean,
) {
    companion object {
        val NONE = AudioStyle(true, false, null, false, null, null, null, false)
    }
}

/** Loudness per [AudioStyleMeter.WINDOW_S] window: whole signal, and the part above about 4 kHz. */
internal class LoudnessEnvelope(val totalDb: FloatArray, val highDb: FloatArray) {
    val size: Int get() = totalDb.size
}

/**
 * Measures the sound of a reference: median Kept_Pause, background music (presence, level against
 * speech, ducked or steady) and sound-effect hits at shot boundaries.
 *
 * The audio is decoded on the phone straight to PCM and reduced to a loudness envelope while it
 * streams (one small window at a time). Nothing is written to disk and the samples are dropped
 * as they are read, so memory stays flat for any length. The analysis itself ([analyze]) is a
 * pure function of the envelope. It is deliberately coarse: a fixed silence floor, a speech
 * threshold relative to the loud end of the clip, and a steady-bed test for music.
 */
internal object AudioStyleMeter {
    const val WINDOW_S = 0.05
    const val SILENCE_DB = -55f
    private const val MUSIC_FLOOR_DB = -50f
    /** Speech windows are those within this many dB of the loud end (90th percentile). */
    private const val SPEECH_BELOW_LOUD_DB = 12f
    /**
     * Percentile of all windows taken as the quiet end. Low, because tightly cut speech has
     * pauses in well under a tenth of the windows (0.2 s pauses after 1.6 s of talk are 7%).
     */
    private const val QUIET_PERCENTILE = 0.03
    private const val MIN_SPEECH_RUN = 3
    private const val MIN_SPEECH_WINDOWS = 20
    /** Loud-to-quiet spread below which the sound counts as steady (no speech rhythm). */
    private const val SPEECH_SPREAD_DB = 6f
    private const val BED_SPREAD_DB = 8f
    private const val BED_SHARE = 0.6
    private const val MIN_BED_WINDOWS = 20
    private const val DUCK_MIN_DB = 3.0
    private const val DUCK_MAX_DB = 40.0
    const val MIN_PAUSE_S = 0.05
    const val MAX_PAUSE_S = 2.0
    private const val SFX_RISE_DB = 10f
    private const val SFX_MIN_HITS = 3
    private const val SFX_MIN_SHARE = 0.4

    /** Decode the audio of [uri] and measure it. [boundaries] are the shot boundary times in seconds. */
    suspend fun run(
        context: Context,
        uri: Uri,
        boundaries: List<Double>,
        onProgress: (Double) -> Unit,
    ): AudioStyle {
        val envelope = decodeEnvelope(context, uri, onProgress) ?: return AudioStyle.NONE
        return analyze(envelope, boundaries)
    }

    // -------- pure analysis --------

    fun analyze(env: LoudnessEnvelope, boundaries: List<Double>): AudioStyle {
        val n = env.size
        val total = env.totalDb
        val active = total.filter { it > SILENCE_DB }
        if (n == 0 || active.size < max(1, n / 50)) return AudioStyle.NONE

        val sorted = active.sorted()
        val loud = percentile(sorted, 0.9)
        val quiet = percentile(total.sorted(), QUIET_PERCENTILE)
        // Normally speech is anything within 12 dB of the loud end. Over a loud music bed (gaps
        // less than 24 dB below the speech) that would count the bed as speech too, so the line
        // then sits halfway between the two levels.
        val threshold = max(loud - SPEECH_BELOW_LOUD_DB, (loud + quiet) / 2)
        val isSpeech = speechMask(total, threshold)
        val speechCount = isSpeech.count { it }
        val runs = runsOf(isSpeech, true)
        val hasSpeech = speechCount >= MIN_SPEECH_WINDOWS && runs.size >= 2 && loud - quiet >= SPEECH_SPREAD_DB

        val sfx = hasSoundEffects(env, boundaries)
        if (!hasSpeech) {
            // No rhythm of speech: a steady bed counts as music, anything else as no usable sound.
            val steady = active.size >= BED_SHARE * n && loud - quiet <= BED_SPREAD_DB
            return AudioStyle(false, false, null, steady, null, null, null, sfx)
        }

        val pause = medianKeptPause(isSpeech)

        // Music: a quiet but audible, steady bed in the windows between speech.
        val gapIdx = (0 until n).filter { !isSpeech[it] }
        val bed = gapIdx.map { total[it] }
        var hasMusic = false
        var level: Double? = null
        var duck: String? = null
        var depth: Double? = null
        if (bed.size >= MIN_BED_WINDOWS) {
            val audible = bed.count { it > MUSIC_FLOOR_DB }
            val audibleSorted = bed.filter { it > MUSIC_FLOOR_DB }.sorted()
            val spread = if (audibleSorted.isEmpty()) 0f else percentile(audibleSorted, 0.9) - percentile(audibleSorted, 0.1)
            if (audible >= BED_SHARE * bed.size && spread <= BED_SPREAD_DB) {
                hasMusic = true
                val speechDb = median((0 until n).filter { isSpeech[it] }.map { total[it].toDouble() })
                level = median(audibleSorted.map { it.toDouble() }) - speechDb
                // Ducking: the high band is mostly music under speech, so a drop there while
                // someone talks means the music is turned down.
                val highGap = median(gapIdx.map { env.highDb[it].toDouble() })
                val highSpeech = median((0 until n).filter { isSpeech[it] }.map { env.highDb[it].toDouble() })
                val drop = highGap - highSpeech
                if (drop >= DUCK_MIN_DB) {
                    duck = "ducked"
                    depth = min(drop, DUCK_MAX_DB)
                } else {
                    duck = "steady"
                    depth = 0.0
                }
            }
        }
        return AudioStyle(false, true, pause, hasMusic, level, duck, depth, sfx)
    }

    /** Speech windows: above [threshold], with runs shorter than [MIN_SPEECH_RUN] windows dropped. */
    internal fun speechMask(total: FloatArray, threshold: Float): BooleanArray {
        val mask = BooleanArray(total.size) { total[it] > threshold }
        for (r in runsOf(mask, true)) {
            if (r.last - r.first + 1 < MIN_SPEECH_RUN) for (i in r) mask[i] = false
        }
        return mask
    }

    /** Median Kept_Pause in seconds from a speech mask, or null when no gap is in range. */
    internal fun medianKeptPause(mask: BooleanArray): Double? {
        val runs = runsOf(mask, true)
        val gaps = (0 until runs.size - 1)
            .map { (runs[it + 1].first - runs[it].last - 1) * WINDOW_S }
            .filter { it >= MIN_PAUSE_S - 1e-9 && it <= MAX_PAUSE_S + 1e-9 }
        return if (gaps.isEmpty()) null else median(gaps)
    }

    /**
     * Short loud hits at shot boundaries: at least [SFX_MIN_HITS] boundaries (and a share of all)
     * where the loudness around the cut jumps well above its surroundings.
     */
    internal fun hasSoundEffects(env: LoudnessEnvelope, boundaries: List<Double>): Boolean {
        if (boundaries.size < SFX_MIN_HITS) return false
        var hits = 0
        for (b in boundaries) {
            val c = (b / WINDOW_S).toInt()
            val peakFrom = max(0, c - 2)
            val peakTo = min(env.size - 1, c + 5)
            val ctxFrom = max(0, c - 30)
            val ctxTo = min(env.size - 1, c + 30)
            if (peakTo <= peakFrom || ctxTo - ctxFrom < 20) continue
            var peak = -200f
            for (i in peakFrom..peakTo) peak = max(peak, env.totalDb[i])
            val ctx = (ctxFrom..ctxTo).map { env.totalDb[it].toDouble() }
            if (peak > SILENCE_DB && peak - median(ctx) >= SFX_RISE_DB) hits++
        }
        return hits >= SFX_MIN_HITS && hits >= SFX_MIN_SHARE * boundaries.size
    }

    private fun runsOf(mask: BooleanArray, value: Boolean): List<IntRange> {
        val out = ArrayList<IntRange>()
        var start = -1
        for (i in mask.indices) {
            if (mask[i] == value) {
                if (start < 0) start = i
            } else if (start >= 0) {
                out.add(start until i); start = -1
            }
        }
        if (start >= 0) out.add(start until mask.size)
        return out
    }

    private fun percentile(sorted: List<Float>, p: Double): Float =
        sorted[((sorted.size - 1) * p).toInt().coerceIn(0, sorted.size - 1)]

    private fun median(values: List<Double>): Double {
        if (values.isEmpty()) return 0.0
        val s = values.sorted()
        val m = s.size / 2
        return if (s.size % 2 == 1) s[m] else (s[m - 1] + s[m]) / 2
    }

    // -------- streaming PCM reduction --------

    /** Turns interleaved 16-bit PCM into a loudness envelope, one window at a time. */
    internal class Accumulator(private val sampleRate: Int, private val channels: Int) {
        private val windowFrames = max(1, (sampleRate * WINDOW_S).toInt())
        private val total = FloatList()
        private val high = FloatList()
        private var frames = 0
        private var sumTotal = 0.0
        private var sumHigh = 0.0
        private var prevX = 0.0
        private var prevY = 0.0
        // One-pole high-pass at about 4 kHz.
        private val alpha = run {
            val rc = 1.0 / (2 * PI * 4000.0)
            val dt = 1.0 / sampleRate
            rc / (rc + dt)
        }

        /** [count] interleaved samples of [pcm]. */
        fun add(pcm: ShortArray, count: Int) {
            var i = 0
            while (i + channels <= count) {
                var s = 0.0
                for (c in 0 until channels) s += pcm[i + c]
                val x = s / channels / 32768.0
                val y = alpha * (prevY + x - prevX)
                prevX = x; prevY = y
                sumTotal += x * x
                sumHigh += y * y
                i += channels
                if (++frames == windowFrames) flush()
            }
        }

        private fun flush() {
            total.add(toDb(sumTotal / frames))
            high.add(toDb(sumHigh / frames))
            frames = 0; sumTotal = 0.0; sumHigh = 0.0
        }

        fun finish(): LoudnessEnvelope {
            if (frames >= windowFrames / 2) flush()
            return LoudnessEnvelope(total.toArray(), high.toArray())
        }

        private fun toDb(meanSquare: Double): Float = (10 * log10(meanSquare + 1e-12)).toFloat()
    }

    private class FloatList {
        private var a = FloatArray(1024)
        private var n = 0
        fun add(v: Float) {
            if (n == a.size) a = a.copyOf(n * 2)
            a[n++] = v
        }
        fun toArray(): FloatArray = a.copyOf(n)
    }

    /** Decodes the first audio track to PCM and reduces it. Null when there is no usable audio. */
    private suspend fun decodeEnvelope(context: Context, uri: Uri, onProgress: (Double) -> Unit): LoudnessEnvelope? {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            try {
                extractor.setDataSource(context, uri, null)
            } catch (e: Exception) {
                return null
            }
            var track = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                if (f.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) { track = i; format = f; break }
            }
            if (track < 0 || format == null) return null
            extractor.selectTrack(track)
            val durationUs = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) else 0L

            val dec = try {
                MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            } catch (e: Exception) {
                return null
            }
            codec = dec
            dec.configure(format, null, null, 0)
            dec.start()

            var acc: Accumulator? = null
            var channels = format.getIntegerOrDefault(MediaFormat.KEY_CHANNEL_COUNT, 1)
            var rate = format.getIntegerOrDefault(MediaFormat.KEY_SAMPLE_RATE, 48_000)
            var floatPcm = false
            var scratch = ShortArray(0)
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var lastProgress = 0.0
            while (!outputDone) {
                coroutineContext.ensureActive()
                if (!inputDone) {
                    val ix = dec.dequeueInputBuffer(10_000)
                    if (ix >= 0) {
                        val buf = dec.getInputBuffer(ix)!!
                        val size = extractor.readSampleData(buf, 0)
                        if (size < 0) {
                            dec.queueInputBuffer(ix, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            dec.queueInputBuffer(ix, 0, size, extractor.sampleTime, 0)
                            if (durationUs > 0) {
                                val p = (extractor.sampleTime.toDouble() / durationUs).coerceIn(0.0, 1.0)
                                if (p - lastProgress >= 0.05) { lastProgress = p; onProgress(p) }
                            }
                            extractor.advance()
                        }
                    }
                }
                val ox = dec.dequeueOutputBuffer(info, 10_000)
                when {
                    ox == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val f = dec.outputFormat
                        channels = f.getIntegerOrDefault(MediaFormat.KEY_CHANNEL_COUNT, channels)
                        rate = f.getIntegerOrDefault(MediaFormat.KEY_SAMPLE_RATE, rate)
                        floatPcm = f.getIntegerOrDefault(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT) ==
                            AudioFormat.ENCODING_PCM_FLOAT
                        acc = Accumulator(rate, max(1, channels))
                    }
                    ox >= 0 -> {
                        val out = dec.getOutputBuffer(ox)
                        if (out != null && info.size > 0) {
                            if (acc == null) acc = Accumulator(rate, max(1, channels))
                            out.position(info.offset)
                            out.limit(info.offset + info.size)
                            val ordered = out.order(ByteOrder.nativeOrder())
                            val count = if (floatPcm) info.size / 4 else info.size / 2
                            if (scratch.size < count) scratch = ShortArray(count)
                            if (floatPcm) {
                                val fb = ordered.asFloatBuffer()
                                for (i in 0 until count) scratch[i] = (fb.get(i).coerceIn(-1f, 1f) * 32767f).toInt().toShort()
                            } else {
                                ordered.asShortBuffer().get(scratch, 0, count)
                            }
                            acc.add(scratch, count)
                        }
                        dec.releaseOutputBuffer(ox, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                    }
                }
            }
            onProgress(1.0)
            return acc?.finish()
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            // An undecodable audio track is treated as no usable sound (never logged with the file).
            return null
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            try { codec?.release() } catch (_: Exception) {}
            extractor.release()
        }
    }

    private fun MediaFormat.getIntegerOrDefault(key: String, default: Int): Int =
        if (containsKey(key)) getInteger(key) else default
}
