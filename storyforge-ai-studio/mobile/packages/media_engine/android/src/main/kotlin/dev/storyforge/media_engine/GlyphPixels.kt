package dev.storyforge.media_engine

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** A picture as ARGB ints, row by row. Pure data, so the measures below run in plain JVM tests. */
internal class Raster(val w: Int, val h: Int, val px: IntArray) {
    fun at(x: Int, y: Int): Int = px[y * w + x]
}

/** A pixel rectangle; [r] and [b] are exclusive. */
internal class PxRect(val l: Int, val t: Int, val r: Int, val b: Int) {
    val w: Int get() = r - l
    val h: Int get() = b - t

    fun clipTo(raster: Raster) = PxRect(max(0, l), max(0, t), min(raster.w, r), min(raster.h, b))
    fun grow(by: Int) = PxRect(l - by, t - by, r + by, b + by)
}

/**
 * What the pixels under one subtitle say about its look. Colours are opaque ARGB; the recognised
 * words themselves are never needed here, only where the glyphs are.
 */
internal class GlyphLook(
    /** none | block | bubble */
    val boxKind: String,
    val boxColor: Int?,
    /** Outline colour, or null when the glyphs have no outline. */
    val outlineColor: Int?,
    /** Colour of the extruded layers, or null when the glyphs are flat. */
    val depthColor: Int?,
    val gradient: Boolean,
    /** Fill colour (the top colour when there is a gradient). */
    val textColor: Int?,
    /** Share of the text rectangle covered by the glyph fill, 0..1. */
    val fillRatio: Double,
    /** The rectangle inside a box that the recogniser's rectangle reached, where the glyphs are; else null. */
    val glyphRect: PxRect? = null,
)

/** The fill colour of one word and the height in pixels of the rows its fill covers (0 when unknown). */
internal class WordInk(val color: Int?, val heightPx: Int)

/**
 * Pixel measures for the Subtitle_Features that need colour: text colour, outline, box (block or
 * bubble), gradient and 3D depth. All pure functions over a [Raster]. They are heuristics tuned
 * for the 19 StoryForge presets and look at one frame at a time.
 */
internal object GlyphPixels {
    /** A pixel counts as glyph when its colour is this far (sum of channel differences) from the background. */
    const val FG_DIST = 90

    /** Pixels closer than this to a cluster centre belong to the cluster. */
    const val CLUSTER_DIST = 70

    /**
     * A second colour whose distances to the fill and to the background add up to at most this
     * times the fill-to-background distance lies between the two: an anti-aliased edge, not an outline.
     */
    const val BLEND_SLACK = 1.15

    /** Fewer glyph pixels than this and no colour is reported. */
    const val MIN_FG = 12

    /** A word fill this close to the box colour is the box, read as fill because the ring left the box. */
    const val BOX_AS_FILL = 60

    /** A luma step this big between two rows (or columns) counts towards a box edge. */
    const val EDGE_STEP = 8

    /** Share of the strip that must step the same way for the line to be a box edge. */
    const val EDGE_CONSISTENCY = 0.8

    /**
     * Colour of the glyph fill under [text], or null when it cannot be told. Used per word.
     * [background], when known (the colour of an opaque box behind the line), replaces the ring
     * around the word: a word near the box edge has a ring half outside the box.
     */
    fun fillColour(r: Raster, text: PxRect, background: Int? = null): Int? = wordAnalysis(r, text, background).textColor

    /** Fill colour and fill height of one word; [background] as in [fillColour]. */
    fun wordInk(r: Raster, text: PxRect, background: Int? = null): WordInk {
        val a = wordAnalysis(r, text, background)
        return WordInk(a.textColor, a.fillHeightPx)
    }

    /** Everything measurable under [text], including the box behind it. */
    fun measure(r: Raster, text: PxRect): GlyphLook {
        val rect = text.clipTo(r)
        if (rect.w < 4 || rect.h < 4) return empty()
        val box = detectBox(r, rect)
        // A box that fills the rectangle would be read as glyph fill, so measure inside it.
        val inner: PxRect? = when {
            box == null || !box.enclosed -> null
            box.bounds != null -> {
                val pad = max(3, box.bounds.h / 6)
                PxRect(box.bounds.l + pad, box.bounds.t + pad, box.bounds.r - pad, box.bounds.b - pad)
            }
            else -> {
                val pad = max(3, rect.h / 6)
                PxRect(rect.l + pad, rect.t + pad, rect.r - pad, rect.b - pad)
            }
        }
        val glyphRect = inner?.takeIf { it.w >= 4 && it.h >= 4 }
        val look = analyse(r, glyphRect ?: rect)
        return GlyphLook(
            boxKind = box?.kind ?: "none",
            boxColor = box?.color,
            outlineColor = look.outlineColor,
            depthColor = look.depthColor,
            gradient = look.gradient,
            textColor = look.textColor,
            fillRatio = look.fillRatio,
            glyphRect = if (box?.bounds != null) glyphRect else null,
        )
    }

