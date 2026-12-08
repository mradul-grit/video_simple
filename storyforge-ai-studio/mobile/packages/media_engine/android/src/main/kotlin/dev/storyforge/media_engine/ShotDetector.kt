package dev.storyforge.media_engine

import android.graphics.Bitmap
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** One Shot_Boundary. The picture changes between samples [startIdx] and [endIdx]. */
internal class ShotBoundary(
    val timeS: Double,
    /** Index (into [ShotDetector.samples]) of the last sample before the change. */
    val startIdx: Int,
    /** Index of the first sample after the change. A hard cut has `endIdx == startIdx + 1`. */
    val endIdx: Int,
)

internal class ShotResult(
    val boundaries: List<ShotBoundary>,
    val shotCount: Int,
    val avgShotLengthS: Double,
    /** fill | fit */
    val framingClass: String,
    val hasSplitScreen: Boolean,
    val hasCameraMove: Boolean,
    /** Fewer than [ShotDetector.MIN_BOUNDARIES] boundaries: transitions are not measured. */
    val tooFewBoundaries: Boolean,
)

/**
 * Finds Shot_Boundaries from the sampled frames and classifies the framing. It is a
 * [FrameConsumer], so it rides the shared decode pass; the [samples] it keeps (numbers only, no
 * bitmaps) are what TransitionDetector reads, so no second decode is needed.
 */
internal class ShotDetector : FrameConsumer {
    private val kept = ArrayList<FrameSample>()
    private var scratch: IntArray? = null

    val samples: List<FrameSample> get() = kept

    override fun onFrame(timeS: Double, frame: Bitmap) {
        val buf = scratch?.takeIf { it.size >= frame.width * frame.height }
            ?: IntArray(frame.width * frame.height).also { scratch = it }
        kept += FrameSample.from(timeS, frame, buf)
    }

    fun result(durationS: Double): ShotResult = analyze(kept, durationS)

