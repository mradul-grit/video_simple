package dev.storyforge.media_engine

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** GlyphPixels on drawn pictures: text colour, outline, depth, gradient and box (block or bubble). */
class GlyphPixelsTest {
    private val bg = 0xFF6496C8.toInt()
    private val white = 0xFFFFFFFF.toInt()
    private val black = 0xFF000000.toInt()
    private val yellow = 0xFFFFD43B.toInt()

    private class Canvas(val w: Int, val h: Int, fill: Int) {
        val px = IntArray(w * h) { fill }
        fun rect(x0: Int, y0: Int, x1: Int, y1: Int, c: Int) {
            for (y in y0 until y1) for (x in x0 until x1) if (x in 0 until w && y in 0 until h) px[y * w + x] = c
        }
        fun raster() = Raster(w, h, px)
    }

    /** Twelve letter-like bars, 8 px wide, 30 px tall, every 20 px, from (40, 40). */
    private val barX = (0 until 12).map { 40 + it * 20 }
    private val textRect = PxRect(40, 40, 40 + 11 * 20 + 8, 70)

    private fun bars(c: Canvas, color: Int, dy: Int = 0, pad: Int = 0) {
        for (x in barX) c.rect(x - pad, 40 + dy - pad, x + 8 + pad, 70 + dy + pad, color)
    }

    @Test
    fun plainTextHasItsColourAndNothingElse() {
        val c = Canvas(320, 120, bg)
        bars(c, yellow)
        val look = GlyphPixels.measure(c.raster(), textRect)
        assertEquals(yellow, look.textColor)
        assertNull(look.outlineColor)
        assertNull(look.depthColor)
        assertFalse(look.gradient)
        assertEquals("none", look.boxKind)
        assertTrue(look.fillRatio in 0.2..0.5)
    }

    @Test
    fun outlineIsFoundWithItsColour() {
        val c = Canvas(320, 120, bg)
        bars(c, black, pad = 4)
        bars(c, white)
        val look = GlyphPixels.measure(c.raster(), textRect)
        assertEquals(white, look.textColor)
        assertEquals(black, look.outlineColor)
        assertNull(look.depthColor)
    }

    @Test
    fun antiAliasedEdgesAreNotAnOutline() {
        // Thin strokes on a dark wall: a ring halfway between the white fill and the wall.
        val wall = 0xFF2B2E37.toInt()
        val c = Canvas(320, 120, wall)
        bars(c, 0xFF95969B.toInt(), pad = 4)
        bars(c, white)
        val look = GlyphPixels.measure(c.raster(), textRect)
        assertEquals(white, look.textColor)
        assertNull(look.outlineColor)
    }

    @Test
    fun extrudedLayersBelowTheGlyphsAreDepth() {
        val c = Canvas(320, 120, bg)
        val brown = 0xFF7A2E0E.toInt()
        bars(c, brown, dy = 7)
        bars(c, white)
        val look = GlyphPixels.measure(c.raster(), PxRect(40, 40, 40 + 11 * 20 + 8, 77))
        assertEquals(white, look.textColor)
        assertEquals(brown, look.depthColor)
        assertNull(look.outlineColor)
    }

    @Test
    fun aThinShadowIsNotDepth() {
        val c = Canvas(320, 120, bg)
        bars(c, 0xFF202020.toInt(), dy = 2)
        bars(c, white)
        val look = GlyphPixels.measure(c.raster(), PxRect(40, 40, 40 + 11 * 20 + 8, 72))
        assertNull(look.depthColor)
    }

    @Test
    fun topToBottomColourChangeIsAGradient() {
        val c = Canvas(320, 120, bg)
        for (y in 40 until 70) {
            val f = (y - 40) / 29.0
            val g = (0xE2 + (0x6A - 0xE2) * f).toInt()
            val b = (0x59 + (0x3D - 0x59) * f).toInt()
            val col = (0xFF shl 24) or (0xFF shl 16) or (g shl 8) or b
            for (x in barX) c.rect(x, y, x + 8, y + 1, col)
        }
        val look = GlyphPixels.measure(c.raster(), textRect)
        assertTrue(look.gradient)
    }

    @Test
    fun aBlackBlockBehindTheTextIsABlock() {
        val c = Canvas(320, 120, bg)
        c.rect(24, 30, 296, 80, black)
        bars(c, white)
        val look = GlyphPixels.measure(c.raster(), textRect)
        assertEquals("block", look.boxKind)
        assertNotNull(look.boxColor)
        assertTrue(GlyphPixels.l1(look.boxColor!!, black) < 40)
    }

    @Test
    fun aRoundedBoxIsABubble() {
        val c = Canvas(320, 120, bg)
        val l = 24
        val t = 30
        val r = 296
        val b = 80
        val radius = 14
        c.rect(l, t, r, b, white)
        // Round the four corners back to the background.
        for ((cx, cy, sx, sy) in listOf(
            listOf(l + radius, t + radius, -1, -1), listOf(r - radius - 1, t + radius, 1, -1),
            listOf(l + radius, b - radius - 1, -1, 1), listOf(r - radius - 1, b - radius - 1, 1, 1),
        )) {
            for (dy in 0..radius) for (dx in 0..radius) {
                val x = cx + sx * dx
                val y = cy + sy * dy
                if (dx * dx + dy * dy > radius * radius) c.rect(x, y, x + 1, y + 1, bg)
            }
        }
        bars(c, black)
        val look = GlyphPixels.measure(c.raster(), textRect)
        assertEquals("bubble", look.boxKind)
    }

