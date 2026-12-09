package dev.storyforge.media_engine

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** TextAnalysis: scripts, headline/subtitle timeline, subtitle features, caps. */
class TextAnalysisTest {
    private val white = 0xFFFFFFFF.toInt()
    private val yellow = 0xFFFFD43B.toInt()

    private fun word(chars: Int = 4, x: Double = 0.1, h: Double = 0.04, cy: Double = 0.8, color: Int = white) =
        WordObs(NormBox(x, cy - h / 2, x + 0.1, cy + h / 2), chars, color)

    private fun blk(
        t: Double,
        sig: Int,
        cy: Double = 0.8,
        words: List<WordObs> = listOf(word(cy = cy), word(x = 0.3, cy = cy)),
        latin: Int = 8,
        upper: Int = 0,
        deva: Int = 0,
        other: Int = 0,
        emoji: Int = 0,
        label: Boolean = false,
        two: Boolean = false,
        left: Double = 0.1,
        h: Double = 0.05,
    ) = BlockObs(
        t, NormBox(left, cy - h / 2, left + 0.5, cy + h / 2), 1, words, sig, latin, upper, deva, other, emoji, label, two,
    )

    /** Twelve different subtitle lines, one per 0.4 s from [from]. */
    private fun subtitles(from: Double = 3.2, n: Int = 12, make: (Int, Double) -> BlockObs = { i, t -> blk(t, 100 + i) }) =
        (0 until n).map { make(it, from + it * 0.4) }

    // ------------------------------------------------------------------ scripts

    @Test
    fun scriptsAreCountedByLetter() {
        val latin = TextAnalysis.countLetters("Hello World 123 😀")
        assertEquals(10, latin.latin)
        assertEquals(2, latin.upperLatin)
        assertEquals(1, latin.emoji)
        val deva = TextAnalysis.countLetters("नमस्ते दुनिया")
        assertTrue(deva.devanagari > 5)
        assertEquals(0, deva.latin)
        assertEquals("devanagari", TextAnalysis.classifyScript(0, 9, 0))
        assertEquals("latin", TextAnalysis.classifyScript(9, 2, 0))
        assertEquals("other", TextAnalysis.classifyScript(2, 0, 8))
        assertNull(TextAnalysis.classifyScript(0, 0, 0))
        assertEquals(1, TextAnalysis.countLetters("привет").other.coerceAtMost(1))
    }

    @Test
    fun uppercaseNeedsEightyPercentOfLatinLetters() {
        assertEquals(true, TextAnalysis.isUppercase(80, 100))
        assertEquals(false, TextAnalysis.isUppercase(79, 100))
        assertNull(TextAnalysis.isUppercase(0, 0))
    }

    @Test
    fun devanagariModelIsKeptWhenAFifthOfTheLettersAreDevanagari() {
        assertTrue(TextAnalysis.useDevanagari(80, 20))
        assertFalse(TextAnalysis.useDevanagari(81, 19))
        assertFalse(TextAnalysis.useDevanagari(0, 0))
    }

    // ------------------------------------------------------------------ timeline

    @Test
    fun staticUpperTextInTheFirstThreeSecondsIsTheHeadline() {
        val head = (0..5).map { blk(0.4 + it * 0.4, sig = 7, cy = 0.25, h = 0.06) }
        val tl = TextAnalysis.classify(TextAnalysis.buildRuns(head + subtitles(), 0.4))
        assertNotNull(tl.headline)
        assertEquals(2.4, tl.headline!!.durationS, 1e-9)
        assertEquals(12, tl.subtitle.size)
        assertTrue(tl.keyPointRuns.isEmpty())
    }

    @Test
    fun staticTextLaterIsKeyPointText() {
        val key = (0..4).map { blk(8.0 + it * 0.4, sig = 9, cy = 0.3) }
        val tl = TextAnalysis.classify(TextAnalysis.buildRuns(key + subtitles(), 0.4))
        assertNull(tl.headline)
        assertEquals(1, tl.keyPointRuns.size)
    }

    @Test
    fun shortUpperTextIsNotAHeadline() {
        val blip = (0..1).map { blk(1.0 + it * 0.4, sig = 5, cy = 0.25) }
        val tl = TextAnalysis.classify(TextAnalysis.buildRuns(blip, 0.4))
        assertNull(tl.headline)
        assertTrue(tl.subtitle.isEmpty())
    }

    @Test
    fun aMovingHeadlineIsAnimatedText() {
        val moving = (0..5).map { blk(0.4 + it * 0.4, sig = 7, cy = 0.2 + it * 0.02) }
        assertTrue(TextAnalysis.classify(TextAnalysis.buildRuns(moving, 0.4)).animatedStatic)
        val still = (0..5).map { blk(0.4 + it * 0.4, sig = 7, cy = 0.25) }
        assertFalse(TextAnalysis.classify(TextAnalysis.buildRuns(still, 0.4)).animatedStatic)
    }

