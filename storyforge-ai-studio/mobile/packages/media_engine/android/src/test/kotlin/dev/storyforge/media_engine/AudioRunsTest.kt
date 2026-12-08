package dev.storyforge.media_engine

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

/** The voice is built from unbroken runs, so a Framing_Change never cuts into a word. */
class AudioRunsTest {
    private val crop = PlanCrop(0.0, 0.0, 1.0, 1.0)

    private fun seg(id: String, clip: String, from: Long, to: Long) = PlanSegment(id, clip, from, to, crop)

    @Test
    fun segmentsWithGapsStayApart() {
        val segs = listOf(seg("a", "c1", 0, 2000), seg("b", "c1", 3000, 5000), seg("c", "c2", 5000, 6000))
        assertEquals(segs, audioRuns(segs))
    }

    @Test
    fun contiguousPiecesOfOneClipJoinIntoOne() {
        val segs = listOf(seg("a@1500", "c1", 0, 1500), seg("a@3000", "c1", 1500, 3000), seg("b", "c1", 4000, 5000))
        val runs = audioRuns(segs)
        assertEquals(2, runs.size)
        assertEquals(0L, runs[0].srcStartMs)
        assertEquals(3000L, runs[0].srcEndMs)
        assertEquals(segs[2], runs[1])
    }

    @Test
    fun joinedRunsKeepTheTotalLength() {
        val segs = listOf(seg("a", "c1", 0, 700), seg("b", "c1", 700, 1900), seg("c", "c1", 1900, 4000))
        val runs = audioRuns(segs)
        assertEquals(1, runs.size)
        assertEquals(segs.sumOf { it.srcEndMs - it.srcStartMs }, runs.sumOf { it.srcEndMs - it.srcStartMs })
    }

    @Test
    fun sameTimesOfAnotherClipDoNotJoin() {
        val segs = listOf(seg("a", "c1", 0, 1000), seg("b", "c2", 1000, 2000))
        assertEquals(segs, audioRuns(segs))
    }
}
