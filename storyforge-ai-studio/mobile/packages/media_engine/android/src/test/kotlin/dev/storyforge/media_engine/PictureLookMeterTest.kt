package dev.storyforge.media_engine

import android.media.MediaFormat
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** PictureMeter (speaker shots, pictures, cards), LookMeter (Look_Measures) and HdrToSdr. */
class PictureLookMeterTest {
    private val t = FrameSample.THUMB

    private fun sample(timeS: Double, grey: Int = 100, block: IntRange? = null): FrameSample {
        val thumb = ByteArray(t * t) { grey.toByte() }
        if (block != null) {
            for (y in block) for (x in block) thumb[y * t + x] = 250.toByte()
        }
        return FrameSample(timeS, FloatArray(FrameSample.BINS * 3), thumb, grey.toFloat(), 0f, 0f, 0f, 0f, 0f, 0f, 0f)
    }

    private fun times(n: Int) = List(n) { 0.2 * it + 0.1 }

    private fun face(time: Double) = FaceObservation(time, 0.5, 0.4, 0.3)

    private fun boundary(i: Int, ts: List<Double>) = ShotBoundary((ts[i] + ts[i + 1]) / 2, i, i + 1)

    // 60 s video with a cut every 10 s: shots 0,2,4 speaker; 1 and 3 pictures; 5 speaker.
    @Test
    fun faceLessLongShotsArePicturesAndFacesMakeSpeakerShots() {
        val ts = List(300) { 0.2 * it + 0.1 }
        val b = listOf(49, 99, 149, 199, 249).map { boundary(it, ts) }
        val faces = listOf(5.0, 25.0, 45.0, 55.0).map { face(it) }
        val shots = PictureMeter.shots(b, ts, 60.0, faces, 0.4)
        assertEquals(
            listOf(
                ShotRole.SPEAKER, ShotRole.PICTURE, ShotRole.SPEAKER,
                ShotRole.PICTURE, ShotRole.SPEAKER, ShotRole.SPEAKER,
            ),
            shots.map { it.role },
        )
        val samples = ts.map { sample(it) }
        val r = PictureMeter.pictures(shots, samples, 60.0)
        assertEquals(2.0, r.ratePerMin, 1e-9)
        assertEquals(10.0, r.medianOnScreenS!!, 0.2)
        assertEquals("full", r.layout)
        assertFalse(r.hasMovingFootage)
    }

    @Test
    fun faceLessShotShorterThanTheDetectorNeedsIsUnknown() {
        val ts = times(50)
        val b = listOf(boundary(24, ts))
        val shots = PictureMeter.shots(b, ts, 10.0, listOf(face(2.0)), 0.4)
        // second shot is 5 s with no face: picture; a 0.5 s one would be unknown
        assertEquals(ShotRole.PICTURE, shots[1].role)
        val short = PictureMeter.shots(listOf(boundary(46, ts)), ts, 10.0, listOf(face(2.0)), 0.4)
        assertEquals(ShotRole.UNKNOWN, short[1].role)
    }

    @Test
    fun noFaceMeansNoPicturesAndLookUsesEverySteadyShot() {
        val ts = times(50)
        val shots = PictureMeter.shots(listOf(boundary(24, ts)), ts, 10.0, emptyList(), 0.4)
        val r = PictureMeter.pictures(shots, ts.map { sample(it) }, 10.0)
        assertEquals(0.0, r.ratePerMin, 1e-9)
        assertNull(r.layout)
        assertNull(r.medianOnScreenS)
        // every sample belongs to one of the two steady shots here.
        val idx = PictureMeter.lookIndices(shots, ts.size)
        assertEquals(50, idx.size)
    }

    @Test
    fun lookIndicesTakeSpeakerShotsOnly() {
        val ts = times(50)
        val shots = PictureMeter.shots(listOf(boundary(24, ts)), ts, 10.0, listOf(face(1.0)), 0.4)
        val idx = PictureMeter.lookIndices(shots, ts.size)
        assertEquals((0..24).toList(), idx)
    }

    @Test
    fun movingFootageIsFlaggedButAStillPictureIsNot() {
        val ts = times(50)
        val b = listOf(boundary(9, ts))
        val shots = PictureMeter.shots(b, ts, 10.0, listOf(face(0.5)), 0.4)
        val still = ts.map { sample(it) }
        assertFalse(PictureMeter.pictures(shots, still, 10.0).hasMovingFootage)
        val moving = ts.mapIndexed { i, x -> sample(x, grey = if (i % 2 == 0) 60 else 140) }
        assertTrue(PictureMeter.pictures(shots, moving, 10.0).hasMovingFootage)
    }

