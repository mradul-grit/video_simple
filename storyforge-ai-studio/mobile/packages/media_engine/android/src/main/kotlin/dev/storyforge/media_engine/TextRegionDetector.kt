package dev.storyforge.media_engine

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Finds on-screen text in a reference video and measures how it looks, on the shared frame pass
 * ([FrameConsumer]); no second decode. ML Kit Text Recognition v2 (bundled models, no network)
 * reads Latin and Devanagari.
 *
 * Cost bounds:
 *  - at most [MAX_RECOGNITIONS] frames are recognised (every sample in the first 3 s, a stride of
 *    at least 2 after that), plus at most [MAX_DEVANAGARI_PROBES] extra Devanagari-model calls
 *    while the script is being decided, so at most 170 recogniser calls per video;
 *  - at most [MAX_BLOCKS_PER_FRAME] text blocks are kept per frame;
 *  - colour, outline, box, gradient and depth need more pixels than the 320 px frames have, so
 *    [finish] re-decodes at most [MAX_HIRES_FRAMES] frames (only ones where subtitles were found)
 *    at [HIRES_LONG_SIDE] px.
 *
 * Privacy: the recognised text is turned into counts, boxes, colours and a hash the moment a
 * frame is read; the string is dropped on return and never stored, logged or sent. Bitmaps are
 * not kept. Call [close] when done.
 */
