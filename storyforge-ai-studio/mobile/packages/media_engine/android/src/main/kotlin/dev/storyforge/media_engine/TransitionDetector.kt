package dev.storyforge.media_engine

import android.media.MediaMetadataRetriever
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** What one Shot_Boundary turned out to be. [durationS] is null for a hard cut. */
internal class Classification(
    val kind: String,
    val durationS: Double?,
    /** Better time of the boundary when the window is dense; null to keep the detector's time. */
    val centreS: Double? = null,
)

/**
 * Tells a hard cut from the five transition kinds (cross dissolve, fade through black or white,
 * flash, zoom, slide or push) for each Shot_Boundary. The pictures come from [ShotDetector]'s
 * shared sample list, so the reference is not decoded again for the first look.
 *
 * The shared samples are 0.2 s apart, which cannot tell a 0.1 s dissolve from a cut. So each
 * boundary also gets a short, dense re-sample of just the moments around it (see [run]). Cost:
 * at most [DENSE_BUDGET] extra 160 px frames for the whole video (each window is about 13 frames
 * for a hard cut and at most [MAX_WINDOW_FRAMES]); boundaries past the budget are judged from
 * the shared 0.2 s samples. Everything below `run` is a pure function of [FrameSample]s.
 */
internal object TransitionDetector {
    const val KIND_HARD = "hard_cut"
    const val KIND_DISSOLVE = "cross_dissolve"
    const val KIND_FADE = "fade_colour"
    const val KIND_ZOOM = "zoom"
    const val KIND_SLIDE = "slide_push"
    const val KIND_FLASH = "flash"
    const val KIND_OTHER = "other"

    /** Spacing of the dense re-sample (25 frames a second). */
    const val DENSE_STEP_S = 0.04

    /**
     * Extra look before and after the coarse samples that bracket a boundary. A 0.5 s transition
     * whose middle falls between two samples 0.2 s apart sticks out up to 0.15 s past each of
     * them, so the margin has to be wider than that for the window's ends to be the clean before
     * and after pictures (with 0.15 s the ends were mid-transition and durations read ~0.2 s).
     */
    const val DENSE_MARGIN_S = 0.35

    const val MAX_WINDOW_FRAMES = 24

    /** Upper bound on extra frames decoded for the whole video. */
    const val DENSE_BUDGET = 600

    /** Dense frames are half the size of the shared samples (long side 160 px). */
    private const val DENSE_LONG_SIDE = 160

    // Classification thresholds (grey levels are 0..255, histogram distances 0..1).
    private const val MIN_TRANSITION_S = 0.10
    /** Grey-thumb RMS below which the before and after pictures count as the same. */
    private const val SAME_PICTURE = 8f
    /** A hard cut's one step carries at least this share of the whole change... */
    private const val DOMINANT_STEP = 0.60f
    /** ...and every other step is at most this share of it. */
    private const val LONE_STEP = 0.35f
    private const val MID_SHARE = 0.15f
    private const val MID_MIN = 6f
    private const val MOTION_MARGIN = 2f
    private const val FLASH_PEAK = 200f
    private const val FLASH_RISE = 45f
    private const val FLASH_MAX_S = 0.25
    private const val COLOUR_DARK = 40f
    private const val COLOUR_LIGHT = 215f
    private const val COLOUR_GAP = 40f
    private const val COLOUR_FLAT_STD = 30f
    private const val FADE_FIT_RMS = 10f
    private const val DISSOLVE_FIT_RMS = 9f
    private const val DISSOLVE_FIT_SHARE = 0.5f
    private const val MIN_PICTURE_GAP = 20f
    private const val SLIDE_FIT_RMS = 12f
    /** A slide model also fits when it explains the frame this much better than either picture. */
    private const val SLIDE_BEATS_PLAIN = 0.35f
    private const val ZOOM_FIT_SAD = 10f
    /** Above [ZOOM_FIT_SAD] a zoom fit still counts when it is below this... */
    private const val ZOOM_FIT_MAX = 30f
    /** ...and explains the frame at least this much better than either unscaled picture. */
    private const val ZOOM_BEATS_PLAIN = 0.6f
    /** Least alpha range a dissolve's frames must cover to estimate its length from the slope. */
    private const val SLOPE_MIN_RANGE = 0.3f
    private const val MATCH_SHARE = 0.7
    private const val MAX_FRAMES_TESTED = 8
    private val ZOOM_SCALES = FloatArray(19) { 1.05f + 0.05f * it } // 1.05 .. 1.95