    @Test
    fun aMissedRecognitionDoesNotSplitAHeadline() {
        val head = listOf(0.4, 0.8, 1.6, 2.0, 2.4).map { blk(it, sig = 7, cy = 0.25) }
        assertEquals(1, TextAnalysis.buildRuns(head, 0.4).size)
    }

    // ------------------------------------------------------------------ subtitle features

    private fun timing(obs: List<BlockObs>): TimedText =
        TextAnalysis.measureTiming(TextAnalysis.classify(TextAnalysis.buildRuns(obs, 0.4)), 9.0 / 16.0)

    @Test
    fun fewSightingsAreNotSubtitles() {
        assertFalse(timing(subtitles(n = 3)).hasSubtitles)
        assertFalse(timing(listOf(blk(1.0, 1), blk(1.4, 1), blk(1.8, 1), blk(2.2, 1))).hasSubtitles)
    }

    @Test
    fun wordsAtOnceUppercaseAndPlacementAreMedians() {
        val t = timing(subtitles { i, tm -> blk(tm, 100 + i, cy = 0.7, upper = 8, words = List(3) { word(cy = 0.7) }) })
        assertTrue(t.hasSubtitles)
        assertEquals(3, t.wordsAtOnce)
        assertEquals(true, t.uppercase)
        assertEquals("latin", t.script)
        assertEquals(0.7, t.centreY!!, 1e-9)
        assertEquals(0.05, t.textHeightFrac!!, 1e-9)
    }

    @Test
    fun devanagariSubtitlesHaveNoUppercase() {
        val t = timing(subtitles { i, tm -> blk(tm, 100 + i, latin = 0, deva = 8) })
        assertEquals("devanagari", t.script)
        assertNull(t.uppercase)
    }

    @Test
    fun gateFlagsNeedEnoughSightings() {
        val on = timing(subtitles { i, tm -> blk(tm, 100 + i, label = i % 2 == 0, emoji = if (i % 3 == 0) 1 else 0, two = i < 6) })
        assertTrue(on.hasSpeakerName)
        assertTrue(on.hasEmoji)
        assertTrue(on.twoLanguages)
        val off = timing(subtitles { i, tm -> blk(tm, 100 + i, label = i == 0) })
        assertFalse(off.hasSpeakerName)
        assertFalse(off.hasEmoji)
        assertFalse(off.twoLanguages)
    }

    private fun coloured(t: Double, sig: Int, n: Int, marks: Set<Int>) =
        blk(t, sig, words = List(n) { word(x = 0.05 + it * 0.12, color = if (it in marks) yellow else white) })

    @Test
    fun oneWordMovingAlongTheLineIsSpoken() {
        val obs = (0 until 3).flatMap { line ->
            (0 until 3).map { w -> coloured(line * 1.2 + w * 0.4, 10 + line, 3, setOf(w)) }
        }
        assertEquals("spoken", TextAnalysis.highlightMode(obs))
    }

    @Test
    fun aGrowingColouredPrefixIsKaraoke() {
        val obs = (0 until 3).flatMap { line ->
            (0 until 4).map { w -> coloured(line * 1.6 + w * 0.4, 10 + line, 4, (0..w).toSet()) }
        }
        assertEquals("karaoke", TextAnalysis.highlightMode(obs))
    }

    @Test
    fun aColouredWordThatStaysIsAKeyword() {
        val obs = (0 until 3).flatMap { line ->
            (0 until 3).map { w -> coloured(line * 1.2 + w * 0.4, 10 + line, 3, setOf(1)) }
        }
        assertEquals("keywords", TextAnalysis.highlightMode(obs))
    }

    @Test
    fun uniformColourMeansNoHighlight() {
        val obs = (0 until 9).map { coloured(it * 0.4, 10 + it / 3, 3, emptySet()) }
        assertEquals("none", TextAnalysis.highlightMode(obs))
    }

    @Test
    fun growingTextAtTheSameSpotIsTypewriter() {
        val obs = listOf(2, 5, 8, 11, 14).mapIndexed { i, c ->
            blk(i * 0.4, 50 + i, words = listOf(word(chars = c)))
        }
        assertEquals("typewriter", TextAnalysis.wordEffect(obs))
    }

    @Test
    fun aWordThatGrowsForAMomentIsPop() {
        val obs = (0 until 2).flatMap { line ->
            listOf(0.05, 0.065, 0.05).mapIndexed { i, h ->
                blk(line * 1.2 + i * 0.4, 20 + line, words = listOf(word(h = 0.05), word(x = 0.3, h = h)))
            }
        }
        assertEquals("pop", TextAnalysis.wordEffect(obs))
    }

