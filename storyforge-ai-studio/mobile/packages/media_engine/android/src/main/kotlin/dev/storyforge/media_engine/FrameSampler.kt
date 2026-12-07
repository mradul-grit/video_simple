package dev.storyforge.media_engine

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import kotlinx.coroutines.ensureActive
import kotlin.coroutines.coroutineContext
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * One decode pass over a reference video. Every measurer that needs pictures (shots, transitions,
 * faces, text, look) implements [FrameConsumer] and is handed each sampled frame in turn, so the
 * video is decoded once. The sampled bitmap is recycled right after the last consumer returns;
 * a consumer that needs data later must copy numbers out (see [FrameSample]), never keep the bitmap.
 */
internal fun interface FrameConsumer {
    /** [frame] is display-oriented and valid only during this call. */
    fun onFrame(timeS: Double, frame: Bitmap)
}

internal object FrameSampler {
    /** About one frame every 0.2 s. */
    const val STEP_S = 0.2

    /** Upper bound on samples so memory and time stay flat for long references. */
    const val MAX_SAMPLES = 1500

    /** Long side of the sampled frames, in pixels. */
    const val LONG_SIDE = 320

    /** How many frames [run] will hand out for a video of [durationS]. */
    fun sampleCount(durationS: Double): Int =
        if (durationS <= 0.0) 0 else max(1, (durationS / stepFor(durationS)).toInt())

    /** Seconds between samples for a video of [durationS]. */
    fun stepFor(durationS: Double): Double =
        max(STEP_S, durationS / MAX_SAMPLES)

    /** Frame size (width, height) with the long side [LONG_SIDE], for a displayed size. */
    fun sampleSize(displayWidth: Int, displayHeight: Int): Pair<Int, Int> {
        if (displayWidth <= 0 || displayHeight <= 0) return LONG_SIDE to LONG_SIDE
        val scale = LONG_SIDE.toDouble() / max(displayWidth, displayHeight)
        return max(1, (displayWidth * scale).toInt()) to max(1, (displayHeight * scale).toInt())
    }

    /**
     * Walks the video, handing each frame to every consumer. Checks for cancellation before each
     * sample. A frame that cannot be decoded is skipped; sample times travel with each frame.
     */
    suspend fun run(
        mmr: MediaMetadataRetriever,
        durationS: Double,
        width: Int,
        height: Int,
        consumers: List<FrameConsumer>,
        onProgress: (Double) -> Unit,
    ) {
        if (durationS <= 0.0) return
        val step = stepFor(durationS)
        val count = max(1, (durationS / step).toInt())
        for (i in 0 until count) {
            coroutineContext.ensureActive()
            val timeS = min((i + 0.5) * step, durationS)
            val bmp = frameAt(mmr, (timeS * 1_000_000).toLong(), width, height)
            if (bmp != null) {
                try {
                    for (c in consumers) c.onFrame(timeS, bmp)
                } finally {
                    bmp.recycle()
                }
            }
            onProgress((i + 1).toDouble() / count)
        }
    }

    /**
     * Hands the frames at the given [timesS] to [consumer] (a short, targeted re-sample, for
     * example the moments around a Shot_Boundary). Same cancellation and recycling rules as [run].
     */
    suspend fun runAt(
        mmr: MediaMetadataRetriever,
        timesS: List<Double>,
        width: Int,
        height: Int,
        consumer: FrameConsumer,
    ) {
        for (timeS in timesS) {
            coroutineContext.ensureActive()
            val bmp = frameAt(mmr, (timeS * 1_000_000).toLong(), width, height) ?: continue
            try {
                consumer.onFrame(timeS, bmp)
            } finally {
                bmp.recycle()
            }
        }
    }

    private fun frameAt(mmr: MediaMetadataRetriever, timeUs: Long, width: Int, height: Int): Bitmap? = try {
        if (Build.VERSION.SDK_INT >= 27) {
            mmr.getScaledFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST, width, height)
        } else {
            val full = mmr.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST)
            if (full == null) {
                null
            } else {
                val small = Bitmap.createScaledBitmap(full, width, height, true)
                if (small !== full) full.recycle()
                small
            }
        }
    } catch (e: Exception) {
        null
    }
}

/**
 * The numbers kept from one sampled frame (about 1.2 KB), so later measurers can look back
 * and forward across samples after the bitmap is gone.
 */
