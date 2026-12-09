package dev.storyforge.media_engine

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

// Pure logic for the on-screen text measurer. Nothing here touches Android classes, so it runs in
// plain JVM tests. The recognised text itself is reduced to numbers and a short in-memory
// signature the moment a frame is read; it is never stored, logged or returned.

/** A rectangle as fractions of the frame (0..1). */
internal class NormBox(val l: Double, val t: Double, val r: Double, val b: Double) {
    val cx: Double get() = (l + r) / 2
    val cy: Double get() = (t + b) / 2
    val w: Double get() = r - l
    val h: Double get() = b - t
}

/** One recognised word: where it is, how many characters it has and its fill colour (0 = unknown). */
internal class WordObs(val box: NormBox, val chars: Int, val color: Int)

/** One text block recognised in one sampled frame, as numbers only. */
internal class BlockObs(
    val timeS: Double,
    val box: NormBox,
    val lineCount: Int,
    val words: List<WordObs>,
    /** Hash of the block's text, used only to tell "same text as before" from "new text". */
    val sig: Int,
    val latin: Int,
    val upperLatin: Int,
    val devanagari: Int,
    val other: Int,
    val emoji: Int,
    /** The text starts with a short name and a colon. */
    val hasSpeakerLabel: Boolean,
    /** The block has lines in two different scripts. */
    val twoLanguages: Boolean,
) {
    val chars: Int get() = words.sumOf { it.chars }
}

internal class LetterCounts(
    val latin: Int,
    val upperLatin: Int,
    val devanagari: Int,
    val other: Int,
    val emoji: Int,
) {
    val letters: Int get() = latin + devanagari + other
}

/** The same text, one pass in a run: consecutive recognitions of an identical block. */
internal class TextRun(val obs: List<BlockObs>, private val padS: Double) {
    val startS: Double get() = obs.first().timeS
    val endS: Double get() = obs.last().timeS

    /** Seen span plus one (capped) step, so a single sighting is not zero long. */
    val durationS: Double get() = endS - startS + padS
    val cy: Double get() = TextAnalysis.median(obs.map { it.box.cy })
}

internal class TextTimeline(
    val subtitle: List<BlockObs>,
    val headline: TextRun?,
    val keyPointRuns: List<TextRun>,
    /** Static headline-style text that slides, grows or shrinks. */
    val animatedStatic: Boolean,
)

internal class TimedText(
    val timeline: TextTimeline,
    val hasSubtitles: Boolean,
    val script: String?,
    val wordsAtOnce: Int?,
    val uppercase: Boolean?,
    val highlightMode: String?,
    val effect: String?,
    val hasSpeakerName: Boolean,
    val hasEmoji: Boolean,
    val twoLanguages: Boolean,
    val centreX: Double?,
    val centreY: Double?,
    val textHeightFrac: Double?,
    /** Median word width per character divided by word height (frame aspect applied). */
    val widthPerCharOverHeight: Double?,
    /** Spread of width per character over the words; low means a monospaced font. */
    val widthPerCharSpread: Double?,
)

/**
 * One re-decoded sighting: the pixel look of the block, the fill colour of each word in reading
 * order (0 = unknown), the height in pixels of each word's fill rows, and the frame height.
 */
internal class RefineLook(
    val look: GlyphLook,
    val highlight: Int?,
    val wordColours: List<Int> = emptyList(),
    val wordFillPx: List<Int> = emptyList(),
    val frameHeightPx: Int = 0,
)

/** What the text measurer reports to [ReferenceAnalyzer]. Numbers and categories only. */
internal class TextResult(
    val hasSubtitles: Boolean,
    val script: String?,
    val wordsAtOnce: Int?,
    val uppercase: Boolean?,
    val box: String?,
    val hasOutline: Boolean?,
    val highlightMode: String?,
    val effect: String?,
    val hasGradient: Boolean?,
    val has3dDepth: Boolean?,
    val hasSpeakerName: Boolean?,
    val hasEmoji: Boolean?,
    val twoLanguageLines: Boolean?,
    val fontClass: String?,
    val textColor: Int?,
    val highlightColor: Int?,
    val backColor: Int?,
    val centreX: Double?,
    val centreY: Double?,
    val textHeightFrac: Double?,
    val hasHeadline: Boolean,
    val headlineDurationS: Double?,
    val hasKeyPointText: Boolean,
    val hasAnimatedText: Boolean,
) {
    companion object {
        val NONE = TextResult(
            false, null, null, null, null, null, null, null, null, null, null, null, null, null,
            null, null, null, null, null, null, false, null, false, false,
        )
    }
}

