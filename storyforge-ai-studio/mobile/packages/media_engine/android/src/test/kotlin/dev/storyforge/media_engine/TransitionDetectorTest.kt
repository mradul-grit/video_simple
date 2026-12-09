package dev.storyforge.media_engine

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import kotlin.random.Random

/** TransitionDetector.classify on generated 25 fps windows: each kind plus hard cuts. */
class TransitionDetectorTest {
    private val T = FrameSample.THUMB

    private fun pic(seed: Int): ByteArray {
        val r = Random(seed)
        val base = ByteArray(T * T)
        // blocky texture with large structure
        val blocks = IntArray(64) { r.nextInt(30, 226) }
        for (y in 0 until T) for (x in 0 until T) base[y * T + x] = (blocks[(y / 4) * 8 + x / 4] + r.nextInt(-3, 4)).coerceIn(0, 255).toByte()
        return base
    }

    private fun sample(t: Double, g: ByteArray, noise: Int = 0): FrameSample {
        val hist = FloatArray(48)
        var sum = 0.0
        for (v in g) {
            val l = v.toInt() and 0xFF
            hist[l shr 4] += 1f; hist[16 + (l shr 4)] += 1f; hist[32 + (l shr 4)] += 1f
            sum += l
        }
        for (i in hist.indices) hist[i] /= g.size
        val m = (sum / g.size).toFloat()
        return FrameSample(t, hist, g, m, m, m, m, 0f, 0f, 0f, 0f)
    }

    private fun mix(p: ByteArray, q: ByteArray, a: Float) = ByteArray(p.size) {
        (((1 - a) * (p[it].toInt() and 0xFF)) + a * (q[it].toInt() and 0xFF)).toInt().toByte()
    }

    private fun build(a: ByteArray, b: ByteArray, n: Int, frameAt: (Int) -> ByteArray): List<FrameSample> =
        List(n) { sample(it * 0.04, frameAt(it)) }

    @Test fun hardCut() {
        val a = pic(1); val b = pic(2)
        assertEquals("hard_cut", TransitionDetector.classify(build(a, b, 13) { if (it < 6) a else b }).kind)
    }

    @Test fun hardCutDuringPan() {
        val a = pic(1); val b = pic(2)
        fun shifted(p: ByteArray, dx: Int) = ByteArray(T * T) { i -> p[(i / T) * T + ((i % T) + dx).coerceIn(0, T - 1)] }
        val w = build(a, b, 13) { if (it < 6) shifted(a, it) else shifted(b, it - 6) }
        assertEquals("hard_cut", TransitionDetector.classify(w).kind)
    }

    @Test fun dissolve() {
        val a = pic(1); val b = pic(2)
        val w = build(a, b, 16) { when { it < 4 -> a; it > 11 -> b; else -> mix(a, b, (it - 3) / 9f) } }
        assertEquals("cross_dissolve", TransitionDetector.classify(w).kind)
    }

    @Test fun fadeBlack() {
        val a = pic(1); val b = pic(2); val k = ByteArray(T * T)
        val w = build(a, b, 17) { when { it < 3 -> a; it < 8 -> mix(a, k, (it - 2) / 5f); it < 13 -> mix(k, b, (it - 7) / 5f); else -> b } }
        assertEquals("fade_colour", TransitionDetector.classify(w).kind)
    }

    @Test fun flash() {
        val a = pic(1); val b = pic(2); val wh = ByteArray(T * T) { 255.toByte() }
        val w = build(a, b, 13) { when { it < 5 -> a; it == 5 -> mix(a, wh, 0.6f); it == 6 || it == 7 -> wh; it == 8 -> mix(b, wh, 0.6f); else -> b } }
        assertEquals("flash", TransitionDetector.classify(w).kind)
    }

    @Test fun push() {
        val a = pic(1); val b = pic(2)
        fun push(d: Int): ByteArray = ByteArray(T * T) { i ->
            val y = i / T; val x = i % T; val edge = T - d
            if (x < edge) a[y * T + x + d] else b[y * T + x - edge]
        }
        val w = build(a, b, 16) { when { it < 3 -> a; it > 12 -> b; else -> push(((it - 2) * 3).coerceIn(2, 30)) } }
        assertEquals("slide_push", TransitionDetector.classify(w).kind)
    }

