package dev.storyforge.media_engine

import android.graphics.Bitmap
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** What a shot shows: the speaker, a picture or footage without the speaker, or too short to tell. */
internal enum class ShotRole { SPEAKER, PICTURE, UNKNOWN }

/** One shot between Shot_Boundaries. [firstIdx]..[lastIdx] are the samples that belong to it alone (none from a boundary's change). */
internal class Shot(
    val startS: Double,
    val endS: Double,
    val firstIdx: Int,
    val lastIdx: Int,
    val role: ShotRole,
) {
    val lengthS: Double get() = endS - startS
}

/** A card: a picture laid over the speaker, who stays visible. */
internal class CardSpan(val startS: Double, val endS: Double)

internal class PictureResult(
    /** Pictures (full-screen shots and cards) per minute of video. */
    val ratePerMin: Double,
    val medianOnScreenS: Double?,
    /** full | card, the more frequent one (full on a tie); null when there is no picture. */
    val layout: String?,
    /** Footage without the speaker that moves (not a still picture); cannot be matched. */
    val hasMovingFootage: Boolean,
)

/** Brightness, contrast, saturation and warmth as defined for Look_Measures. */
internal class LookMeasures(
    val brightness: Double,
    val contrast: Double,
    val saturation: Double,
    val warmth: Double,
)

/** Per-frame colour numbers kept by [LookMeter] (after SDR conversion for HDR sources). All 0..1 except [warmth] (-1..1). */
internal class LookSample(
    val meanLuma: Float,
    val lumaStd: Float,
    val meanSat: Float,
    val warmth: Float,
)

/**
 * Takes the colour numbers of every sampled frame on the shared frame pass ([FrameConsumer]),
 * so no frame is decoded twice. Samples line up one for one with [ShotDetector.samples] because
 * both consumers see the same frames. With [hdrLut] (from [HdrToSdr]) each channel is converted
 * to SDR first. Only numbers are kept.
 */
internal class LookMeter(private val hdrLut: IntArray?) : FrameConsumer {
    private val kept = ArrayList<LookSample>()
    private var scratch: IntArray? = null

    val samples: List<LookSample> get() = kept

    override fun onFrame(timeS: Double, frame: Bitmap) {
        val n = frame.width * frame.height
        val px = scratch?.takeIf { it.size >= n } ?: IntArray(n).also { scratch = it }
        frame.getPixels(px, 0, frame.width, 0, 0, frame.width, frame.height)
        kept += measure(px, n, hdrLut)
    }

    companion object {
        /** Colour numbers of the first [count] ARGB pixels. Pure; used by the tests. */
        fun measure(px: IntArray, count: Int, lut: IntArray?): LookSample {
            if (count <= 0) return LookSample(0f, 0f, 0f, 0f)
            var sumL = 0.0
            var sumL2 = 0.0
            var sumS = 0.0
            var sumRB = 0.0
            for (i in 0 until count) {
                val p = px[i]
                var r = (p shr 16) and 0xFF
                var g = (p shr 8) and 0xFF
                var b = p and 0xFF
                if (lut != null) {
                    r = lut[r]
                    g = lut[g]
                    b = lut[b]
                }
                val l = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
                sumL += l
                sumL2 += l * l
                val hi = max(r, max(g, b))
                val lo = min(r, min(g, b))
                if (hi > 0) sumS += (hi - lo).toDouble() / hi
                sumRB += (r - b) / 255.0
            }
            val mean = sumL / count
            val variance = max(0.0, sumL2 / count - mean * mean)
            return LookSample(mean.toFloat(), sqrt(variance).toFloat(), (sumS / count).toFloat(), (sumRB / count).toFloat())
        }

        /**
         * Look_Measures over the samples in [useIdx] (indices into [samples]): brightness is the
         * mean of the frame means; contrast is the standard deviation of luma over all those
         * pixels (the pooled value, so it includes the spread between frames); saturation and
         * warmth are means. Null when no sample qualifies.
         */
        fun aggregate(samples: List<LookSample>, useIdx: List<Int>): LookMeasures? {
            val used = useIdx.filter { it in samples.indices }.map { samples[it] }
            if (used.isEmpty()) return null
            val brightness = used.sumOf { it.meanLuma.toDouble() } / used.size
            val pooled = used.sumOf {
                val d = it.meanLuma - brightness
                it.lumaStd.toDouble() * it.lumaStd + d * d
            } / used.size
            return LookMeasures(
                brightness = brightness,
                contrast = sqrt(pooled),
                saturation = used.sumOf { it.meanSat.toDouble() } / used.size,
                warmth = used.sumOf { it.warmth.toDouble() } / used.size,
            )
        }
    }
}