    @Test
    fun aLightBoxThatTheTextRectangleFillsIsABoxAndTheGlyphsKeepTheirColour() {
        val dark = 0xFF141414.toInt()
        val c = Canvas(320, 120, 0xFF2B2F36.toInt())
        c.rect(30, 30, 290, 80, white)
        bars(c, dark)
        val look = GlyphPixels.measure(c.raster(), PxRect(30, 30, 290, 80))
        assertEquals("block", look.boxKind)
        assertTrue(GlyphPixels.l1(look.boxColor!!, white) < 40)
        assertTrue(GlyphPixels.l1(look.textColor!!, dark) < 60)
    }

    @Test
    fun aFaintBoxOverADarkWallIsStillABox() {
        val wall = 0xFF3A3A3A.toInt()
        val faint = 0xFF242424.toInt() // black at 40% over the wall: a luma step of about 22
        val c = Canvas(320, 120, wall)
        c.rect(24, 30, 296, 80, faint)
        bars(c, white)
        assertEquals("block", GlyphPixels.measure(c.raster(), textRect).boxKind)
    }

    @Test
    fun textOnAPlainWallHasNoBox() {
        val c = Canvas(320, 120, bg)
        bars(c, white)
        assertEquals("none", GlyphPixels.measure(c.raster(), textRect).boxKind)
    }

    @Test
    fun nothingDrawnGivesNoColour() {
        val c = Canvas(320, 120, bg)
        assertNull(GlyphPixels.fillColour(c.raster(), textRect))
    }

    @Test
    fun extrusionTheSameDarkColourAsTheOutlineStillCountsAsDepth() {
        // Bars every 30 px with a 3 px black outline, plus a black layer pushed 3 px down and right.
        val c = Canvas(440, 140, bg)
        val xs = (0 until 12).map { 40 + it * 30 }
        for (x in xs) c.rect(x, 53, x + 14, 86, black)
        for (x in xs) c.rect(x - 3, 47, x + 11, 83, black)
        for (x in xs) c.rect(x, 50, x + 8, 80, white)
        val look = GlyphPixels.measure(c.raster(), PxRect(40, 50, 40 + 11 * 30 + 8, 80))
        assertEquals(white, look.textColor)
        assertNotNull(look.depthColor)
    }

    @Test
    fun aPlainOutlineIsNotDepth() {
        val c = Canvas(320, 120, bg)
        bars(c, black, pad = 4)
        bars(c, white)
        assertNull(GlyphPixels.measure(c.raster(), textRect).depthColor)
    }

    @Test
    fun aBoxWhoseEdgesLieOnBothSidesOfTheRectangleIsFound() {
        // White box from y 91 to 140 around dark text, but the recogniser's rectangle starts 9 px
        // above the box and stops 5 px above its bottom edge.
        val c = Canvas(320, 200, 0xFF2A2D36.toInt())
        c.rect(30, 91, 290, 140, white)
        val ink = 0xFF141414.toInt()
        for (x in barX.take(10)) c.rect(x, 102, x + 8, 128, ink)
        val rect = PxRect(36, 82, 285, 135)
        val look = GlyphPixels.measure(c.raster(), rect)
        assertEquals("block", look.boxKind)
        assertEquals(white, look.boxColor)
        assertEquals(ink, look.textColor)
        assertNotNull(look.glyphRect)
    }

    @Test
    fun fillHeightIsTheRowsOfTheFillOnly() {
        val c = Canvas(320, 120, bg)
        bars(c, black, pad = 4)
        bars(c, white)
        val ink = GlyphPixels.wordInk(c.raster(), PxRect(40, 40, 40 + 11 * 20 + 8, 70))
        assertEquals(white, ink.color)
        assertEquals(30, ink.heightPx)
    }

    @Test
    fun aSubtleExtrusionBeyondAThickOutlineStillCountsAsDepth() {
        // 4 px black outline all round, plus black layers reaching 6 px down and right.
        val c = Canvas(560, 200, bg)
        val xs = (0 until 12).map { 40 + it * 40 }
        for (x in xs) c.rect(x - 4, 46, x + 28, 124, black)
        for (x in xs) c.rect(x + 6, 56, x + 30, 126, black)
        for (x in xs) c.rect(x, 50, x + 24, 120, white)
        val look = GlyphPixels.measure(c.raster(), PxRect(40, 50, 40 + 11 * 40 + 24, 120))
        assertNotNull(look.depthColor)
    }

    @Test
    fun aWordNearTheBoxEdgeIsReadAgainstTheBoxColour() {
        // White box from y 90 to 180 on a dark frame; an orange word ends 12 px from the right edge.
        // The word rectangle is 4 px loose, so its background ring falls half outside the box.
        val dark = 0xFF2B2F36.toInt()
        val orange = 0xFFE8590C.toInt()
        val c = Canvas(400, 260, dark)
        c.rect(40, 90, 360, 180, white)
        for (x in (0 until 8).map { 220 + it * 16 }) c.rect(x, 105, x + 10, 166, orange)
        val word = PxRect(216, 101, 352, 171)
        assertEquals(orange, GlyphPixels.fillColour(c.raster(), word, white))
        // Without a box colour the same word keeps the ring-based reading.
        assertEquals(GlyphPixels.fillColour(c.raster(), word), GlyphPixels.fillColour(c.raster(), word, null))
    }
}