    /**
     * Re-samples the moments around each boundary, then classifies every boundary. Returns one
     * [TransitionMeasurement] per boundary. Nothing about the video is logged.
     */
    suspend fun run(
        mmr: MediaMetadataRetriever,
        boundaries: List<ShotBoundary>,
        samples: List<FrameSample>,
        durationS: Double,
        displayWidth: Int,
        displayHeight: Int,
        onProgress: (Double) -> Unit,
    ): List<TransitionMeasurement> {
        val (w, h) = denseSize(displayWidth, displayHeight)
        val dense = HashMap<Int, List<FrameSample>>()
        var used = 0
        for ((i, b) in boundaries.withIndex()) {
            val times = denseTimes(samples[b.startIdx].timeS, samples[b.endIdx].timeS, durationS)
            if (used + times.size > DENSE_BUDGET) break
            val got = ArrayList<FrameSample>(times.size)
            var scratch: IntArray? = null
            FrameSampler.runAt(mmr, times, w, h) { t, bmp ->
                val buf = scratch?.takeIf { it.size >= bmp.width * bmp.height }
                    ?: IntArray(bmp.width * bmp.height).also { scratch = it }
                got += FrameSample.from(t, bmp, buf)
            }
            used += times.size
            // A window with holes (frames that did not decode) is not trusted; use coarse samples.
            if (got.size == times.size) dense[i] = got
            onProgress((i + 1).toDouble() / boundaries.size)
        }
        onProgress(1.0)
        return classifyBoundaries(boundaries, samples, dense)
    }

    internal fun denseSize(displayWidth: Int, displayHeight: Int): Pair<Int, Int> {
        if (displayWidth <= 0 || displayHeight <= 0) return DENSE_LONG_SIDE to DENSE_LONG_SIDE
        val scale = DENSE_LONG_SIDE.toDouble() / max(displayWidth, displayHeight)
        return max(1, (displayWidth * scale).toInt()) to max(1, (displayHeight * scale).toInt())
    }

    /**
     * Times to re-sample around a boundary whose change lies between the shared samples at
     * [startS] and [endS]: the span plus [DENSE_MARGIN_S] each side, every [DENSE_STEP_S]
     * (wider steps when the span would need more than [MAX_WINDOW_FRAMES] frames).
     */
    internal fun denseTimes(startS: Double, endS: Double, durationS: Double): List<Double> {
        val t0 = max(0.0, startS - DENSE_MARGIN_S)
        val t1 = min(durationS, endS + DENSE_MARGIN_S)
        if (t1 <= t0) return listOf(t0)
        val n = min(MAX_WINDOW_FRAMES, ((t1 - t0) / DENSE_STEP_S).toInt() + 1).coerceAtLeast(3)
        val step = (t1 - t0) / (n - 1)
        return List(n) { t0 + it * step }
    }

    /**
     * Classifies each boundary from its dense window when [dense] has one (keyed by boundary
     * index), otherwise from the shared samples around it.
     */
    internal fun classifyBoundaries(
        boundaries: List<ShotBoundary>,
        samples: List<FrameSample>,
        dense: Map<Int, List<FrameSample>>,
    ): List<TransitionMeasurement> = boundaries.mapIndexed { i, b ->
        val window = dense[i] ?: samples.subList(
            max(0, b.startIdx - 1),
            min(samples.size, b.endIdx + 2),
        )
        val c = classify(window)
        TransitionMeasurement(
            boundaryTimeS = if (dense[i] != null) c.centreS ?: b.timeS else b.timeS,
            kind = c.kind,
            durationS = c.durationS,
        )
    }