/**
 * Pictures and Speaker_Shots from numbers the shared pass already produced: the Shot_Boundaries
 * and thumbnails ([ShotDetector]) and the largest-face observations ([FaceMeter]). A shot with a
 * face observation inside it is a Speaker_Shot; a shot with none, long enough for the face
 * detector to have looked, is a full-screen picture or footage without the speaker; a card is a
 * picture over a Speaker_Shot, found as a compact block of the thumbnail that changes at once,
 * stays, and changes back while the speaker is still found in the shot.
 */
internal object PictureMeter {
    /** Face detection looks about every 0.4 s at the least; a faceless shot needs at least this many such looks. */
    const val MIN_LOOKS = 2

    /** Never call a shot shorter than this a picture. */
    const val MIN_PICTURE_SHOT_S = 1.0

    /** A grey step this large in a 32x32 thumbnail cell counts as changed. */
    private const val CELL_CHANGE = 40

    /** A card covers 10% to 60% of the frame, as a roughly rectangular block. */
    private const val CARD_MIN_AREA = 0.10
    private const val CARD_MAX_AREA = 0.60
    private const val CARD_MIN_FILL = 0.6
    private const val CARD_MATCH_IOU = 0.5
    const val CARD_MIN_S = 0.8
    const val CARD_MAX_S = 12.0

    /** Footage without the speaker whose thumbnail changes by at least this (grey levels, median step) is moving. */
    const val MOVING_STEP = 5.0

    /**
     * Splits the video into shots. [boundaries] are ascending. [detectionIntervalS] is the time
     * between face-detector looks (stride x sample step).
     */
    fun shots(
        boundaries: List<ShotBoundary>,
        sampleTimes: List<Double>,
        durationS: Double,
        faces: List<FaceObservation>,
        detectionIntervalS: Double,
    ): List<Shot> {
        if (sampleTimes.isEmpty()) return emptyList()
        val minLength = max(MIN_PICTURE_SHOT_S, MIN_LOOKS * detectionIntervalS)
        val out = ArrayList<Shot>()
        for (k in 0..boundaries.size) {
            val startS = if (k == 0) 0.0 else boundaries[k - 1].timeS
            val endS = if (k == boundaries.size) durationS else boundaries[k].timeS
            val first = if (k == 0) 0 else boundaries[k - 1].endIdx
            val last = if (k == boundaries.size) sampleTimes.size - 1 else boundaries[k].startIdx
            val speaker = faces.any { it.timeS >= startS && (it.timeS < endS || (k == boundaries.size && it.timeS <= endS)) }
            val role = when {
                speaker -> ShotRole.SPEAKER
                // With no face anywhere there is no speaker to tell pictures from, so nothing is called a picture.
                faces.isNotEmpty() && endS - startS >= minLength -> ShotRole.PICTURE
                else -> ShotRole.UNKNOWN
            }
            out += Shot(startS, endS, first, last, role)
        }
        return out
    }

    /** Sample indices to take the Look_Measures from: speaker shots (all steady shots when no speaker was found). */
    fun lookIndices(shots: List<Shot>, sampleCount: Int): List<Int> {
        fun idx(s: Shot) = (s.firstIdx..min(s.lastIdx, sampleCount - 1)).toList()
        val speaker = shots.filter { it.role == ShotRole.SPEAKER }.flatMap { idx(it) }
        return speaker.ifEmpty { shots.flatMap { idx(it) } }
    }