    @Test
    fun aWordThatShiftsUpAndDownIsBounce() {
        val obs = (0 until 2).flatMap { line ->
            listOf(0.8, 0.77, 0.8).mapIndexed { i, cy ->
                blk(line * 1.2 + i * 0.4, 20 + line, words = listOf(word(cy = 0.8), word(x = 0.3, cy = cy)))
            }
        }
        assertEquals("bounce", TextAnalysis.wordEffect(obs))
    }

    @Test
    fun steadyTextHasNoEffect() {
        val obs = (0 until 2).flatMap { line ->
            (0 until 3).map { i -> blk(line * 1.2 + i * 0.4, 20 + line) }
        }
        assertEquals("none", TextAnalysis.wordEffect(obs))
    }

    // ------------------------------------------------------------------ pixels and fonts

    @Test
    fun fontClassFollowsFillWidthAndCase() {
        assertEquals("courierPrime", TextAnalysis.fontClass(0.3, 0.6, false, 0.03))
        assertEquals("montserratBlack", TextAnalysis.fontClass(0.45, 0.7, true, 0.2))
        assertEquals("luckiestGuy", TextAnalysis.fontClass(0.45, 0.5, true, 0.2))
        assertEquals("bebasNeue", TextAnalysis.fontClass(0.25, 0.5, true, 0.2))
        assertEquals("system", TextAnalysis.fontClass(0.45, 0.7, false, 0.2))
        assertEquals("system", TextAnalysis.fontClass(0.35, 0.6, true, 0.2))
    }

    @Test
    fun refineFramesAreBoundedAndOnePerTime() {
        val sub = subtitles(n = 40) { i, t -> coloured(t, 100 + i, 3, if (i % 2 == 0) setOf(0) else emptySet()) }
        val picks = TextAnalysis.pickRefine(sub, TextRegionDetector.MAX_HIRES_FRAMES)
        assertEquals(TextRegionDetector.MAX_HIRES_FRAMES, picks.size)
        assertEquals(picks.size, picks.map { it.timeS }.toSet().size)
        assertEquals(2, TextAnalysis.pickRefine(sub.take(2), 12).size)
        assertTrue(TextAnalysis.pickRefine(emptyList(), 12).isEmpty())
    }

    @Test
    fun recognitionsNeverExceedTheCap() {
        for (total in listOf(1, 50, 300, 1000, 1500)) {
            val stride = TextRegionDetector.strideFor(total)
            val head = 15.coerceAtMost(total) / 2 + 1
            assertTrue(head + total / stride <= TextRegionDetector.MAX_RECOGNITIONS, "total=$total stride=$stride")
        }
    }

    // ------------------------------------------------------------------ merge

    @Test
    fun otherScriptKeepsOnlyTheScriptAndHeadlineFacts() {
        val head = (0..5).map { blk(0.4 + it * 0.4, sig = 7, cy = 0.25) }
        val subs = subtitles { i, tm -> blk(tm, 100 + i, latin = 0, other = 8) }
        val tl = TextAnalysis.classify(TextAnalysis.buildRuns(head + subs, 0.4))
        val r = TextAnalysis.merge(TextAnalysis.measureTiming(tl, 0.5625), emptyList())
        assertTrue(r.hasSubtitles)
        assertEquals("other", r.script)
        assertNull(r.wordsAtOnce)
        assertNull(r.box)
        assertNull(r.textColor)
        assertTrue(r.hasHeadline)
    }

    @Test
    fun mergeTakesTheBackColourFromOutlineThenBoxThenDepth() {
        val t = timing(subtitles { i, tm -> blk(tm, 100 + i, upper = 8) })
        fun look(box: String, outline: Int?, depth: Int?) =
            RefineLook(GlyphLook(box, 0xFF111111.toInt(), outline, depth, false, white, 0.45), null)
        val a = TextAnalysis.merge(t, List(3) { look("block", 0xFF222222.toInt(), null) })
        assertEquals(true, a.hasOutline)
        assertEquals(0xFF222222.toInt(), a.backColor)
        val b = TextAnalysis.merge(t, List(3) { look("block", null, 0xFF333333.toInt()) })
        assertEquals(0xFF111111.toInt(), b.backColor)
        val c = TextAnalysis.merge(t, List(3) { look("none", null, 0xFF333333.toInt()) })
        assertEquals(0xFF333333.toInt(), c.backColor)
        assertEquals(true, c.has3dDepth)
        assertEquals(white, c.textColor)
    }

    @Test
    fun highlightColourComesFromWordsThatDifferFromTheFill() {
        assertEquals(yellow, TextAnalysis.highlightFrom(listOf(white, yellow, white, 0), white))
        assertNull(TextAnalysis.highlightFrom(listOf(white, white), white))
        assertNull(TextAnalysis.highlightFrom(listOf(yellow), null))
    }