    @Test fun zoom() {
        val a = pic(1); val b = pic(2)
        fun zoomed(p: ByteArray, s: Float): ByteArray = ByteArray(T * T) { i ->
            val y = i / T; val x = i % T; val c = (T - 1) / 2f
            val sy = kotlin.math.round(c + (y - c) / s).toInt().coerceIn(0, T - 1); val sx = kotlin.math.round(c + (x - c) / s).toInt().coerceIn(0, T - 1)
            p[sy * T + sx]
        }
        val w = build(a, b, 14) { when { it < 3 -> a; it > 10 -> b; it < 7 -> zoomed(a, 1f + (it - 2) * 0.2f); else -> zoomed(b, 1.8f - (it - 7) * 0.2f) } }
        assertEquals("zoom", TransitionDetector.classify(w).kind)
    }
    /** Zoom at scales between the tested ones, resampled bilinearly as a real decoder would. */
    @Test fun zoomSmoothScales() {
        val a = pic(1); val b = pic(2)
        fun zoomed(p: ByteArray, s: Float): ByteArray = ByteArray(T * T) { i ->
            val y = i / T; val x = i % T; val c = (T - 1) / 2f
            val fy = (c + (y - c) / s); val fx = (c + (x - c) / s)
            val y0 = fy.toInt().coerceIn(0, T - 2); val x0 = fx.toInt().coerceIn(0, T - 2)
            val wy = fy - y0; val wx = fx - x0
            fun g(yy: Int, xx: Int) = (p[yy * T + xx].toInt() and 0xFF).toFloat()
            ((1 - wy) * ((1 - wx) * g(y0, x0) + wx * g(y0, x0 + 1)) + wy * ((1 - wx) * g(y0 + 1, x0) + wx * g(y0 + 1, x0 + 1))).toInt().toByte()
        }
        // 0.52 s zoom-through: old grows 1 -> 1.5, new settles 1.5 -> 1, inside a 0.88 s window.
        val w = build(a, b, 23) {
            val q = (it - 5) / 13f
            when { it <= 5 -> a; it >= 18 -> b; q < 0.5f -> zoomed(a, 1f + q); else -> zoomed(b, 2f - q) }
        }
        val c = TransitionDetector.classify(w)
        assertEquals("zoom", c.kind)
        assertEquals(0.5, c.durationS!!, 0.1)
    }
    /** The ends of a linear dissolve look almost like the pictures; its length still reads in full. */
    @Test fun dissolveLengthFromSlope() {
        val a = pic(1); val b = pic(2)
        // 0.48 s dissolve (12 steps of 0.04 s) in a 0.88 s window.
        val w = build(a, b, 23) { when { it <= 5 -> a; it >= 17 -> b; else -> mix(a, b, (it - 5) / 12f) } }
        val c = TransitionDetector.classify(w)
        assertEquals("cross_dissolve", c.kind)
        assertEquals(0.48, c.durationS!!, 0.06)
    }
    /** A flash that jumps straight to white is one big step, like a cut, but is still a flash. */
    @Test fun flashWithOneJump() {
        val a = pic(1); val b = pic(2); val wh = ByteArray(T * T) { 255.toByte() }
        val w = build(a, b, 23) { when { it < 9 -> a; it < 11 -> wh; it == 11 -> mix(b, wh, 0.7f); it == 12 -> mix(b, wh, 0.4f); else -> b } }
        assertEquals("flash", TransitionDetector.classify(w).kind)
    }
    /** The dense window covers a 0.5 s transition centred anywhere between two 0.2 s samples. */
    @Test fun denseWindowCoversHalfSecondTransition() {
        for (off in listOf(0.0, 0.1, 0.2)) {
            val c = 5.0 + off
            val t = TransitionDetector.denseTimes(5.0, 5.2, 20.0)
            assertTrue(t.first() <= c - 0.3 && t.last() >= c + 0.3, "window $t for centre $c")
            assertTrue(t.size <= TransitionDetector.MAX_WINDOW_FRAMES)
        }
    }
}