    /** Spread between the largest and smallest channel: 0 for greys, large for saturated colours. */
    fun chroma(c: Int): Int {
        val rr = (c shr 16) and 255
        val gg = (c shr 8) and 255
        val bb = c and 255
        return max(rr, max(gg, bb)) - min(rr, min(gg, bb))
    }

    private fun empty() = GlyphLook("none", null, null, null, false, null, 0.0)

    // ---------------------------------------------------------------- colour helpers

    fun l1(a: Int, b: Int): Int =
        abs(((a shr 16) and 255) - ((b shr 16) and 255)) +
            abs(((a shr 8) and 255) - ((b shr 8) and 255)) +
            abs((a and 255) - (b and 255))

    fun luma(c: Int): Int = (299 * ((c shr 16) and 255) + 587 * ((c shr 8) and 255) + 114 * (c and 255)) / 1000

    private fun rgb(r: Int, g: Int, b: Int): Int = (0xFF shl 24) or (r.coerceIn(0, 255) shl 16) or
        (g.coerceIn(0, 255) shl 8) or b.coerceIn(0, 255)

    /** Per-channel median of [colours]; null when empty. */
    fun medianColour(colours: List<Int>): Int? {
        if (colours.isEmpty()) return null
        fun ch(shift: Int) = colours.map { (it shr shift) and 255 }.sorted()[colours.size / 2]
        return rgb(ch(16), ch(8), ch(0))
    }

    // ---------------------------------------------------------------- box

    internal class BoxFind(val kind: String, val color: Int, val enclosed: Boolean = false, val bounds: PxRect? = null)

    /**
     * A box is a straight edge, parallel to the text, on both the top and the bottom side (or on
     * one side when the text sits against the frame edge), at similar distances. Edges are found
     * from luma steps shared by most of the strip, so a see-through box over video counts too.
     */
    fun detectBox(r: Raster, t: PxRect): BoxFind? {
        val h = t.h
        val maxExt = max(6, h)
        val top = edgeOffset(r, t, TOP, maxExt)
        val bottom = edgeOffset(r, t, BOTTOM, maxExt)
        val roomAbove = t.t - maxExt - 2 >= 0
        val roomBelow = t.b + maxExt + 2 <= r.h
        val ok = (top >= 0 && bottom >= 0 && abs(top - bottom) <= max(4, (0.6 * h).roundToInt())) ||
            (top >= 0 && !roomBelow) || (bottom >= 0 && !roomAbove)
        if (!ok) return detectEnclosed(r, t) ?: detectLoose(r, t)
        val kTop = if (top >= 0) top else bottom
        val kBottom = if (bottom >= 0) bottom else top

        // Colour of the band between the text and the edges (rows only, text width).
        val band = ArrayList<Int>()
        val xs = max(0, t.l)
        val xe = min(r.w, t.r)
        for (k in 2..kTop) {
            val y = t.t - k
            if (y < 0) break
            for (x in xs until xe step 2) band += r.at(x, y)
        }
        for (k in 2..kBottom) {
            val y = t.b - 1 + k
            if (y >= r.h) break
            for (x in xs until xe step 2) band += r.at(x, y)
        }
        val colour = medianColour(band) ?: return null
        val uniform = band.count { l1(it, colour) <= 45 } >= 0.8 * band.size
        val boxColor = if (uniform) colour else ((0xB8 shl 24) or (colour and 0xFFFFFF))

        // Corners: a bubble is round, so the corner pixels of the box rectangle are outside it.
        val left = edgeOffset(r, t, LEFT, max(8, 2 * h))
        val right = edgeOffset(r, t, RIGHT, max(8, 2 * h))
        var kind = "block"
        if (left >= 0 && right >= 0) {
            val x0 = t.l - left + 1
            val x1 = t.r - 1 + right - 1
            val y0 = t.t - kTop + 1
            val y1 = t.b - 1 + kBottom - 1
            val inset = 2
            var inside = 0
            for ((cx, cy) in listOf(x0 + inset to y0 + inset, x1 - inset to y0 + inset, x0 + inset to y1 - inset, x1 - inset to y1 - inset)) {
                if (cx in 0 until r.w && cy in 0 until r.h && l1(r.at(cx, cy), colour) <= 60) inside++
            }
            if (inside < 3) kind = "bubble"
        }
        return BoxFind(kind, boxColor)
    }