    companion object {
        const val MIN_BOUNDARIES = 4

        /** A single-step histogram jump at least this big can be a hard cut. */
        private const val CUT_MIN = 0.30f

        /** ...and must stand out from the neighbouring steps by this factor. */
        private const val CUT_CONTRAST = 2.0f

        /** A slow change over [GRADUAL_SPAN] steps at least this big is a gradual boundary. */
        private const val GRADUAL_MIN = 0.45f
        private const val GRADUAL_SPAN = 3

        private const val BAR_MIN = 0.05f
        private const val SEAM_RATIO = 4.0f
        private const val SEAM_MIN_DIFF = 20.0f
        private const val SEAM_SHARE = 0.6f
        private const val MOVE_RUN = 4

        fun analyze(samples: List<FrameSample>, durationS: Double): ShotResult {
            val boundaries = findBoundaries(samples)
            val shotCount = boundaries.size + 1
            val avg = if (durationS > 0.0) durationS / shotCount else 0.0
            return ShotResult(
                boundaries = boundaries,
                shotCount = shotCount,
                avgShotLengthS = avg,
                framingClass = if (isFit(samples)) "fit" else "fill",
                hasSplitScreen = hasSplitScreen(samples),
                hasCameraMove = hasCameraMove(samples, boundaries),
                tooFewBoundaries = boundaries.size < MIN_BOUNDARIES,
            )
        }

        internal fun findBoundaries(s: List<FrameSample>): List<ShotBoundary> {
            if (s.size < 2) return emptyList()
            // step[i] is the change between sample i-1 and i.
            val step = FloatArray(s.size)
            for (i in 1 until s.size) step[i] = FrameSample.histDistance(s[i - 1], s[i])

            val found = ArrayList<IntArray>() // [startIdx, endIdx]
            for (i in 1 until s.size) {
                if (step[i] < CUT_MIN) continue
                var sum = 0f
                var n = 0
                for (j in max(1, i - 5)..min(s.size - 1, i + 5)) {
                    if (j == i) continue
                    sum += step[j]
                    n++
                }
                val local = if (n > 0) max(sum / n, 0.02f) else 0.02f
                if (step[i] >= CUT_CONTRAST * local) found += intArrayOf(i - 1, i)
            }

            // Gradual changes (dissolves, fades, pushes) spread over several samples: none of the
            // single steps is big, but the picture three samples back is clearly different.
            var i = GRADUAL_SPAN
            while (i < s.size) {
                val a = i - GRADUAL_SPAN
                val nearCut = found.any { it[0] <= i + 1 && it[1] >= a - 1 }
                if (!nearCut && FrameSample.histDistance(s[a], s[i]) >= GRADUAL_MIN) {
                    var biggest = 0f
                    for (j in a + 1..i) biggest = max(biggest, step[j])
                    if (biggest < CUT_MIN) {
                        found += intArrayOf(a, i)
                        i += GRADUAL_SPAN
                        continue
                    }
                }
                i++
            }

            found.sortBy { it[0] }
            // Detections within one sample of each other (a flash frame gives two jumps) are one boundary.
            val merged = ArrayList<IntArray>()
            for (b in found) {
                val last = merged.lastOrNull()
                if (last != null && b[0] <= last[1] + 1) {
                    last[1] = max(last[1], b[1])
                } else {
                    merged += b.copyOf()
                }
            }
            return merged.map { ShotBoundary((s[it[0]].timeS + s[it[1]].timeS) / 2.0, it[0], it[1]) }
        }

        /** Fit: bars of more than 5% on two opposite edges, in most samples. */
        internal fun isFit(s: List<FrameSample>): Boolean {
            if (s.isEmpty()) return false
            fun med(f: (FrameSample) -> Float): Float = s.map(f).sorted()[s.size / 2]
            val top = med { it.barTop }
            val bottom = med { it.barBottom }
            val left = med { it.barLeft }
            val right = med { it.barRight }
            return (top > BAR_MIN && bottom > BAR_MIN) || (left > BAR_MIN && right > BAR_MIN)
        }

        /** A strong straight seam near the middle of the picture, at the same place in most samples. */
        internal fun hasSplitScreen(s: List<FrameSample>): Boolean {
            if (s.size < 5) return false
            val t = FrameSample.THUMB
            var verticalHits = 0
            var horizontalHits = 0
            for (f in s) {
                if (seamScore(f, vertical = true, centre = t / 2)) verticalHits++
                if (seamScore(f, vertical = false, centre = t / 2)) horizontalHits++
            }
            return verticalHits >= s.size * SEAM_SHARE || horizontalHits >= s.size * SEAM_SHARE
        }

        private fun seamScore(f: FrameSample, vertical: Boolean, centre: Int): Boolean {
            val t = FrameSample.THUMB
            // Mean step across each line position; a seam is one that dwarfs the rest.
            val diffs = FloatArray(t - 1)
            for (k in 0 until t - 1) {
                var sum = 0f
                for (m in 0 until t) {
                    val a = if (vertical) f.thumbAt(k, m) else f.thumbAt(m, k)
                    val b = if (vertical) f.thumbAt(k + 1, m) else f.thumbAt(m, k + 1)
                    sum += abs(a - b)
                }
                diffs[k] = sum / t
            }
            // The seam must sit within one thumb cell of the middle.
            val seamAt = (centre - 2..centre).maxByOrNull { diffs[it] } ?: return false
            var rest = 0f
            var n = 0
            for (k in diffs.indices) {
                if (abs(k - seamAt) <= 1) continue
                rest += diffs[k]
                n++
            }
            val typical = max(rest / max(n, 1), 1f)
            return diffs[seamAt] >= SEAM_MIN_DIFF && diffs[seamAt] >= SEAM_RATIO * typical
        }

        /**
         * A pan or tilt: inside one shot, the whole picture slides the same way for at least
         * [MOVE_RUN] consecutive sample pairs (about 0.8 s).
         */
        internal fun hasCameraMove(s: List<FrameSample>, boundaries: List<ShotBoundary>): Boolean {
            if (s.size < MOVE_RUN + 1) return false
            // Pairs (i-1, i) that straddle a boundary are not camera moves.
            val crossing = BooleanArray(s.size)
            for (b in boundaries) for (i in b.startIdx + 1..b.endIdx) if (i in crossing.indices) crossing[i] = true
            var runSign = 0
            var run = 0
            for (i in 1 until s.size) {
                val sign = if (crossing[i]) 0 else slideSign(s[i - 1], s[i])
                if (sign != 0 && sign == runSign) {
                    run++
                } else {
                    runSign = sign
                    run = if (sign != 0) 1 else 0
                }
                if (run >= MOVE_RUN) return true
            }
            return false
        }

        /**
         * 0 when the two frames are nearly the same or no whole-picture slide explains the change.
         * Otherwise a code for the direction of the best slide (1..4 horizontal/vertical, signed).
         */
        private fun slideSign(a: FrameSample, b: FrameSample): Int {
            val base = sad(a, b, 0, 0)
            if (base < 3f) return 0
            var best = base
            var bdx = 0
            var bdy = 0
            for (dy in -3..3) {
                for (dx in -3..3) {
                    if (dx == 0 && dy == 0) continue
                    val v = sad(a, b, dx, dy)
                    if (v < best) {
                        best = v
                        bdx = dx
                        bdy = dy
                    }
                }
            }
            if (best > 0.6f * base) return 0
            return if (abs(bdx) >= abs(bdy)) (if (bdx > 0) 1 else 2) else (if (bdy > 0) 3 else 4)
        }

        /** Mean absolute grey difference of [b] against [a] moved by (dx, dy), over the overlap. */
        private fun sad(a: FrameSample, b: FrameSample, dx: Int, dy: Int): Float {
            val t = FrameSample.THUMB
            var sum = 0L
            var n = 0
            for (y in max(0, dy) until min(t, t + dy)) {
                for (x in max(0, dx) until min(t, t + dx)) {
                    sum += abs(a.thumbAt(x - dx, y - dy) - b.thumbAt(x, y))
                    n++
                }
            }
            return if (n == 0) 255f else sum.toFloat() / n
        }
    }
}
