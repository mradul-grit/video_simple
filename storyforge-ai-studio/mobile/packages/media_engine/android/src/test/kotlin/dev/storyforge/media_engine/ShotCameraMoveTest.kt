package dev.storyforge.media_engine

import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import kotlin.random.Random

/** ShotDetector.hasCameraMove on generated 0.2 s samples of a pan. */
class ShotCameraMoveTest {
    private val t = FrameSample.THUMB

    /** A 32 x 32 window of a [wide] x 32 picture, starting at column [x0]. */
    private fun crop(pic: IntArray, wide: Int, x0: Int, timeS: Double): FrameSample {
        val g = ByteArray(t * t) { i -> pic[(i / t) * wide + x0 + i % t].toByte() }
        return FrameSample(timeS, FloatArray(48), g, 0f, 0f, 0f, 0f, 0f, 0f, 0f, 0f)
    }

    @Test
    fun panAcrossTexturedPictureIsACameraMove() {
        val wide = 80
        val r = Random(7)
        val blocks = IntArray((wide / 4) * 8) { r.nextInt(30, 226) }
        val pic = IntArray(wide * t) { i -> blocks[((i / wide) / 4) * (wide / 4) + (i % wide) / 4] }
        val samples = (0 until 25).map { crop(pic, wide, it * 2, it * 0.2) }
        assertTrue(ShotDetector.hasCameraMove(samples, emptyList()))
    }

    /** A pan over a flat colour changes nothing in the picture, so it cannot be seen. */
    @Test
    fun panAcrossFlatColourIsNotSeen() {
        val wide = 80
        val pic = IntArray(wide * t) { 90 }
        val samples = (0 until 25).map { crop(pic, wide, it * 2, it * 0.2) }
        assertFalse(ShotDetector.hasCameraMove(samples, emptyList()))
    }

    @Test
    fun stillShotIsNotACameraMove() {
        val wide = 80
        val r = Random(3)
        val pic = IntArray(wide * t) { r.nextInt(30, 226) }
        val samples = (0 until 25).map { crop(pic, wide, 10, it * 0.2) }
        assertFalse(ShotDetector.hasCameraMove(samples, emptyList()))
    }
}