    /**
     * A box the recogniser's text rectangle already covers (a light box with dark glyphs is read
     * as one block): the edges sit within a pixel or two of the rectangle border, on all four
     * sides. Returns the box and the rectangle inside it that holds the glyphs.
     */
    internal fun detectEnclosed(r: Raster, t: PxRect): BoxFind? {
        val top = edgeOffset(r, t, TOP, 1, -2)
        val bottom = edgeOffset(r, t, BOTTOM, 1, -2)
        val left = edgeOffset(r, t, LEFT, 1, -2)
        val right = edgeOffset(r, t, RIGHT, 1, -2)
        if (top == NOT_FOUND || bottom == NOT_FOUND || left == NOT_FOUND || right == NOT_FOUND) return null
        val ys = listOf(t.t - top + 3, t.b - 1 + bottom - 3)
        val band = ArrayList<Int>()
        for (y in ys) {
            if (y !in 0 until r.h) continue
            for (x in max(0, t.l) until min(r.w, t.r) step 2) band += r.at(x, y)
        }
        val colour = medianColour(band) ?: return null
        if (band.count { l1(it, colour) <= 45 } < 0.8 * band.size) return null
        return BoxFind("block", colour, enclosed = true)
    }

    /**
     * A box whose edges lie a few pixels inside or outside the recogniser's rectangle (it often
     * grows or shifts by a few pixels around a light box). All four edges must be found within a
     * quarter of the rectangle height inside to its full height outside, and the band just inside
     * the top and bottom edges must be one colour.
     */
    internal fun detectLoose(r: Raster, t: PxRect): BoxFind? {
        val h = t.h
        val inside = -max(3, h / 4)
        val top = edgeOffset(r, t, TOP, max(6, h / 2), inside)
        val bottom = edgeOffset(r, t, BOTTOM, max(6, h / 2), inside)
        val left = edgeOffset(r, t, LEFT, max(8, h), inside)
        val right = edgeOffset(r, t, RIGHT, max(8, h), inside)
        if (top == NOT_FOUND || bottom == NOT_FOUND || left == NOT_FOUND || right == NOT_FOUND) return null
        val bounds = PxRect(t.l - left, t.t - top, t.r + right, t.b + bottom)
        if (bounds.w < 8 || bounds.h < 8) return null
        val band = ArrayList<Int>()
        for (y in listOf(bounds.t + 2, bounds.b - 3)) {
            if (y !in 0 until r.h) continue
            for (x in max(0, bounds.l + 3) until min(r.w, bounds.r - 3) step 2) band += r.at(x, y)
        }
        val colour = medianColour(band) ?: return null
        if (band.count { l1(it, colour) <= 45 } < 0.8 * band.size) return null
        return BoxFind("block", colour, enclosed = true, bounds = bounds)
    }

    private const val NOT_FOUND = Int.MIN_VALUE
    private const val TOP = 0
    private const val BOTTOM = 1
    private const val LEFT = 2
    private const val RIGHT = 3

    /**
     * Distance in pixels from the text edge to the first line of luma steps shared by at least
     * [EDGE_CONSISTENCY] of the strip beside the text, or -1.
     */
    private fun edgeOffset(r: Raster, t: PxRect, side: Int, maxExt: Int, minExt: Int = 2): Int {
        for (k in minExt..maxExt) {
            var pos = 0
            var neg = 0
            var n = 0
            val horizontal = side == TOP || side == BOTTOM
            // Side edges use the middle half of the text height, so rounded corners do not hide them.
            val from = if (horizontal) max(0, t.l) else max(0, t.t + t.h / 4)
            val to = if (horizontal) min(r.w, t.r) else min(r.h, t.b - t.h / 4)
            if (to <= from) return NOT_FOUND
            for (i in from until to) {
                val inX: Int
                val inY: Int
                val outX: Int
                val outY: Int
                when (side) {
                    TOP -> { inX = i; inY = t.t - k; outX = i; outY = t.t - k - 1 }
                    BOTTOM -> { inX = i; inY = t.b - 1 + k; outX = i; outY = t.b + k }
                    LEFT -> { inX = t.l - k; inY = i; outX = t.l - k - 1; outY = i }
                    else -> { inX = t.r - 1 + k; inY = i; outX = t.r + k; outY = i }
                }
                if (outX !in 0 until r.w || outY !in 0 until r.h || inX !in 0 until r.w || inY !in 0 until r.h) return NOT_FOUND
                val d = luma(r.at(outX, outY)) - luma(r.at(inX, inY))
                n++
                if (d >= EDGE_STEP) pos++ else if (d <= -EDGE_STEP) neg++
            }
            if (max(pos, neg) >= EDGE_CONSISTENCY * n) return k
        }
        return NOT_FOUND
    }