internal class TextRegionDetector(
    private val totalSamples: Int,
    private val sampleStepS: Double,
) : FrameConsumer {
    private val stride = strideFor(totalSamples)
    private val seen = ArrayList<BlockObs>()
    private var index = 0
    private var recognitions = 0
    private var latin: TextRecognizer? = null
    private var devanagari: TextRecognizer? = null

    // Script decision: both models run on the first frames with text, then one is kept.
    private var probeCalls = 0
    private var probeFramesWithText = 0
    private var probeLatinLetters = 0
    private var probeDevaLetters = 0
    private var useDevanagari = false
    private var decided = false

    val recognitionCount: Int get() = recognitions

    override fun onFrame(timeS: Double, frame: Bitmap) {
        val i = index++
        val wanted = if (timeS <= TextAnalysis.HEADLINE_WINDOW_S) i % 2 == 0 else i % stride == 0
        if (!wanted || recognitions >= MAX_RECOGNITIONS) return
        recognitions++
        try {
            val image = InputImage.fromBitmap(frame, 0)
            val text = recognise(image)
            if (text != null) observe(timeS, frame, text)
        } catch (e: Exception) {
            // A frame the recogniser cannot read is skipped.
        }
    }

    private fun latinClient() = latin ?: TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS).also { latin = it }

    private fun devanagariClient() =
        devanagari ?: TextRecognition.getClient(DevanagariTextRecognizerOptions.Builder().build()).also { devanagari = it }

    private fun recognise(image: InputImage): Text? {
        if (decided) {
            return Tasks.await((if (useDevanagari) devanagariClient() else latinClient()).process(image))
        }
        val l = Tasks.await(latinClient().process(image))
        if (probeCalls >= MAX_DEVANAGARI_PROBES) {
            decide()
            return l
        }
        probeCalls++
        val d = Tasks.await(devanagariClient().process(image))
        val lc = TextAnalysis.countLetters(l.text)
        val dc = TextAnalysis.countLetters(d.text)
        if (lc.letters > 0 || dc.letters > 0) probeFramesWithText++
        probeLatinLetters += max(lc.latin, dc.latin)
        probeDevaLetters += dc.devanagari
        if (probeFramesWithText >= PROBE_TEXT_FRAMES) decide()
        // While probing, the Devanagari model's reading is the better one when it saw Devanagari.
        return if (dc.devanagari > 0) d else l
    }

    private fun decide() {
        useDevanagari = TextAnalysis.useDevanagari(probeLatinLetters, probeDevaLetters)
        decided = true
        if (useDevanagari) {
            latin?.close()
            latin = null
        } else {
            devanagari?.close()
            devanagari = null
        }
    }

    private fun observe(timeS: Double, frame: Bitmap, text: Text) {
        if (text.textBlocks.isEmpty()) return
        val w = frame.width
        val h = frame.height
        val raster = lazy {
            val px = IntArray(w * h)
            frame.getPixels(px, 0, w, 0, 0, w, h)
            Raster(w, h, px)
        }
        val blocks = text.textBlocks
            .filter { it.boundingBox != null }
            .sortedByDescending { it.boundingBox!!.width() * it.boundingBox!!.height() }
            .take(MAX_BLOCKS_PER_FRAME)
        for (block in blocks) {
            val bb = block.boundingBox ?: continue
            val str = block.text
            val counts = TextAnalysis.countLetters(str)
            if (counts.letters + counts.emoji == 0) continue
            val words = ArrayList<WordObs>()
            // Inside a box the word rectangles reach the box edges; measure the glyphs only.
            val blockLook = GlyphPixels.measure(raster.value, PxRect(bb.left, bb.top, bb.right, bb.bottom))
            val inner = blockLook.glyphRect
            val wordBg = GlyphPixels.wordBackground(blockLook)
            for (line in block.lines) {
                for (el in line.elements) {
                    val eb = el.boundingBox ?: continue
                    val box = norm(eb.left, eb.top, eb.right, eb.bottom, w, h)
                    val wr = PxRect(eb.left, eb.top, eb.right, eb.bottom)
                    val clipped = if (inner == null) wr else PxRect(max(wr.l, inner.l), max(wr.t, inner.t), min(wr.r, inner.r), min(wr.b, inner.b))
                    val colour = if (clipped.w < 2 || clipped.h < 2) 0 else GlyphPixels.fillColour(raster.value, clipped, wordBg) ?: 0
                    words += WordObs(box, el.text.length, colour)
                }
            }
            if (words.isEmpty()) continue
            val lineScripts = block.lines.mapNotNull {
                val c = TextAnalysis.countLetters(it.text)
                TextAnalysis.classifyScript(c.latin, c.devanagari, c.other)
            }.toSet()
            seen += BlockObs(
                timeS = timeS,
                box = norm(bb.left, bb.top, bb.right, bb.bottom, w, h),
                lineCount = max(1, block.lines.size),
                words = words,
                sig = str.hashCode(),
                latin = counts.latin,
                upperLatin = counts.upperLatin,
                devanagari = counts.devanagari,
                other = counts.other,
                emoji = counts.emoji,
                hasSpeakerLabel = TextAnalysis.speakerLabel.containsMatchIn(str),
                twoLanguages = lineScripts.size >= 2,
            )
        }
    }

    private fun norm(l: Int, t: Int, r: Int, b: Int, w: Int, h: Int) = NormBox(
        (l.toDouble() / w).coerceIn(0.0, 1.0),
        (t.toDouble() / h).coerceIn(0.0, 1.0),
        (r.toDouble() / w).coerceIn(0.0, 1.0),
        (b.toDouble() / h).coerceIn(0.0, 1.0),
    )

    /**
     * Classifies the text found, measures the timing features, then re-decodes a few subtitle
     * frames at higher resolution for the colour features. [displayW] and [displayH] are the
     * displayed video size.
     */
    suspend fun finish(mmr: MediaMetadataRetriever, displayW: Int, displayH: Int): TextResult {
        val recogStep = sampleStepS * stride
        val timeline = TextAnalysis.classify(TextAnalysis.buildRuns(seen, recogStep))
        val aspect = if (displayW > 0 && displayH > 0) displayW.toDouble() / displayH else 1.0
        val timed = TextAnalysis.measureTiming(timeline, aspect)
        if (!timed.hasSubtitles || timed.script == null || timed.script == "other") {
            return TextAnalysis.merge(timed, emptyList())
        }
        val picks = TextAnalysis.pickRefine(timeline.subtitle, MAX_HIRES_FRAMES)
        val byTime = picks.associateBy { it.timeS }
        val looks = ArrayList<RefineLook>()
        val (hw, hh) = hiresSize(displayW, displayH)
        FrameSampler.runAt(mmr, picks.map { it.timeS }, hw, hh) { timeS, bmp ->
            val o = byTime[timeS] ?: return@runAt
            val px = IntArray(bmp.width * bmp.height)
            bmp.getPixels(px, 0, bmp.width, 0, 0, bmp.width, bmp.height)
            val raster = Raster(bmp.width, bmp.height, px)
            val look = GlyphPixels.measure(raster, rect(o.box, bmp.width, bmp.height))
            // Inside a box the recogniser's word rectangles reach the box edges; measure the glyphs only.
            val inner = look.glyphRect
            val inks = o.words.map { wd ->
                val wr = rect(wd.box, bmp.width, bmp.height)
                val clipped = if (inner == null) wr else PxRect(max(wr.l, inner.l), max(wr.t, inner.t), min(wr.r, inner.r), min(wr.b, inner.b))
                if (clipped.w < 2 || clipped.h < 2) WordInk(null, 0) else GlyphPixels.wordInk(raster, clipped, GlyphPixels.wordBackground(look))
            }
            val wordColours = inks.map { it.color ?: 0 }
            looks += RefineLook(look, TextAnalysis.highlightFrom(wordColours, look.textColor), wordColours, inks.map { it.heightPx }, bmp.height)
        }
        return TextAnalysis.merge(timed, looks)
    }

    private fun rect(b: NormBox, w: Int, h: Int) = PxRect(
        (b.l * w).roundToInt(), (b.t * h).roundToInt(), (b.r * w).roundToInt(), (b.b * h).roundToInt(),
    )

    fun close() {
        latin?.close()
        devanagari?.close()
        latin = null
        devanagari = null
    }

    companion object {
        /** Frames recognised per video. */
        const val MAX_RECOGNITIONS = 150

        /** Extra Devanagari-model calls while deciding the script. */
        const val MAX_DEVANAGARI_PROBES = 20

        /** The script is decided after this many probed frames that show text. */
        const val PROBE_TEXT_FRAMES = 6

        const val MAX_BLOCKS_PER_FRAME = 8

        /** Frames re-decoded at higher resolution for colour measures. */
        const val MAX_HIRES_FRAMES = 12
        const val HIRES_LONG_SIDE = 960

        /** Sample stride after the first 3 s so that [MAX_RECOGNITIONS] is not exceeded. */
        fun strideFor(totalSamples: Int): Int =
            max(2, ceil(max(totalSamples, 1).toDouble() / (MAX_RECOGNITIONS - 8)).toInt())

        fun hiresSize(displayW: Int, displayH: Int): Pair<Int, Int> {
            if (displayW <= 0 || displayH <= 0) return HIRES_LONG_SIDE to HIRES_LONG_SIDE
            val scale = min(1.0, HIRES_LONG_SIDE.toDouble() / max(displayW, displayH))
            return max(1, (displayW * scale).toInt()) to max(1, (displayH * scale).toInt())
        }
    }
}