    // ------------------------------------------------------------------ colours, bounce, pop

    private val green = 0xFF2BE34A.toInt()
    private val dark = 0xFF141414.toInt()
    private val orange = 0xFFE8590C.toInt()

    private fun sighting(vararg colours: Int) = RefineLook(
        GlyphLook("none", null, null, null, false, null, 0.4), null, colours.toList(), emptyList(), 960,
    )

    @Test
    fun greysAreNotHighlightColours() {
        assertFalse(TextAnalysis.differs(white, 0xFF949AA5.toInt()))
        assertTrue(TextAnalysis.differs(white, yellow))
        assertTrue(TextAnalysis.differs(dark, orange))
    }

    @Test
    fun theColourOnMoreWordsIsTheText() {
        val looks = listOf(sighting(white, green, white), sighting(green, white, white), sighting(white, white, green))
        assertEquals(white to green, TextAnalysis.splitColours("spoken", looks))
    }

    @Test
    fun whenTwoWordsTakeTurnsTheGreyerColourIsTheText() {
        val looks = listOf(sighting(yellow, white), sighting(white, yellow), sighting(yellow, white), sighting(white, yellow))
        assertEquals(white to yellow, TextAnalysis.splitColours("spoken", looks))
        val boxed = listOf(sighting(dark, orange), sighting(orange, dark))
        assertEquals(dark to orange, TextAnalysis.splitColours("spoken", boxed))
    }

    @Test
    fun karaokeTextIsTheColourOfTheWordsNotYetFilled() {
        // The first word is always filled; later in the line most words are filled too.
        val looks = listOf(sighting(yellow, white, white), sighting(yellow, yellow, white), sighting(yellow, yellow, yellow), sighting(yellow, yellow, white))
        assertEquals(white to yellow, TextAnalysis.splitColours("karaoke", looks))
    }

    @Test
    fun oneColourOnlyLeavesTheColoursAlone() {
        assertNull(TextAnalysis.splitColours("spoken", listOf(sighting(white, white), sighting(white))))
    }

    @Test
    fun aBouncingLineWithItsSpokenWordColouredIsSpokenNotKeywords() {
        // The coloured word is the one just revealed, and the line is revealed word by word.
        val obs = (0 until 3).flatMap { line ->
            (1..3).map { n -> coloured(line * 1.6 + n * 0.4, 10 + line * 10 + n, n, setOf(n - 1)) }
        }
        assertEquals("spoken", TextAnalysis.highlightMode(obs, "bounce"))
    }

    @Test
    fun aBouncingLineCountsItsFullestSightings() {
        val obs = (0 until 3).flatMap { line ->
            (1..3).map { n -> coloured(line * 1.6 + n * 0.4, 10 + line * 10 + n, n, emptySet()) }
        }
        assertEquals(3, TextAnalysis.wordsAtOnce(obs, "bounce"))
        assertEquals(2, TextAnalysis.wordsAtOnce(obs, "none"))
    }

    @Test
    fun popTextHeightComesFromTheBaseWordsFill() {
        val t = timing(subtitles { i, tm -> blk(tm, 100 + i, upper = 8, words = List(3) { word() }) })
        val popped = TimedText(
            t.timeline, true, "latin", 3, true, "spoken", "pop", false, false, false, 0.5, 0.8, 0.07, null, null,
        )
        fun look(vararg fill: Int) = RefineLook(
            GlyphLook("none", null, null, null, false, white, 0.4), null, emptyList(), fill.toList(), 1000,
        )
        // Per frame: two base words 30 px tall, one popped 39 px tall.
        val h = TextAnalysis.fillHeight(popped, listOf(look(30, 39, 30), look(39, 30, 30), look(30, 30, 39)))
        assertEquals(0.03, h!!, 1e-9)
        val plain = TimedText(t.timeline, true, "latin", 3, true, "spoken", "none", false, false, false, 0.5, 0.8, 0.07, null, null)
        assertNull(TextAnalysis.fillHeight(plain, listOf(look(30, 39, 30))))
    }

    @Test
    fun boxedLowerCaseTextHeightIsTheFillHeightUnscaled() {
        val t = timing(subtitles { i, tm -> blk(tm, 100 + i, upper = 0, words = List(3) { word() }) })
        val boxed = TimedText(t.timeline, true, "latin", 3, false, "none", "none", false, false, false, 0.5, 0.8, 0.07, null, null)
        val inner = PxRect(0, 0, 10, 10)
        val l = RefineLook(GlyphLook("block", white, null, null, false, white, 0.4, inner), null, emptyList(), listOf(50, 50, 50), 1000)
        assertEquals(0.05, TextAnalysis.fillHeight(boxed, listOf(l))!!, 1e-9)
    }
}