    /** One "transition" entry per boundary that fits none of the five kinds. */
    internal fun notMatchedKinds(transitions: List<TransitionMeasurement>): List<String> =
        transitions.filter { it.kind == KIND_OTHER }.map { "transition" }

    /**
     * Classifies the change inside [w], a time-ordered window whose first and last frames are
     * the picture before and after the boundary.
     */
    internal fun classify(w: List<FrameSample>): Classification {
        val hard = Classification(KIND_HARD, null)
        val n = w.size
        if (n < 3) return hard
        val a = w.first()
        val b = w.last()
        val total = thumbRms(a.thumb, b.thumb)

        // Frame-to-frame steps. A hard cut is one step that carries most of the change while
        // every other step is small (ordinary motion inside a shot).
        val steps = FloatArray(n)
        var maxAt = 1
        for (i in 1 until n) {
            steps[i] = thumbRms(w[i - 1].thumb, w[i].thumb)
            if (steps[i] > steps[maxAt]) maxAt = i
        }
        var second = 0f
        for (i in 1 until n) if (i != maxAt) second = max(second, steps[i])
        val cutAt = (w[maxAt - 1].timeS + w[maxAt].timeS) / 2.0
        val motion = max(steps[1], steps[n - 1])

        // Frames that look like neither the before picture nor the after picture.
        val e = maxOf(MID_MIN, MID_SHARE * total, MOTION_MARGIN * motion)
        var first = -1
        var last = -1
        for (i in 1 until n - 1) {
            if (thumbRms(w[i].thumb, a.thumb) > e && thumbRms(w[i].thumb, b.thumb) > e) {
                if (first < 0) first = i
                last = i
            }
        }
        val stepS = (b.timeS - a.timeS) / (n - 1)
        val dense = stepS <= 0.1
        val cut = Classification(KIND_HARD, null, if (dense) cutAt else null)
        // Checked before the in-between frames, so motion inside the shots cannot fake a ramp.
        val oneJump = steps[maxAt] >= DOMINANT_STEP * total && second <= LONE_STEP * steps[maxAt]
        if (total < SAME_PICTURE || first < 0) return cut
        val mids = (first..last).toList()
        val m = mids.size
        val spanS = w[last + 1].timeS - w[first - 1].timeS
        val centreS = (w[last + 1].timeS + w[first - 1].timeS) / 2.0
        // Flash: a short burst of near-white well above both neighbouring pictures. Checked before
        // the one-jump test: the jump up to white is a single big step, like a cut's.
        val lumaRef = max(a.meanLuma, b.meanLuma)
        val peak = mids.maxOf { w[it].meanLuma }
        if (peak >= FLASH_PEAK && peak >= lumaRef + FLASH_RISE && m * stepS <= FLASH_MAX_S) {
            return Classification(KIND_FLASH, m * stepS, centreS)
        }
        if (oneJump) {
            // A zoom transition also swaps pictures in one jump, but the frames on either side
            // of the jump are the pictures scaled up. Anything else with one jump is a cut.
            val zoom = spanS >= MIN_TRANSITION_S && isZoom(w, a, b, evenly(mids, MAX_FRAMES_TESTED))
            return if (zoom) Classification(KIND_ZOOM, spanS, centreS) else cut
        }

        if (spanS < MIN_TRANSITION_S) return cut

        val tested = evenly(mids, MAX_FRAMES_TESTED)
        val gap = thumbRms(a.thumb, b.thumb)

        fadeThroughColour(w, a, b, mids)?.let { return Classification(KIND_FADE, spanS, centreS) }
        if (gap >= MIN_PICTURE_GAP) {
            if (isDissolve(w, a, b, mids, gap)) {
                val len = dissolveLength(w, a, b, stepS) ?: spanS
                return Classification(KIND_DISSOLVE, len, centreS)
            }
            if (isSlidePush(w, a, b, tested)) return Classification(KIND_SLIDE, spanS, centreS)
        }
        if (isZoom(w, a, b, tested)) return Classification(KIND_ZOOM, spanS, centreS)
        return Classification(KIND_OTHER, spanS, if (dense) centreS else null)
    }