    // ---------------------------------------------------------------- glyph colours

    private class Cluster(val index: Int, val centre: Int) {
        var count = 0
        var sumY = 0L
        val open = IntArray(4) // pixels with background D px away: up, down, left, right
        val meanY: Double get() = if (count == 0) 0.0 else sumY.toDouble() / count
        fun exposure(dir: Int): Double = if (count == 0) 0.0 else open[dir].toDouble() / count
        val totalExposure: Double get() = (0 until 4).sumOf { exposure(it) } / 4.0
    }

    private class Analysis(
        val textColor: Int?,
        val outlineColor: Int?,
        val depthColor: Int?,
        val gradient: Boolean,
        val fillRatio: Double,
        val fillHeightPx: Int = 0,
    )

    /** The word read against its own ring; when that reads the box itself as the fill, again against [background]. */
    private fun wordAnalysis(r: Raster, text: PxRect, background: Int?): Analysis {
        val a = analyse(r, text)
        if (background == null || a.textColor == null || l1(a.textColor, background) > BOX_AS_FILL) return a
        return analyse(r, text, background)
    }

    /** The box colour to use as word background: only an opaque, one-colour box. */
    fun wordBackground(look: GlyphLook): Int? {
        val c = look.boxColor ?: return null
        return if (look.boxKind != "none" && (c ushr 24) == 0xFF) c else null
    }