internal class FrameSample(
    val timeS: Double,
    /** 16 bins each for red, green, blue; each channel sums to 1. */
    val hist: FloatArray,
    /** [THUMB] x [THUMB] grey picture, row by row, 0..255. */
    val thumb: ByteArray,
    val meanLuma: Float,
    val meanR: Float,
    val meanG: Float,
    val meanB: Float,
    /** Fractions (0..1) of the frame covered by uniform near-black or near-white bars. */
    val barTop: Float,
    val barBottom: Float,
    val barLeft: Float,
    val barRight: Float,
) {
    fun thumbAt(x: Int, y: Int): Int = thumb[y * THUMB + x].toInt() and 0xFF

    companion object {
        const val THUMB = 32
        const val BINS = 16

        fun from(timeS: Double, bmp: Bitmap, scratch: IntArray? = null): FrameSample {
            val w = bmp.width
            val h = bmp.height
            val px = if (scratch != null && scratch.size >= w * h) scratch else IntArray(w * h)
            bmp.getPixels(px, 0, w, 0, 0, w, h)

            val hist = FloatArray(BINS * 3)
            val cellSum = LongArray(THUMB * THUMB)
            val cellCount = IntArray(THUMB * THUMB)
            var sumR = 0L
            var sumG = 0L
            var sumB = 0L
            val luma = IntArray(w * h)
            for (y in 0 until h) {
                val cy = min(THUMB - 1, y * THUMB / h)
                for (x in 0 until w) {
                    val p = px[y * w + x]
                    val r = (p shr 16) and 0xFF
                    val g = (p shr 8) and 0xFF
                    val b = p and 0xFF
                    val l = (299 * r + 587 * g + 114 * b) / 1000
                    luma[y * w + x] = l
                    hist[r shr 4] += 1f
                    hist[BINS + (g shr 4)] += 1f
                    hist[2 * BINS + (b shr 4)] += 1f
                    sumR += r
                    sumG += g
                    sumB += b
                    val c = cy * THUMB + min(THUMB - 1, x * THUMB / w)
                    cellSum[c] += l.toLong()
                    cellCount[c]++
                }
            }
            val n = (w * h).toFloat()
            for (i in hist.indices) hist[i] /= n
            val thumb = ByteArray(THUMB * THUMB)
            var lumaSum = 0L
            for (i in thumb.indices) {
                val v = if (cellCount[i] > 0) (cellSum[i] / cellCount[i]).toInt() else 0
                thumb[i] = v.toByte()
                lumaSum += cellSum[i]
            }
            return FrameSample(
                timeS = timeS,
                hist = hist,
                thumb = thumb,
                meanLuma = lumaSum.toFloat() / n,
                meanR = sumR / n,
                meanG = sumG / n,
                meanB = sumB / n,
                barTop = barFraction(luma, w, h, fromStart = true, rows = true),
                barBottom = barFraction(luma, w, h, fromStart = false, rows = true),
                barLeft = barFraction(luma, w, h, fromStart = true, rows = false),
                barRight = barFraction(luma, w, h, fromStart = false, rows = false),
            )
        }

        /**
         * Share of the frame's height (rows) or width (columns) taken by uniform near-black or
         * near-white lines counted inward from one edge. A frame that is mostly one flat colour
         * (a fade) reports 0 so it is not mistaken for bars.
         */
        private fun barFraction(luma: IntArray, w: Int, h: Int, fromStart: Boolean, rows: Boolean): Float {
            val lines = if (rows) h else w
            val len = if (rows) w else h
            var count = 0
            while (count < lines) {
                val line = if (fromStart) count else lines - 1 - count
                var lo = 255
                var hi = 0
                var sum = 0L
                for (k in 0 until len) {
                    val v = if (rows) luma[line * w + k] else luma[k * w + line]
                    if (v < lo) lo = v
                    if (v > hi) hi = v
                    sum += v
                }
                val mean = sum / len
                val flat = hi - lo <= 12 && (mean <= 28 || mean >= 227)
                if (!flat) break
                count++
            }
            val frac = count.toFloat() / lines
            return if (frac > 0.45f) 0f else frac
        }

        /** Mean absolute difference of two colour histograms, 0 (same) to 1 (disjoint). */
        fun histDistance(a: FrameSample, b: FrameSample): Float {
            var s = 0f
            for (i in a.hist.indices) s += abs(a.hist[i] - b.hist[i])
            return s / 6f
        }
    }
}