    fun pictures(shots: List<Shot>, samples: List<FrameSample>, durationS: Double): PictureResult {
        val full = shots.filter { it.role == ShotRole.PICTURE }
        val cards = shots.filter { it.role == ShotRole.SPEAKER }.flatMap { cardsIn(it, samples) }
        val durations = full.map { it.lengthS } + cards.map { it.endS - it.startS }
        val count = durations.size
        return PictureResult(
            ratePerMin = if (durationS > 0.0) count / (durationS / 60.0) else 0.0,
            medianOnScreenS = if (count == 0) null else median(durations),
            layout = if (count == 0) null else if (cards.size > full.size) "card" else "full",
            hasMovingFootage = full.any { isMoving(it, samples) },
        )
    }

    /** Moving footage: the thumbnail keeps changing from sample to sample (a still picture stays almost put). */
    internal fun isMoving(shot: Shot, samples: List<FrameSample>): Boolean {
        val last = min(shot.lastIdx, samples.size - 1)
        if (last - shot.firstIdx < 2) return false
        val steps = (shot.firstIdx + 1..last).map { thumbDiff(samples[it - 1], samples[it]) }
        return median(steps) >= MOVING_STEP
    }

    internal fun cardsIn(shot: Shot, samples: List<FrameSample>): List<CardSpan> {
        val last = min(shot.lastIdx, samples.size - 1)
        val found = ArrayList<CardSpan>()
        var i = shot.firstIdx + 1
        while (i <= last) {
            val on = changedBlock(samples[i - 1], samples[i])
            if (on == null) {
                i++
                continue
            }
            var j = i + 1
            var matched = -1
            while (j <= last && samples[j].timeS - samples[i].timeS <= CARD_MAX_S) {
                val off = changedBlock(samples[j - 1], samples[j])
                if (off != null && iou(on, off) >= CARD_MATCH_IOU) {
                    matched = j
                    break
                }
                j++
            }
            if (matched < 0) {
                i++
                continue
            }
            val start = (samples[i - 1].timeS + samples[i].timeS) / 2.0
            val end = (samples[matched - 1].timeS + samples[matched].timeS) / 2.0
            if (end - start >= CARD_MIN_S) found += CardSpan(start, end)
            i = matched + 1
        }
        return found
    }

    private class Box(val x0: Int, val y0: Int, val x1: Int, val y1: Int) {
        val area: Int get() = (x1 - x0 + 1) * (y1 - y0 + 1)
    }

    /** The compact block of thumbnail cells that changed between two samples, or null when the change is not card-shaped. */
    private fun changedBlock(a: FrameSample, b: FrameSample): Box? {
        val t = FrameSample.THUMB
        var x0 = t
        var y0 = t
        var x1 = -1
        var y1 = -1
        var changed = 0
        for (y in 0 until t) {
            for (x in 0 until t) {
                if (abs(a.thumbAt(x, y) - b.thumbAt(x, y)) >= CELL_CHANGE) {
                    changed++
                    x0 = min(x0, x)
                    y0 = min(y0, y)
                    x1 = max(x1, x)
                    y1 = max(y1, y)
                }
            }
        }
        val share = changed.toDouble() / (t * t)
        if (share < CARD_MIN_AREA || share > CARD_MAX_AREA) return null
        val box = Box(x0, y0, x1, y1)
        if (changed.toDouble() / box.area < CARD_MIN_FILL) return null
        if (box.area.toDouble() / (t * t) > CARD_MAX_AREA + 0.1) return null
        return box
    }

    private fun iou(a: Box, b: Box): Double {
        val w = min(a.x1, b.x1) - max(a.x0, b.x0) + 1
        val h = min(a.y1, b.y1) - max(a.y0, b.y0) + 1
        if (w <= 0 || h <= 0) return 0.0
        val inter = (w * h).toDouble()
        return inter / (a.area + b.area - inter)
    }

    /** Mean absolute grey difference between two thumbnails. */
    private fun thumbDiff(a: FrameSample, b: FrameSample): Double {
        var sum = 0L
        for (i in a.thumb.indices) sum += abs((a.thumb[i].toInt() and 0xFF) - (b.thumb[i].toInt() and 0xFF))
        return sum.toDouble() / a.thumb.size
    }

    private fun median(v: List<Double>): Double {
        val s = v.sorted()
        return if (s.size % 2 == 1) s[s.size / 2] else (s[s.size / 2 - 1] + s[s.size / 2]) / 2.0
    }
}
