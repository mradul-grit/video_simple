package dev.storyforge.media_engine

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** Transition compositing maths: layers per kind, window, held-frame sources, framing. */
class TransitionMathTest {
    private val crop = PlanCrop(0.0, 0.0, 1.0, 1.0)
    private val spec = { k: PlanTransitionKind -> PlanTransitionSpec(k, 2_000_000, 400_000) } // 1.8 s .. 2.2 s

    private fun at(k: PlanTransitionKind, p: Double) =
        TransitionMath.layer(k, spec(k), (1_800_000 + 400_000 * p).toLong())

    @Test
    fun windowIsCentredOnTheJoinAndNothingDrawsOutsideIt() {
        val s = spec(PlanTransitionKind.FLASH)
        assertEquals(1_800_000L, s.startUs)
        assertEquals(2_200_000L, s.endUs)
        for (k in PlanTransitionKind.values()) {
            assertEquals(LayerSource.NONE, TransitionMath.layer(k, spec(k), 1_799_999).source)
            assertEquals(LayerSource.NONE, TransitionMath.layer(k, spec(k), 2_200_000).source)
        }
    }

    @Test
    fun everyKindStartsAndEndsAsThePlainEdit() {
        for (k in PlanTransitionKind.values()) {
            val start = at(k, 0.0)
            // The slide starts fully off screen (offset 2) rather than transparent.
            if (k == PlanTransitionKind.SLIDE_PUSH) assertEquals(2f, start.offsetX, 1e-6f) else assertEquals(0f, start.alpha, 1e-6f, "$k start")
            val end = TransitionMath.layer(k, spec(k), 2_199_999)
            assertTrue(end.source == LayerSource.NONE || end.alpha < 0.01f, "$k end")
        }
    }

    @Test
    fun dissolveBlendsToHalfAtTheJoinFromBothSides() {
        val k = PlanTransitionKind.CROSS_DISSOLVE
        assertEquals(0.25f, at(k, 0.25).alpha, 1e-3f)
        assertEquals(LayerSource.INCOMING_FIRST, at(k, 0.25).source)
        assertEquals(0.5f, TransitionMath.layer(k, spec(k), 1_999_999).alpha, 1e-3f)
        val after = TransitionMath.layer(k, spec(k), 2_000_000)
        assertEquals(LayerSource.OUTGOING_LAST, after.source)
        assertEquals(0.5f, after.alpha, 1e-3f)
        assertEquals(0.25f, at(k, 0.75).alpha, 1e-3f)
    }

    @Test
    fun fadeIsFullyBlackAtTheJoinAndFlashIsWhite() {
        assertEquals(LayerSource.BLACK, at(PlanTransitionKind.FADE_COLOUR, 0.25).source)
        assertEquals(0.5f, at(PlanTransitionKind.FADE_COLOUR, 0.25).alpha, 1e-3f)
        assertEquals(1f, TransitionMath.layer(PlanTransitionKind.FADE_COLOUR, spec(PlanTransitionKind.FADE_COLOUR), 2_000_000).alpha, 1e-3f)
        val flash = TransitionMath.layer(PlanTransitionKind.FLASH, spec(PlanTransitionKind.FLASH), 2_000_000)
        assertEquals(LayerSource.WHITE, flash.source)
        assertEquals(1f, flash.alpha, 1e-3f)
    }

    @Test
    fun zoomIsUnscaledAtTheJoinAndSlideLandsOnIt() {
        val k = PlanTransitionKind.ZOOM
        assertEquals(1f - TransitionMath.ZOOM_AMOUNT, at(k, 0.0).scale, 1e-3f)
        assertEquals(1f, TransitionMath.layer(k, spec(k), 1_999_999).scale, 1e-2f)
        assertEquals(1f + TransitionMath.ZOOM_AMOUNT, TransitionMath.layer(k, spec(k), 2_199_999).scale, 1e-2f)
        val s = PlanTransitionKind.SLIDE_PUSH
        assertEquals(2f, at(s, 0.0).offsetX, 1e-3f)
        assertEquals(1f, at(s, 0.25).offsetX, 1e-3f)
        assertEquals(0f, TransitionMath.layer(s, spec(s), 1_999_999).offsetX, 1e-2f)
        assertEquals(LayerSource.NONE, TransitionMath.layer(s, spec(s), 2_000_000).source)
    }

    @Test
    fun heldFramesComeFromInsideTheirOwnShots() {
        val a = PlanSegment("a", "c", 1000, 3000, crop)
        val b = PlanSegment("b", "c", 7000, 7050, crop)
        val item = TransitionItem(spec(PlanTransitionKind.CROSS_DISSOLVE), a, b)
        val last = TransitionMath.sourceTimeUs(item, LayerSource.OUTGOING_LAST)!!
        val first = TransitionMath.sourceTimeUs(item, LayerSource.INCOMING_FIRST)!!
        assertTrue(last in 1_000_000..3_000_000)
        assertTrue(first in 7_000_000..7_050_000)
        assertEquals(null, TransitionMath.sourceTimeUs(item, LayerSource.BLACK))
    }

    @Test
    fun itemsPairEachTransitionWithItsNextSegmentAndPlainPlansHaveNone() {
        val s0 = PlanSegment("a", "c", 0, 2000, crop, PlanTransitionSpec(PlanTransitionKind.FLASH, 2_000_000, 200_000))
        val s1 = PlanSegment("b", "c", 3000, 5000, crop)
        val items = TransitionMath.items(listOf(s0, s1))
        assertEquals(1, items.size)
        assertEquals("b", items[0].incoming.id)
        assertTrue(TransitionMath.items(listOf(s1, s1)).isEmpty())
        assertEquals(0, TransitionMath.activeIndex(items, 2_000_000))
        assertEquals(-1, TransitionMath.activeIndex(items, 1_000_000))
        assertEquals(0, TransitionMath.upcomingIndex(items, 1_500_000))
    }

    @Test
    fun framingFillsOrFitsCentred() {
        val fill = TransitionMath.framing(1920f, 1080f, 1080f, 1920f, fill = true)
        assertEquals(1920f, fill.height, 1e-2f)
        assertEquals(-1166.667f, fill.left, 1e-2f)
        val fit = TransitionMath.framing(1920f, 1080f, 1080f, 1920f, fill = false)
        assertEquals(1080f, fit.width, 1e-2f)
        assertEquals(656.25f, fit.top, 1e-2f)
    }
}