    private fun analyse(r: Raster, text: PxRect, background: Int? = null): Analysis {
        val none = Analysis(null, null, null, false, 0.0)
        val rect = text.clipTo(r)
        if (rect.w < 2 || rect.h < 2) return none
        val grow = max(2, (0.10 * rect.h).roundToInt())
        val region = rect.grow(grow).clipTo(r)
        val rw = region.w
        val rh = region.h

        // Background: median of a thin ring a little outside the glyph rectangle.
        val off = max(3, (0.12 * rect.h).roundToInt())
        val ring = ArrayList<Int>()
        val outer = rect.grow(off + 2)
        val inner = rect.grow(off)
        val ox0 = max(0, outer.l)
        val oy0 = max(0, outer.t)
        val ox1 = min(r.w, outer.r)
        val oy1 = min(r.h, outer.b)
        for (y in oy0 until oy1) {
            for (x in ox0 until ox1) {
                if (x in inner.l until inner.r && y in inner.t until inner.b) continue
                if (((x + y) and 1) == 0) ring += r.at(x, y)
            }
        }
        val bg = background ?: medianColour(ring) ?: r.at(rect.l, rect.t)

        val fg = BooleanArray(rw * rh)
        var fgCount = 0
        for (y in 0 until rh) {
            for (x in 0 until rw) {
                if (l1(r.at(region.l + x, region.t + y), bg) > FG_DIST) {
                    fg[y * rw + x] = true
                    fgCount++
                }
            }
        }
        if (fgCount < MIN_FG) return none

        val clusterOf = IntArray(rw * rh) { -1 }
        val clusters = ArrayList<Cluster>()
        for (round in 0 until 3) {
            val bins = IntArray(4096)
            val sums = LongArray(4096 * 3)
            var left = 0
            for (i in fg.indices) {
                if (!fg[i] || clusterOf[i] >= 0) continue
                val c = r.at(region.l + i % rw, region.t + i / rw)
                val bin = (((c shr 20) and 15) shl 8) or (((c shr 12) and 15) shl 4) or ((c shr 4) and 15)
                bins[bin]++
                sums[bin * 3] += ((c shr 16) and 255).toLong()
                sums[bin * 3 + 1] += ((c shr 8) and 255).toLong()
                sums[bin * 3 + 2] += (c and 255).toLong()
                left++
            }
            var best = 0
            for (b in bins.indices) if (bins[b] > bins[best]) best = b
            if (bins[best] < max(MIN_FG, (0.08 * fgCount).toInt())) break
            val centre = rgb(
                (sums[best * 3] / bins[best]).toInt(),
                (sums[best * 3 + 1] / bins[best]).toInt(),
                (sums[best * 3 + 2] / bins[best]).toInt(),
            )
            val cl = Cluster(round, centre)
            for (i in fg.indices) {
                if (!fg[i] || clusterOf[i] >= 0) continue
                if (l1(r.at(region.l + i % rw, region.t + i / rw), centre) <= CLUSTER_DIST) clusterOf[i] = round
            }
            clusters += cl
            if (left <= 0) break
        }
        if (clusters.isEmpty()) return none

        // How exposed each cluster is to the background, in each direction, D pixels away.
        val d = max(2, ceil(0.10 * rect.h).toInt())
        fun open(x: Int, y: Int): Boolean = x !in 0 until rw || y !in 0 until rh || !fg[y * rw + x]
        for (y in 0 until rh) {
            for (x in 0 until rw) {
                val ci = clusterOf[y * rw + x]
                if (ci < 0) continue
                val c = clusters[ci]
                c.count++
                c.sumY += y
                if (open(x, y - d)) c.open[0]++
                if (open(x, y + d)) c.open[1]++
                if (open(x - d, y)) c.open[2]++
                if (open(x + d, y)) c.open[3]++
            }
        }
        val used = clusters.filter { it.count > 0 }
        if (used.isEmpty()) return none

        // The fill is the biggest cluster, unless a nearly-as-big cluster is much less exposed
        // above and below (then the biggest is a thick outline around it).
        fun vertical(c: Cluster) = (c.exposure(0) + c.exposure(1)) / 2.0
        var main = used.maxByOrNull { it.count }!!
        val shielded = used.filter { it !== main && it.count >= 0.4 * main.count && vertical(it) + 0.08 < vertical(main) }
            .minByOrNull { vertical(it) }
        if (shielded != null) main = shielded
        var outline: Cluster? = null
        var depth: Cluster? = null
        val fillLike = ArrayList<Cluster>()
        fillLike += main
        for (c in used) {
            if (c === main) continue
            // Anti-aliased edges of thin strokes (Devanagari, light weights) are a mix of fill and
            // background: exposed on all sides like an outline, but their colour lies between the two.
            val edgeBlend = l1(c.centre, main.centre) + l1(c.centre, bg) <= BLEND_SLACK * l1(main.centre, bg)
            if (!edgeBlend && c.exposure(0) >= 0.12 && c.exposure(1) >= 0.12 &&
                c.exposure(0) + c.exposure(1) >= main.exposure(0) + main.exposure(1) + 0.15
            ) {
                if (outline == null || c.count > outline.count) outline = c
            } else if (c.exposure(1) >= 0.25 && c.exposure(0) < 0.1 && c.meanY > main.meanY &&
                c.count >= 0.15 * main.count && depthThickness(clusterOf, rw, rh, c.index, main.index) >= 0.06 * rect.h
            ) {
                if (depth == null || c.count > depth.count) depth = c
            } else if (abs(vertical(c) - vertical(main)) < 0.15) {
                fillLike += c
            }
        }

        // Gradient: the fill colour changes from the top of the glyphs to the bottom, and not from left to right.
        val fillIdx = fillLike.map { it.index }.toSet()
        val topBand = ArrayList<Int>()
        val bottomBand = ArrayList<Int>()
        val leftHalf = ArrayList<Int>()
        val rightHalf = ArrayList<Int>()
        var fillPixels = 0
        var fillTop = rh
        var fillBottom = -1
        for (y in 0 until rh) {
            for (x in 0 until rw) {
                val ci = clusterOf[y * rw + x]
                if (ci < 0 || ci !in fillIdx) continue
                fillPixels++
                if (y < fillTop) fillTop = y
                if (y > fillBottom) fillBottom = y
                val c = r.at(region.l + x, region.t + y)
                if (y < 0.4 * rh) topBand += c else if (y >= 0.6 * rh) bottomBand += c
                if (x < rw / 2) leftHalf += c else rightHalf += c
            }
        }
        var gradient = false
        var textColour: Int = main.centre
        if (topBand.size >= MIN_FG && bottomBand.size >= MIN_FG) {
            val top = medianColour(topBand)!!
            val bottom = medianColour(bottomBand)!!
            val l = medianColour(leftHalf)
            val rr = medianColour(rightHalf)
            val sideways = if (l != null && rr != null) l1(l, rr) else 0
            if (l1(top, bottom) > 60 && sideways < 70) {
                gradient = true
                textColour = top
            }
        }
        val depthColour = depth?.centre ?: extrusionColour(r, rect, bg, fillLike.map { it.centre })
        return Analysis(
            textColor = textColour,
            outlineColor = outline?.centre,
            depthColor = depthColour,
            gradient = gradient,
            fillRatio = fillPixels.toDouble() / (rect.w.toDouble() * rect.h),
            fillHeightPx = if (fillBottom >= fillTop) fillBottom - fillTop + 1 else 0,
        )
    }