internal object TextAnalysis {
    /** Text inside this part of the frame (from the top) can be a headline. */
    const val HEADLINE_MAX_CY = 2.0 / 3.0

    /** Text centred below this line (from the top) is in the lower frame. */
    const val SUBTITLE_MIN_CY = 0.5

    /** A headline is on screen at least this long and starts in the first [HEADLINE_WINDOW_S]. */
    const val STATIC_MIN_S = 1.5
    const val HEADLINE_WINDOW_S = 3.0

    /** Subtitle lines change at least this often. */
    const val SUBTITLE_MAX_S = 2.0

    /** Cap on the padding added to a run's length. */
    const val MAX_PAD_S = 0.5

    /** A text block must be at least this many sightings with this many different texts to count as subtitles. */
    const val MIN_SUBTITLE_OBS = 4
    const val MIN_SUBTITLE_SIGS = 3

    const val UPPERCASE_SHARE = 0.8

    /** Fill rows of lower-case text (ascender to descender) over the recogniser's box height. */
    const val LOWER_CASE_FILL_OVER_BOX = 0.75
    const val DIFFERENT_COLOUR = 120

    /** Greys (anti-aliased thin strokes) are not highlight colours: a highlight has at least this much colour. */
    const val MIN_CHROMA = 40
    const val POP_RATIO = 1.2
    const val BOUNCE_SHIFT = 0.3
    const val MOVE_LIMIT = 0.04
    const val SCALE_LIMIT = 1.25

    // ------------------------------------------------------------------ letters and scripts