    // ---- fade through black or white -------------------------------------------------------

    /** Returns the flat colour frame's index when the window fades through black or white. */
    private fun fadeThroughColour(w: List<FrameSample>, a: FrameSample, b: FrameSample, mids: List<Int>): Int? {
        val darkest = mids.minBy { w[it].meanLuma }
        val lightest = mids.maxBy { w[it].meanLuma }
        val c = when {
            w[darkest].meanLuma <= COLOUR_DARK -> darkest
            w[lightest].meanLuma >= COLOUR_LIGHT -> lightest
            else -> return null
        }
        val cf = w[c]
        if (thumbStd(cf.thumb) > COLOUR_FLAT_STD) return null
        if (abs(cf.meanLuma - a.meanLuma) < COLOUR_GAP || abs(cf.meanLuma - b.meanLuma) < COLOUR_GAP) return null
        var prev = -1f
        for (i in mids) {
            if (i == c) continue
            val before = i < c
            val fit = if (before) blendFit(w[i].thumb, a.thumb, cf.thumb) else blendFit(w[i].thumb, cf.thumb, b.thumb)
            if (fit.second > FADE_FIT_RMS) return null
            if (before) {
                if (fit.first < prev - 0.1f) return null
                prev = fit.first
            }
        }
        return c
    }

    // ---- cross dissolve --------------------------------------------------------------------

    private fun isDissolve(w: List<FrameSample>, a: FrameSample, b: FrameSample, mids: List<Int>, gap: Float): Boolean {
        var prev = -1f
        var firstAlpha = 0f
        var lastAlpha = 0f
        for ((k, i) in mids.withIndex()) {
            val (alpha, rms) = blendFit(w[i].thumb, a.thumb, b.thumb)
            if (rms > DISSOLVE_FIT_RMS || rms > DISSOLVE_FIT_SHARE * gap) return false
            if (alpha < prev - 0.08f) return false
            if (alpha < 0.02f || alpha > 0.98f) return false
            prev = alpha
            if (k == 0) firstAlpha = alpha
            lastAlpha = alpha
        }
        return mids.size == 1 || lastAlpha - firstAlpha >= 0.1f
    }

    /**
     * Length of a dissolve from how fast its mix moves: a straight-line fit of the blend alpha
     * against time over the frames that are clearly a mix (alpha 0.1..0.9), and 1 / slope. The
     * in-between test above misses the first and last stretch of a dissolve (those frames are
     * still close to one picture), so its span alone reads short. Null when too few frames fit.
     */
    internal fun dissolveLength(w: List<FrameSample>, a: FrameSample, b: FrameSample, stepS: Double): Double? {
        val ts = ArrayList<Double>()
        val al = ArrayList<Double>()
        for (f in w) {
            val alpha = blendFit(f.thumb, a.thumb, b.thumb).first
            if (alpha in 0.1f..0.9f) {
                ts += f.timeS
                al += alpha.toDouble()
            }
        }
        if (ts.size < 3 || al.max() - al.min() < SLOPE_MIN_RANGE) return null
        val mt = ts.average()
        val ma = al.average()
        var num = 0.0
        var den = 0.0
        for (i in ts.indices) {
            num += (ts[i] - mt) * (al[i] - ma)
            den += (ts[i] - mt) * (ts[i] - mt)
        }
        if (den <= 0.0 || num <= 0.0) return null
        val len = 1.0 / (num / den)
        val windowS = w.last().timeS - w.first().timeS
        return len.coerceIn(max(MIN_TRANSITION_S, stepS), windowS)
    }
    // ---- slide and push --------------------------------------------------------------------