    /**
     * Extruded (3D) text that the cluster test misses because its layers are the same dark colour
     * as an outline: the non-fill pixels hug the fill more on the lower and right sides than on the
     * upper and left sides (a flat outline is even all round). Looks up to half the text height
     * beyond the glyphs. Returns the colour of the lower layer, or null when the text is flat.
     */
    private fun extrusionColour(r: Raster, rect: PxRect, bg: Int, fills: List<Int>): Int? {
        val cap = max(2, rect.h / 2)
        val area = rect.grow(cap).clipTo(r)
        fun fill(x: Int, y: Int): Boolean {
            val c = r.at(x, y)
            return l1(c, bg) > FG_DIST && fills.any { l1(c, it) <= CLUSTER_DIST }
        }
        fun dark(x: Int, y: Int): Boolean {
            val c = r.at(x, y)
            return l1(c, bg) > FG_DIST && fills.none { l1(c, it) <= CLUSTER_DIST }
        }
        var runs = 0
        var up = 0L
        var down = 0L
        val below = ArrayList<Int>()
        for (x in max(area.l, rect.l) until min(area.r, rect.r)) {
            var y = rect.t
            while (y < rect.b) {
                if (!fill(x, y)) { y++; continue }
                var yy = y
                while (yy < area.b && fill(x, yy)) yy++
                var u = 0
                while (u < cap && y - 1 - u >= area.t && dark(x, y - 1 - u)) u++
                var d = 0
                while (d < cap && yy + d < area.b && dark(x, yy + d)) {
                    if (below.size < 400) below += r.at(x, yy + d)
                    d++
                }
                up += u
                down += d
                runs++
                y = yy
            }
        }
        if (runs < 12) return null
        var rn = 0
        var left = 0L
        var right = 0L
        for (y in rect.t until rect.b) {
            var x = rect.l
            while (x < rect.r) {
                if (!fill(x, y)) { x++; continue }
                var xx = x
                while (xx < area.r && fill(xx, y)) xx++
                var l = 0
                while (l < cap && x - 1 - l >= area.l && dark(x - 1 - l, y)) l++
                var rr = 0
                while (rr < cap && xx + rr < area.r && dark(xx + rr, y)) rr++
                left += l
                right += rr
                rn++
                x = xx
            }
        }
        if (rn < 12) return null
        val vertical = (down - up).toDouble() / runs
        val horizontal = (right - left).toDouble() / rn
        // A drop shadow only falls downwards; an extrusion goes down and to the right.
        return if (vertical >= max(1.0, 0.012 * rect.h) && horizontal >= max(0.7, 0.01 * rect.h)) medianColour(below) else null
    }

    /** Mean height, in pixels, of the depth cluster's vertical runs under fill pixels. */
    private fun depthThickness(clusterOf: IntArray, w: Int, h: Int, depth: Int, fill: Int): Double {
        var runs = 0
        var total = 0
        for (x in 0 until w) {
            var y = 0
            while (y < h) {
                if (clusterOf[y * w + x] == fill) {
                    var yy = y
                    while (yy < h && clusterOf[yy * w + x] == fill) yy++
                    var run = 0
                    while (yy + run < h && clusterOf[(yy + run) * w + x] == depth) run++
                    if (run > 0) {
                        runs++
                        total += run
                    }
                    y = yy + run
                } else {
                    y++
                }
            }
        }
        return if (runs == 0) 0.0 else total.toDouble() / runs
    }
}
