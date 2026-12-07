package dev.storyforge.media_engine

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test

/** Transitions in the plan: attached to the outgoing segment, limited, and optional. */
class PlanTransitionsTest {
    private val crop = PlanCrop(0.0, 0.0, 1.0, 1.0)

    // seg_0 is 2 s, seg_1 is 0.3 s, seg_2 is 5 s.
    private val segs = listOf(
        PlanSegment("seg_0", "c1", 0, 2000, crop),
        PlanSegment("seg_1", "c1", 3000, 3300, crop),
        PlanSegment("seg_2", "c1", 4000, 9000, crop),
    )

    private fun raw(out: String, inn: String, kind: String = "flash", at: Long = 2_000_000, dur: Long = 300_000) =
        RawTransition(out, inn, kind, at, dur)

    @Test
    fun noTransitionsLeavesSegmentsUntouched() {
        assertEquals(segs, attachTransitions(segs, emptyList()))
        assertNull(segs[0].transitionOut)
    }

    @Test
    fun transitionSitsOnTheOutgoingSegmentCentredOnTheJoin() {
        val out = attachTransitions(segs, listOf(raw("seg_0", "seg_1")))
        val t = out[0].transitionOut!!
        assertEquals(PlanTransitionKind.FLASH, t.kind)
        assertEquals(2_000_000L, t.boundaryTimeUs)
        assertEquals(300_000L, t.durationUs)
        assertEquals(1_850_000L, t.startUs)
        assertEquals(2_150_000L, t.endUs)
        assertNull(out[1].transitionOut)
        assertNull(out[2].transitionOut)
    }

    @Test
    fun durationIsLimitedToRangeAndShorterShot() {
        val long = attachTransitions(segs, listOf(raw("seg_0", "seg_1", dur = 5_000_000)))
        assertEquals(300_000L, long[0].transitionOut!!.durationUs) // 0.6 s, then the 0.3 s shot
        val wide = attachTransitions(segs, listOf(raw("seg_1", "seg_2", dur = 5_000_000)))
        assertEquals(300_000L, wide[1].transitionOut!!.durationUs)
        val tiny = attachTransitions(segs, listOf(raw("seg_1", "seg_2", dur = 10_000)))
        assertEquals(100_000L, tiny[1].transitionOut!!.durationUs)
    }

    @Test
    fun badEntriesStayHardCuts() {
        val out = attachTransitions(
            segs,
            listOf(
                raw("seg_0", "seg_1", kind = "wipe"), // unknown kind
                raw("seg_0", "seg_2"), // not the next segment
                raw("seg_2", "seg_9"), // last segment has no join
                raw("nope", "seg_1"),
            ),
        )
        assertEquals(segs, out)
    }
}