    fun countLetters(text: String): LetterCounts {
        var latin = 0
        var upper = 0
        var deva = 0
        var other = 0
        var emoji = 0
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            i += Character.charCount(cp)
            if (isEmoji(cp)) {
                emoji++
                continue
            }
            if (!Character.isLetter(cp)) continue
            when (Character.UnicodeScript.of(cp)) {
                Character.UnicodeScript.LATIN -> {
                    latin++
                    if (Character.isUpperCase(cp)) upper++
                }
                Character.UnicodeScript.DEVANAGARI -> deva++
                else -> other++
            }
        }
        return LetterCounts(latin, upper, deva, other, emoji)
    }

    private fun isEmoji(cp: Int): Boolean =
        cp in 0x1F000..0x1FAFF || cp in 0x2600..0x27BF || cp == 0x2B50 || cp == 0x2B55

    /** latin | devanagari | other; null when there are no letters. Mostly-other text is "other". */
    fun classifyScript(latin: Int, devanagari: Int, other: Int): String? {
        val total = latin + devanagari + other
        if (total == 0) return null
        if (other * 2 > total) return "other"
        return if (devanagari > latin) "devanagari" else "latin"
    }

    /** Uppercase means at least 80% of the Latin letters are capitals; null with no Latin letters. */
    fun isUppercase(upperLatin: Int, latin: Int): Boolean? =
        if (latin <= 0) null else upperLatin >= UPPERCASE_SHARE * latin

    /**
     * Whether to switch to the Devanagari recogniser (which also reads Latin) after probing both:
     * true when at least 20% of the letters found are Devanagari.
     */
    fun useDevanagari(latinLetters: Int, devanagariLetters: Int): Boolean {
        val total = latinLetters + devanagariLetters
        return total > 0 && devanagariLetters >= 0.2 * total
    }

    val speakerLabel = Regex("""^\s*[^\s:]{1,20}(\s[^\s:]{1,20}){0,2}\s*:\s*\S""")

    // ------------------------------------------------------------------ timeline

    fun median(v: List<Double>): Double {
        if (v.isEmpty()) return 0.0
        val s = v.sorted()
        return if (s.size % 2 == 1) s[s.size / 2] else (s[s.size / 2 - 1] + s[s.size / 2]) / 2.0
    }

    /** Groups consecutive sightings of identical text at about the same place into runs. */
    fun buildRuns(obs: List<BlockObs>, stepS: Double): List<TextRun> {
        val pad = min(stepS, MAX_PAD_S)
        val open = ArrayList<MutableList<BlockObs>>()
        val all = ArrayList<MutableList<BlockObs>>()
        for (o in obs.sortedBy { it.timeS }) {
            val run = open.firstOrNull {
                val last = it.last()
                last.sig == o.sig && o.timeS - last.timeS <= 2 * stepS + 1e-6 &&
                    abs(last.box.cx - o.box.cx) <= 0.15 && abs(last.box.cy - o.box.cy) <= 0.15
            }
            if (run != null) {
                run += o
            } else {
                val fresh = mutableListOf(o)
                open += fresh
                all += fresh
            }
            open.removeAll { o.timeS - it.last().timeS > 2 * stepS + 1e-6 }
        }
        return all.map { TextRun(it, pad) }
    }

    /**
     * Subtitle-like text changes at least every 2 s and sits in the lower frame. Headline-like
     * text stays at least 1.5 s in the upper two thirds; it is the Headline when it starts in the
     * first 3 s, key-point text later.
     */
    fun classify(runs: List<TextRun>): TextTimeline {
        val subtitle = ArrayList<BlockObs>()
        val statics = ArrayList<TextRun>()
        for (run in runs) {
            val cy = run.cy
            val d = run.durationS
            val isSubtitle = when {
                cy >= HEADLINE_MAX_CY -> d <= SUBTITLE_MAX_S
                cy >= SUBTITLE_MIN_CY -> d < STATIC_MIN_S
                else -> false
            }
            if (isSubtitle) {
                subtitle += run.obs
            } else if (cy < HEADLINE_MAX_CY && d >= STATIC_MIN_S) {
                statics += run
            }
        }
        val headline = statics.filter { it.startS <= HEADLINE_WINDOW_S }.maxByOrNull { it.durationS }
        val keyPoints = statics.filter { it.startS > HEADLINE_WINDOW_S }
        val animated = statics.any { isAnimated(it) }
        return TextTimeline(subtitle.sortedBy { it.timeS }, headline, keyPoints, animated)
    }

    /** Text that stays the same but moves or changes size across its run. */
    fun isAnimated(run: TextRun): Boolean {
        if (run.obs.size < 2) return false
        val xs = run.obs.map { it.box.cx }
        val ys = run.obs.map { it.box.cy }
        val hs = run.obs.map { it.box.h }
        val moved = max((xs.max() - xs.min()), (ys.max() - ys.min())) > MOVE_LIMIT
        val scaled = hs.min() > 0 && hs.max() / hs.min() > SCALE_LIMIT
        return moved || scaled
    }

    // ------------------------------------------------------------------ subtitle features

    /** [aspect] is frame width over frame height, to compare widths with heights. */
    fun measureTiming(timeline: TextTimeline, aspect: Double): TimedText {
        val sub = timeline.subtitle
        val sigs = sub.map { it.sig }.toSet().size
        val has = sub.size >= MIN_SUBTITLE_OBS && sigs >= MIN_SUBTITLE_SIGS
        if (!has) {
            return TimedText(timeline, false, null, null, null, null, null, false, false, false, null, null, null, null, null)
        }
        val script = classifyScript(sub.sumOf { it.latin }, sub.sumOf { it.devanagari }, sub.sumOf { it.other })
        val share = { f: (BlockObs) -> Boolean -> sub.count(f).toDouble() / sub.size }
        val effect = wordEffect(sub)
        val widths = ArrayList<Double>()
        for (o in sub) for (w in o.words) {
            if (w.chars >= 3 && w.box.h > 0) widths += (w.box.w * aspect / w.chars) / w.box.h
        }
        val wpcMean = if (widths.isEmpty()) 0.0 else widths.average()
        val wpcSpread = if (widths.size < 6 || wpcMean <= 0) null else {
            sqrt(widths.sumOf { (it - wpcMean) * (it - wpcMean) } / widths.size) / wpcMean
        }
        return TimedText(
            timeline = timeline,
            hasSubtitles = true,
            script = script,
            wordsAtOnce = wordsAtOnce(sub, effect),
            uppercase = isUppercase(sub.sumOf { it.upperLatin }, sub.sumOf { it.latin }),
            highlightMode = highlightMode(sub, effect),
            effect = effect,
            hasSpeakerName = share { it.hasSpeakerLabel } >= 0.25,
            hasEmoji = share { it.emoji > 0 } >= 0.2,
            twoLanguages = share { it.twoLanguages } >= 0.3,
            centreX = median(sub.map { it.box.cx }),
            centreY = median(sub.map { it.box.cy }),
            textHeightFrac = median(sub.map { it.box.h / max(1, it.lineCount) }),
            widthPerCharOverHeight = if (widths.isEmpty()) null else median(widths),
            widthPerCharSpread = wpcSpread,
        )
    }

    /** Median words per sighting. A bouncing line shows its words one by one, so there the fullest sightings count. */
    fun wordsAtOnce(sub: List<BlockObs>, effect: String): Int {
        val counts = sub.map { it.words.size.toDouble() }.sorted()
        if (counts.isEmpty()) return 1
        if (effect == "bounce") return max(1, counts[ceil(0.9 * (counts.size - 1)).toInt()].roundToInt())
        return max(1, median(counts).roundToInt())
    }

    /** Whether two word colours are clearly different: far apart, and at least one of them a real colour (not a grey). */
    fun differs(a: Int, b: Int): Boolean =
        GlyphPixels.l1(a, b) > DIFFERENT_COLOUR && (GlyphPixels.chroma(a) >= MIN_CHROMA || GlyphPixels.chroma(b) >= MIN_CHROMA)

    private fun baseColour(obs: List<BlockObs>): Int? =
        GlyphPixels.medianColour(obs.flatMap { o -> o.words.map { it.color }.filter { it != 0 } })

    /** Indices of the words whose colour differs clearly from the usual text colour. */
    private fun coloured(o: BlockObs, base: Int): List<Int> =
        o.words.indices.filter { o.words[it].color != 0 && differs(o.words[it].color, base) }

    /**
     * none | spoken | karaoke | keywords, from which words are coloured differently across
     * consecutive sightings: a growing coloured prefix is a fill (karaoke); one word that moves
     * along the line is the spoken word; coloured words that stay put while the line stays are
     * keywords.
     */
    fun highlightMode(sub: List<BlockObs>, effect: String = "none"): String {
        val mode = highlightModeOf(sub)
        // A bouncing line has the spoken word coloured, and that word moves on with the reveal.
        return if (effect == "bounce" && mode == "keywords") "spoken" else mode
    }

    private fun highlightModeOf(sub: List<BlockObs>): String {
        val multi = sub.filter { it.words.size >= 2 && it.words.all { w -> w.color != 0 } }
        if (multi.size < 3) return "none"
        if (isKaraoke(multi)) return "karaoke"
        val base = baseColour(multi) ?: return "none"
        val marked = multi.filter { coloured(it, base).isNotEmpty() }
        if (marked.size < 0.25 * multi.size) return "none"

        var constant = 0
        var moving = 0
        for ((_, group) in multi.groupBy { it.sig }) {
            if (group.size < 2) continue
            val sets = group.map { coloured(it, base) }.filter { it.isNotEmpty() }
            if (sets.size < 2) continue
            if (sets.all { it == sets.first() }) constant++ else moving++
        }
        if (constant + moving > 0) return if (moving >= constant) "spoken" else "keywords"
        val single = marked.count { coloured(it, base).size == 1 }
        return if (single >= 0.6 * marked.size) "spoken" else "keywords"
    }

    /** Index k when words 0 until k share one colour and the rest share another (k in 1 until n); else null. */
    private fun prefixSplit(o: BlockObs): Int? {
        val c = o.words.map { it.color }
        for (k in 1 until c.size) {
            val a = c.subList(0, k)
            val b = c.subList(k, c.size)
            val ok = a.all { GlyphPixels.l1(it, a[0]) <= DIFFERENT_COLOUR } &&
                b.all { GlyphPixels.l1(it, b[0]) <= DIFFERENT_COLOUR } && GlyphPixels.l1(a[0], b[0]) > DIFFERENT_COLOUR
            if (ok) return k
        }
        return null
    }

    /**
     * A fill that grows: within one line (same text) the coloured prefix gets longer from
     * sighting to sighting while its colour stays the same.
     */
    private fun isKaraoke(multi: List<BlockObs>): Boolean {
        var groups = 0
        var growing = 0
        for ((_, group) in multi.groupBy { it.sig }) {
            if (group.size < 2) continue
            groups++
            val splits = group.sortedBy { it.timeS }.mapNotNull { o -> prefixSplit(o)?.let { k -> k to o.words[0].color } }
            if (splits.size < 2) continue
            val ks = splits.map { it.first }
            val sameColour = splits.all { GlyphPixels.l1(it.second, splits[0].second) <= DIFFERENT_COLOUR }
            if (sameColour && ks.zipWithNext().all { (a, b) -> b >= a } && ks.toSet().size >= 2) growing++
        }
        return groups > 0 && growing >= 0.3 * groups
    }

    /**
     * none | pop | bounce | typewriter. Typewriter: the character count grows over consecutive
     * sightings while the line's left edge stays. Pop: one word gets at least 20% taller for a
     * moment. Bounce: one word shifts vertically by about a third of its height.
     */
    fun wordEffect(sub: List<BlockObs>): String {
        val ordered = sub.sortedBy { it.timeS }
        var growth = 0
        var steps = 0
        for (i in 0 until ordered.size - 1) {
            val a = ordered[i]
            val b = ordered[i + 1]
            steps++
            if (b.chars > a.chars && b.sig != a.sig && abs(a.box.l - b.box.l) < 0.02 && abs(a.box.cy - b.box.cy) < 0.02) growth++
        }
        if (steps >= 3 && growth >= 3 && growth >= 0.3 * steps) return "typewriter"

        var pop = 0
        var bounce = 0
        var groups = 0
        for ((_, group) in ordered.groupBy { it.sig }) {
            if (group.size < 2) continue
            val n = group.first().words.size
            if (group.any { it.words.size != n }) continue
            groups++
            var popped = false
            var bounced = false
            for (w in 0 until n) {
                val hs = group.map { it.words[w].box.h }
                val ys = group.map { it.words[w].box.cy }
                val minH = hs.min()
                if (minH <= 0) continue
                val ratio = hs.max() / minH
                val shift = (ys.max() - ys.min()) / hs.average()
                if (ratio >= POP_RATIO && shift < BOUNCE_SHIFT) popped = true
                if (shift >= BOUNCE_SHIFT) bounced = true
            }
            if (popped) pop++
            if (bounced) bounce++
        }
        if (groups == 0) return "none"
        return when {
            pop >= 0.25 * groups && pop >= bounce -> "pop"
            bounce >= 0.25 * groups -> "bounce"
            else -> "none"
        }
    }

    // ------------------------------------------------------------------ pixel refinement

    /**
     * The sightings to re-decode at higher resolution: up to two thirds of [max] spread evenly
     * over the subtitles, then sightings that show coloured words, one per sample time.
     */
    fun pickRefine(sub: List<BlockObs>, max: Int): List<BlockObs> {
        if (sub.isEmpty() || max <= 0) return emptyList()
        val picks = LinkedHashMap<Double, BlockObs>()
        val spread = min(max * 2 / 3, sub.size)
        for (i in 0 until spread) {
            val o = sub[((2 * i + 1) * sub.size) / (2 * spread)]
            picks.putIfAbsent(o.timeS, o)
        }
        val base = baseColour(sub)
        if (base != null) {
            for (o in sub) {
                if (picks.size >= max) break
                if (coloured(o, base).isNotEmpty()) picks.putIfAbsent(o.timeS, o)
            }
        }
        for (o in sub) {
            if (picks.size >= max) break
            picks.putIfAbsent(o.timeS, o)
        }
        return picks.values.take(max)
    }

    /** Coarse bundled-font class from the glyph fill and word shape. */
    fun fontClass(
        fillRatio: Double?,
        widthPerCharOverHeight: Double?,
        uppercase: Boolean?,
        widthPerCharSpread: Double?,
    ): String {
        if (widthPerCharSpread != null && widthPerCharSpread < 0.07) return "courierPrime"
        if (uppercase != true || fillRatio == null) return "system"
        return when {
            fillRatio >= 0.40 -> if ((widthPerCharOverHeight ?: 0.0) >= 0.62) "montserratBlack" else "luckiestGuy"
            fillRatio <= 0.30 -> "bebasNeue"
            else -> "system"
        }
    }

    private fun <T> majority(values: List<T>): T? =
        values.groupingBy { it }.eachCount().maxByOrNull { it.value }?.key

    /** Combines the timing features with the pixel measures from the re-decoded frames. */
    fun merge(t: TimedText, looks: List<RefineLook>): TextResult {
        val tl = t.timeline
        val headline = tl.headline
        val head = headline != null
        val headDuration = headline?.durationS
        val common = TextResult(
            hasSubtitles = t.hasSubtitles,
            script = t.script,
            wordsAtOnce = null, uppercase = null, box = null, hasOutline = null, highlightMode = null,
            effect = null, hasGradient = null, has3dDepth = null, hasSpeakerName = null, hasEmoji = null,
            twoLanguageLines = null, fontClass = null, textColor = null, highlightColor = null,
            backColor = null, centreX = null, centreY = null, textHeightFrac = null,
            hasHeadline = head,
            headlineDurationS = headDuration,
            hasKeyPointText = tl.keyPointRuns.isNotEmpty(),
            hasAnimatedText = tl.animatedStatic,
        )
        // Subtitles in a script other than Latin or Devanagari are not measured (Req 6.10).
        if (!t.hasSubtitles || t.script == null || t.script == "other") return common

        val ls = looks.map { it.look }
        val half = { f: (GlyphLook) -> Boolean -> ls.isNotEmpty() && ls.count(f) * 2 > ls.size }
        val hasOutline = half { it.outlineColor != null }
        val boxKind = majority(ls.map { it.boxKind })
        val hasDepth = half { it.depthColor != null }
        val boxColour = GlyphPixels.medianColour(ls.mapNotNull { if (it.boxKind != "none") it.boxColor else null })
        val outlineColour = GlyphPixels.medianColour(ls.mapNotNull { it.outlineColor })
        val depthColour = GlyphPixels.medianColour(ls.mapNotNull { it.depthColor })
        // "Back" is whichever slot the nearest preset has: outline, else box, else depth.
        val back = when {
            hasOutline -> outlineColour
            boxKind != null && boxKind != "none" -> boxColour
            hasDepth -> depthColour
            else -> null
        }
        val mode = t.highlightMode
        val highlight = if (mode == "none") null else GlyphPixels.medianColour(looks.mapNotNull { it.highlight })
        val fill = if (ls.isEmpty()) null else TextAnalysis.median(ls.map { it.fillRatio })
        val split = if (mode == null || mode == "none") null else splitColours(mode, looks)
        val textColour = split?.first ?: GlyphPixels.medianColour(ls.mapNotNull { it.textColor })
        val highlightColour = split?.second ?: highlight
        val height = fillHeight(t, looks) ?: t.textHeightFrac
        return TextResult(
            hasSubtitles = true,
            script = t.script,
            wordsAtOnce = t.wordsAtOnce,
            uppercase = t.uppercase,
            box = boxKind,
            hasOutline = if (ls.isEmpty()) null else hasOutline,
            highlightMode = mode,
            effect = t.effect,
            hasGradient = if (ls.isEmpty()) null else half { it.gradient },
            has3dDepth = if (ls.isEmpty()) null else hasDepth,
            hasSpeakerName = t.hasSpeakerName,
            hasEmoji = t.hasEmoji,
            twoLanguageLines = t.twoLanguages,
            fontClass = if (ls.isEmpty()) null else fontClass(fill, t.widthPerCharOverHeight, t.uppercase, t.widthPerCharSpread),
            textColor = textColour,
            highlightColor = highlightColour,
            backColor = back,
            centreX = t.centreX,
            centreY = t.centreY,
            textHeightFrac = height,
            hasHeadline = head,
            headlineDurationS = headDuration,
            hasKeyPointText = tl.keyPointRuns.isNotEmpty(),
            hasAnimatedText = tl.animatedStatic,
        )
    }

    /** Colours of word clusters, biggest first. Words within [differs] of a cluster's first member join it. */
    internal fun clusterColours(colours: List<Int>): List<List<Int>> {
        val out = ArrayList<MutableList<Int>>()
        for (c in colours) {
            val into = out.firstOrNull { !differs(it[0], c) }
            if (into != null) into += c else out += mutableListOf(c)
        }
        return out.sortedByDescending { it.size }
    }

    /**
     * Text colour and highlight colour from the words themselves, over every re-decoded sighting
     * (the block-wide fill colour reads whichever colour has more pixels). Karaoke: the first word
     * is always filled, so its colour is the highlight and the others' is the text. Otherwise the
     * colour on more words is the text; when the counts are close (two words taking turns, or a
     * fill half done) the greyer colour is the text. Null when the words show one colour only.
     */
    internal fun splitColours(mode: String, looks: List<RefineLook>): Pair<Int, Int>? {
        val all = looks.flatMap { it.wordColours }.filter { it != 0 }
        if (all.isEmpty()) return null
        if (mode == "karaoke") {
            val firsts = looks.mapNotNull { l -> l.wordColours.firstOrNull { it != 0 } }
            val high = clusterColours(firsts).firstOrNull() ?: return null
            val hc = GlyphPixels.medianColour(high) ?: return null
            val text = GlyphPixels.medianColour(all.filter { differs(it, hc) }) ?: return null
            return text to hc
        }
        val clusters = clusterColours(all)
        if (clusters.size < 2) return null
        val a = clusters[0]
        val b = clusters[1]
        val ac = GlyphPixels.medianColour(a)!!
        val bc = GlyphPixels.medianColour(b)!!
        val aIsText = a.size >= 1.5 * b.size || (b.size < 1.5 * a.size && GlyphPixels.chroma(ac) <= GlyphPixels.chroma(bc))
        return if (aIsText) ac to bc else bc to ac
    }

    /**
     * Text height from the fill rows of the words, for lines whose block box is not the text:
     * a popped or lifted word makes the block taller, and a box the recogniser grew to its edges
     * is the box. The fill height of the second-smallest word is the base word's (the popped or
     * lifted one is not the smallest). Null when the block box can be trusted.
     */
    internal fun fillHeight(t: TimedText, looks: List<RefineLook>): Double? {
        val boxed = looks.any { it.look.glyphRect != null }
        if (t.effect != "pop" && t.effect != "bounce" && !boxed) return null
        val fracs = ArrayList<Double>()
        for (l in looks) {
            if (l.frameHeightPx <= 0) continue
            val px = l.wordFillPx.filter { it > 0 }.sorted()
            if (px.isEmpty()) continue
            fracs += px[(px.size - 1) / 2].toDouble() / l.frameHeightPx
        }
        if (fracs.isEmpty()) return null
        // Lower-case ascenders and descenders make the fill rows taller than the recogniser's box.
        val factor = if (boxed && t.uppercase != true) LOWER_CASE_FILL_OVER_BOX else 1.0
        return median(fracs) * factor
    }

    /** Colour of the words in [look]'s frame that differ from the fill colour; the highlight colour. */
    fun highlightFrom(wordColours: List<Int>, textColor: Int?): Int? {
        if (textColor == null) return null
        return GlyphPixels.medianColour(wordColours.filter { it != 0 && differs(it, textColor) })
    }
}