    @Test
    fun cardOverSpeakerIsFoundWithItsTimeOnScreenAndLayout() {
        // One speaker shot of 30 s; a card block appears at sample 40 and leaves at sample 55 (3 s).
        val ts = List(150) { 0.2 * it + 0.1 }
        val samples = ts.mapIndexed { i, x -> sample(x, block = if (i in 40..54) 8..23 else null) }
        val shots = PictureMeter.shots(emptyList(), ts, 30.0, listOf(face(1.0), face(9.0)), 0.4)
        val cards = PictureMeter.cardsIn(shots[0], samples)
        assertEquals(1, cards.size)
        assertEquals(3.0, cards[0].endS - cards[0].startS, 0.25)
        val r = PictureMeter.pictures(shots, samples, 30.0)
        assertEquals(2.0, r.ratePerMin, 1e-9)
        assertEquals("card", r.layout)
        assertEquals(3.0, r.medianOnScreenS!!, 0.25)
    }

    @Test
    fun aWholeFrameChangeOrASmallMoveIsNotACard() {
        val ts = List(60) { 0.2 * it + 0.1 }
        val whole = ts.mapIndexed { i, x -> sample(x, grey = if (i in 20..40) 220 else 100) }
        val shots = PictureMeter.shots(emptyList(), ts, 12.0, listOf(face(1.0)), 0.4)
        assertTrue(PictureMeter.cardsIn(shots[0], whole).isEmpty())
        val small = ts.mapIndexed { i, x -> sample(x, block = if (i in 20..40) 0..3 else null) }
        assertTrue(PictureMeter.cardsIn(shots[0], small).isEmpty())
    }

    @Test
    fun lookMeasuresOfKnownPixels() {
        // Half black, half white, with a red/blue tint check below.
        val px = IntArray(100) { if (it < 50) 0xFF000000.toInt() else 0xFFFFFFFF.toInt() }
        val s = LookMeter.measure(px, 100, null)
        assertEquals(0.5, s.meanLuma.toDouble(), 1e-3)
        assertEquals(0.5, s.lumaStd.toDouble(), 1e-3)
        assertEquals(0.0, s.meanSat.toDouble(), 1e-6)
        assertEquals(0.0, s.warmth.toDouble(), 1e-6)

        val red = IntArray(10) { 0xFFFF0000.toInt() }
        val r = LookMeter.measure(red, 10, null)
        assertEquals(1.0, r.meanSat.toDouble(), 1e-6)
        assertEquals(1.0, r.warmth.toDouble(), 1e-6)
        val blue = LookMeter.measure(IntArray(10) { 0xFF0000FF.toInt() }, 10, null)
        assertEquals(-1.0, blue.warmth.toDouble(), 1e-6)
    }

    @Test
    fun aggregateUsesPooledContrastOverTheChosenSamples() {
        val a = LookSample(0.2f, 0f, 0.4f, 0.1f)
        val b = LookSample(0.6f, 0f, 0.2f, -0.1f)
        val skipped = LookSample(0.9f, 0.3f, 0.9f, 0.9f)
        val m = LookMeter.aggregate(listOf(a, skipped, b), listOf(0, 2))!!
        assertEquals(0.4, m.brightness, 1e-6)
        assertEquals(0.2, m.contrast, 1e-6) // two flat frames 0.4 apart: pooled std 0.2
        assertEquals(0.3, m.saturation, 1e-6)
        assertEquals(0.0, m.warmth, 1e-6)
        assertNull(LookMeter.aggregate(listOf(a), emptyList()))
    }

    @Test
    fun hdrTableMapsToSdrMonotonicallyAndKeepsBlackAndWhiteEnds() {
        for (transfer in listOf(MediaFormat.COLOR_TRANSFER_ST2084, MediaFormat.COLOR_TRANSFER_HLG)) {
            val lut = HdrToSdr.lutFor(transfer)
            assertNotNull(lut)
            assertEquals(256, lut!!.size)
            assertEquals(0, lut[0])
            assertEquals(255, lut[255])
            for (i in 1 until 256) assertTrue(lut[i] >= lut[i - 1])
        }
        assertNull(HdrToSdr.lutFor(MediaFormat.COLOR_TRANSFER_SDR_VIDEO))
        assertNull(HdrToSdr.lutFor(null))
    }

    @Test
    fun hdrPqMidSignalLandsAboveItsRawValueAsSdr() {
        // PQ 0.5 is about 92 nits: under reference white, but an SDR display shows it far brighter than 128/255 would suggest.
        val lut = HdrToSdr.lutFor(MediaFormat.COLOR_TRANSFER_ST2084)!!
        assertEquals(92.0, HdrToSdr.pqNits(0.5), 2.0)
        assertTrue(lut[128] in 140..190)
    }
}
