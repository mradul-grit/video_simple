package dev.storyforge.media_engine

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** FaceMeter.analyze: punch-in rate/strength and face centre from face observations. */
class FaceMeterTest {
    private fun o(t: Double, h: Double, x: Double = 0.5, y: Double = 0.4) = FaceObservation(t, x, y, h)

    @Test
    fun noFacesIsNotFound() {
        val r = FaceMeter.analyze(emptyList(), listOf(2.0))
        assertFalse(r.found)
        assertNull(r.punchInRate)
        assertNull(r.faceX)
    }

    @Test
    fun rateAndStrengthOverSpeakerShotPairs() {
        // Shots: [0,2) h=0.20, [2,4) h=0.30 (x1.5), [4,6) h=0.30 (same), [6,8) h=0.20 (x1.5)
        val obs = listOf(o(1.0, 0.20), o(3.0, 0.30), o(5.0, 0.30), o(7.0, 0.20))
        val r = FaceMeter.analyze(obs, listOf(2.0, 4.0, 6.0))
        assertTrue(r.found)
        assertEquals(2.0 / 3.0, r.punchInRate!!, 1e-9)
        assertEquals(1.5, r.punchInStrength!!, 1e-9)
    }

    @Test
    fun changeOfFivePercentOrLessIsNotAPunchIn() {
        val r = FaceMeter.analyze(listOf(o(1.0, 0.200), o(3.0, 0.208)), listOf(2.0))
        assertEquals(0.0, r.punchInRate!!, 1e-9)
        assertNull(r.punchInStrength)
    }

    @Test
    fun shotWithoutFaceIsNotASpeakerShot() {
        val r = FaceMeter.analyze(listOf(o(1.0, 0.2), o(5.0, 0.4)), listOf(2.0, 4.0))
        assertNull(r.punchInRate)
    }

    @Test
    fun faceCentreIsTheMedian() {
        val r = FaceMeter.analyze(
            listOf(o(1.0, 0.2, x = 0.4, y = 0.3), o(2.0, 0.2, x = 0.5, y = 0.4), o(3.0, 0.2, x = 0.9, y = 0.9)),
            emptyList(),
        )
        assertEquals(0.5, r.faceX!!, 1e-9)
        assertEquals(0.4, r.faceY!!, 1e-9)
    }

    @Test
    fun detectionCountIsCapped() {
        assertEquals(FaceMeter.MIN_STRIDE, FaceMeter.strideFor(100))
        assertTrue(1500 / FaceMeter.strideFor(1500) <= FaceMeter.MAX_DETECTIONS)
    }
}