    /**
     * New picture enters from one side. Models: push (old slides out as new slides in), slide
     * over (new slides over a still old picture) and reveal (old slides away off a still new
     * picture), in four directions. The edge between old and new has to move steadily.
     */
    private fun isSlidePush(w: List<FrameSample>, a: FrameSample, b: FrameSample, tested: List<Int>): Boolean {
        val t = FrameSample.THUMB
        for (sense in 0 until 4) {
            for (variant in 0 until 3) {
                var fitted = 0
                var lastD = -1
                var firstD = -1
                var ok = true
                for (i in tested) {
                    val plain = min(thumbRms(w[i].thumb, a.thumb), thumbRms(w[i].thumb, b.thumb))
                    var bestD = -1
                    var best = Float.MAX_VALUE
                    for (d in 1 until t) {
                        val r = pushRms(w[i].thumb, a.thumb, b.thumb, sense, variant, d)
                        if (r < best) {
                            best = r
                            bestD = d
                        }
                    }
                    // Whole-cell edges cannot sit between cells, so a frame whose edge is mid-cell
                    // fits less tightly; accept a fit that clearly beats both plain pictures.
                    if (best <= SLIDE_FIT_RMS || best <= SLIDE_BEATS_PLAIN * plain) {
                        if (bestD < lastD - 2) {
                            ok = false
                            break
                        }
                        if (firstD < 0) firstD = bestD
                        lastD = max(lastD, bestD)
                        fitted++
                    }
                }
                if (!ok || fitted < max(1, Math.ceil(tested.size * MATCH_SHARE).toInt())) continue
                if (fitted >= 2 && lastD - firstD < 4) continue
                return true
            }
        }
        return false
    }

    /**
     * RMS difference between [x] and a slide model with [d] cells (of 32) of new picture showing.
     * [sense] picks the direction the new picture enters from; [variant] 0 push, 1 slide over,
     * 2 reveal.
     */
    internal fun pushRms(x: ByteArray, a: ByteArray, b: ByteArray, sense: Int, variant: Int, d: Int): Float {
        val t = FrameSample.THUMB
        val edge = t - d
        var sum = 0L
        for (v in 0 until t) {
            for (u in 0 until t) {
                val expect = if (u < edge) {
                    if (variant == 1) at(a, sense, u, v) else at(a, sense, u + d, v)
                } else {
                    if (variant == 2) at(b, sense, u, v) else at(b, sense, u - edge, v)
                }
                val diff = at(x, sense, u, v) - expect
                sum += diff * diff
            }
        }
        return sqrt(sum.toFloat() / (t * t))
    }

    /** Reads a thumb with the motion axis as [u]: sense 0 right-to-left, 1 left-to-right, 2 bottom-up, 3 top-down. */
    private fun at(f: ByteArray, sense: Int, u: Int, v: Int): Int {
        val t = FrameSample.THUMB
        val idx = when (sense) {
            0 -> v * t + u
            1 -> v * t + (t - 1 - u)
            2 -> u * t + v
            else -> (t - 1 - u) * t + v
        }
        return f[idx].toInt() and 0xFF
    }

    // ---- zoom ------------------------------------------------------------------------------

    /**
     * Zoom transition: in the in-between frames, one of the two pictures shows scaled up about the
     * centre (the old one growing, or the new one settling down from large), and that explains
     * the frame clearly better than the unscaled pictures do. The scale has to move steadily.
     */
    private fun isZoom(w: List<FrameSample>, a: FrameSample, b: FrameSample, tested: List<Int>): Boolean {
        var matched = 0
        var lastOldScale = 1f
        var lastNewScale = Float.MAX_VALUE
        for (i in tested) {
            val x = w[i].thumb
            val plain = min(thumbRms(x, a.thumb), thumbRms(x, b.thumb))
            var best = Float.MAX_VALUE
            var bestScale = 1f
            var fromOld = true
            for (s in ZOOM_SCALES) {
                val ra = zoomRms(x, a.thumb, s)
                if (ra < best) {
                    best = ra
                    bestScale = s
                    fromOld = true
                }
                val rb = zoomRms(x, b.thumb, s)
                if (rb < best) {
                    best = rb
                    bestScale = s
                    fromOld = false
                }
            }
            if (best > ZOOM_FIT_MAX || (best > ZOOM_FIT_SAD && best > ZOOM_BEATS_PLAIN * plain)) continue
            if (fromOld) {
                if (bestScale < lastOldScale - 0.15f) return false
                lastOldScale = max(lastOldScale, bestScale)
            } else {
                if (bestScale > lastNewScale + 0.15f) return false
                lastNewScale = min(lastNewScale, bestScale)
            }
            matched++
        }
        return matched >= max(1, Math.ceil(tested.size * MATCH_SHARE).toInt())
    }

