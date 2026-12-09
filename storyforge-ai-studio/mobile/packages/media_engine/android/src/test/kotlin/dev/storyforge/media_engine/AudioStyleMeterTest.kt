package dev.storyforge.media_engine

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import kotlin.math.PI
import kotlin.math.sin

/** AudioStyleMeter.analyze on synthetic loudness envelopes (50 ms windows), plus the PCM reducer. */
class AudioStyleMeterTest {
    private val bursts = 10
    private val speechWindows = 20

    /** [bursts] speech bursts of 1 s with [gapWindows] windows between them. */
    private fun envelope(
        gapWindows: Int,
        speechDb: Float = -20f,
        gapDb: Float = -80f,
        speechHigh: Float = -50f,
        gapHigh: Float = -90f,
    ): LoudnessEnvelope {
        val total = ArrayList<Float>()
        val high = ArrayList<Float>()
        repeat(bursts) { b ->
            repeat(speechWindows) { total.add(speechDb); high.add(speechHigh) }
            if (b < bursts - 1) repeat(gapWindows) { total.add(gapDb); high.add(gapHigh) }
        }
        return LoudnessEnvelope(total.toFloatArray(), high.toFloatArray())
    }

    @Test
    fun medianKeptPauseFromGaps() {
        val r = AudioStyleMeter.analyze(envelope(gapWindows = 4), emptyList())
        assertTrue(r.hasSpeech)
        assertEquals(0.2, r.medianKeptPauseS!!, 1e-9)
        assertFalse(r.hasMusic)
        assertNull(r.duckClass)
    }

    @Test
    fun gapsOutsideTheKeptPauseRangeAreIgnored() {
        // 3 s gaps are scene breaks, not Kept_Pauses.
        val r = AudioStyleMeter.analyze(envelope(gapWindows = 60), emptyList())
        assertTrue(r.hasSpeech)
        assertNull(r.medianKeptPauseS)
    }

    @Test
    fun steadyMusicBedIsMeasuredAgainstSpeech() {
        val r = AudioStyleMeter.analyze(
            envelope(gapWindows = 30, gapDb = -35f, gapHigh = -50f, speechHigh = -50f),
            emptyList(),
        )
        assertTrue(r.hasMusic)
        assertEquals(-15.0, r.musicLevelDb!!, 1e-6)
        assertEquals("steady", r.duckClass)
        assertEquals(0.0, r.duckDepthDb!!, 1e-9)
    }

    @Test
    fun musicThatDropsUnderSpeechIsDucked() {
        val r = AudioStyleMeter.analyze(
            envelope(gapWindows = 30, gapDb = -35f, gapHigh = -40f, speechHigh = -58f),
            emptyList(),
        )
        assertTrue(r.hasMusic)
        assertEquals("ducked", r.duckClass)
        assertEquals(18.0, r.duckDepthDb!!, 1e-6)
    }

    @Test
    fun silenceIsNoSound() {
        val r = AudioStyleMeter.analyze(
            LoudnessEnvelope(FloatArray(400) { -90f }, FloatArray(400) { -90f }),
            emptyList(),
        )
        assertTrue(r.silent)
        assertFalse(r.hasSpeech)
    }

    @Test
    fun steadyToneWithoutSpeechRhythmIsMusicOnly() {
        val r = AudioStyleMeter.analyze(
            LoudnessEnvelope(FloatArray(400) { -30f }, FloatArray(400) { -40f }),
            emptyList(),
        )
        assertFalse(r.silent)
        assertFalse(r.hasSpeech)
        assertTrue(r.hasMusic)
        assertNull(r.musicLevelDb)
        assertNull(r.duckClass)
    }

    @Test
    fun soundEffectHitsAtBoundariesAreFound() {
        val total = FloatArray(400) { -40f }
        val boundaries = listOf(4.0, 9.0, 14.0)
        for (b in boundaries) total[(b / AudioStyleMeter.WINDOW_S).toInt() + 1] = -15f
        val env = LoudnessEnvelope(total, FloatArray(400) { -60f })
        assertTrue(AudioStyleMeter.hasSoundEffects(env, boundaries))
        assertFalse(AudioStyleMeter.hasSoundEffects(env, boundaries + listOf(1.0, 2.0, 3.0, 5.0, 6.0, 7.0)))
        assertFalse(AudioStyleMeter.hasSoundEffects(LoudnessEnvelope(FloatArray(400) { -40f }, FloatArray(400) { -60f }), boundaries))
    }

    @Test
    fun shortBurstsAreNotSpeech() {
        val total = FloatArray(40) { -60f }
        total[5] = -10f
        total[6] = -10f
        assertFalse(AudioStyleMeter.speechMask(total, -22f).any { it })
    }

    @Test
    fun accumulatorGivesOneWindowPer50ms() {
        val rate = 48_000
        val acc = AudioStyleMeter.Accumulator(rate, 1)
        val pcm = ShortArray(rate) { (sin(2 * PI * 1000 * it / rate) * 16384).toInt().toShort() }
        acc.add(pcm, pcm.size)
        val env = acc.finish()
        assertEquals(20, env.size)
        // Amplitude 0.5 sine: mean square 0.125, about -9 dB; little energy above 4 kHz.
        assertEquals(-9.0, env.totalDb[10].toDouble(), 0.3)
        assertTrue(env.highDb[10] < env.totalDb[10] - 10)
    }
    /** Tight cutting: 0.2 s pauses after 1.6 s of talk are under a tenth of the windows. */
    @Test
    fun tightPausesBelowTenPercentStillReadAsSpeech() {
        val total = ArrayList<Float>()
        repeat(7) { b ->
            repeat(32) { total.add(-25f) }
            if (b < 6) repeat(4) { total.add(-120f) }
        }
        val env = LoudnessEnvelope(total.toFloatArray(), FloatArray(total.size) { -50f })
        val r = AudioStyleMeter.analyze(env, emptyList())
        assertTrue(r.hasSpeech)
        assertEquals(0.2, r.medianKeptPauseS!!, 1e-9)
    }

    /** A loud bed only 8 dB under the speech: the bed must not be counted as speech. */
    @Test
    fun loudMusicBedIsSeparatedFromSpeech() {
        val steady = AudioStyleMeter.analyze(
            envelope(gapWindows = 7, speechDb = -30f, gapDb = -38f, speechHigh = -47f, gapHigh = -48f),
            emptyList(),
        )
        assertTrue(steady.hasSpeech)
        assertTrue(steady.hasMusic)
        assertEquals("steady", steady.duckClass)
        val ducked = AudioStyleMeter.analyze(
            envelope(gapWindows = 7, speechDb = -31f, gapDb = -38f, speechHigh = -51f, gapHigh = -45f),
            emptyList(),
        )
        assertTrue(ducked.hasMusic)
        assertEquals("ducked", ducked.duckClass)
    }
}