    /** RMS difference between [x] and [p] enlarged by [scale] about the centre. */
    internal fun zoomRms(x: ByteArray, p: ByteArray, scale: Float): Float {
        val t = FrameSample.THUMB
        val c = (t - 1) / 2f
        var sumF = 0.0
        for (y in 0 until t) {
            val fy = (c + (y - c) / scale).coerceIn(0f, (t - 1).toFloat())
            val y0 = fy.toInt().coerceAtMost(t - 2)
            val wy = fy - y0
            for (xx in 0 until t) {
                val fx = (c + (xx - c) / scale).coerceIn(0f, (t - 1).toFloat())
                val x0 = fx.toInt().coerceAtMost(t - 2)
                val wx = fx - x0
                fun g(yy: Int, xq: Int) = (p[yy * t + xq].toInt() and 0xFF).toFloat()
                val v = (1 - wy) * ((1 - wx) * g(y0, x0) + wx * g(y0, x0 + 1)) +
                    wy * ((1 - wx) * g(y0 + 1, x0) + wx * g(y0 + 1, x0 + 1))
                val diff = (x[y * t + xx].toInt() and 0xFF) - v
                sumF += diff * diff
            }
        }
        return sqrt(sumF / (t * t)).toFloat()
    }

    // ---- small helpers ---------------------------------------------------------------------

    /**
     * Best mix `x ~ (1 - alpha) * p + alpha * q` by least squares, as (alpha clamped to 0..1,
     * RMS grey-level residual).
     */
    internal fun blendFit(x: ByteArray, p: ByteArray, q: ByteArray): Pair<Float, Float> {
        var num = 0.0
        var den = 0.0
        for (i in x.indices) {
            val pv = p[i].toInt() and 0xFF
            val qd = (q[i].toInt() and 0xFF) - pv
            num += ((x[i].toInt() and 0xFF) - pv).toDouble() * qd
            den += qd.toDouble() * qd
        }
        val alpha = if (den <= 0.0) 0f else (num / den).toFloat().coerceIn(0f, 1f)
        var sum = 0.0
        for (i in x.indices) {
            val pv = p[i].toInt() and 0xFF
            val qv = q[i].toInt() and 0xFF
            val diff = (x[i].toInt() and 0xFF) - ((1 - alpha) * pv + alpha * qv)
            sum += diff * diff
        }
        return alpha to sqrt(sum / x.size).toFloat()
    }

    internal fun thumbRms(x: ByteArray, y: ByteArray): Float {
        var sum = 0L
        for (i in x.indices) {
            val d = (x[i].toInt() and 0xFF) - (y[i].toInt() and 0xFF)
            sum += d * d
        }
        return sqrt(sum.toFloat() / x.size)
    }

    private fun thumbStd(x: ByteArray): Float {
        var s = 0.0
        var s2 = 0.0
        for (v in x) {
            val g = (v.toInt() and 0xFF).toDouble()
            s += g
            s2 += g * g
        }
        val mean = s / x.size
        return sqrt(max(0.0, s2 / x.size - mean * mean)).toFloat()
    }

    /** At most [limit] items of [items], spread evenly and keeping the first and last. */
    private fun evenly(items: List<Int>, limit: Int): List<Int> {
        if (items.size <= limit) return items
        return List(limit) { items[it * (items.size - 1) / (limit - 1)] }
    }
}
