package dev.storyforge.media_engine

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.os.Build
import android.text.Layout
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import android.text.style.ForegroundColorSpan
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import kotlin.math.max
import kotlin.math.min

/** A subtitle chunk on the output timeline (plan overlays.subtitles). */
internal data class PlanSubtitle(
    val startUs: Long,
    val endUs: Long,
    val text: String,
    /** (word, startUs, endUs) in output time. */
    val words: List<Triple<String, Long, Long>>,
    val style: String,
    val y: Double,
    val scale: Double,
    /** Horizontal centre of the block, fraction of the width (the user can drag it). */
    val x: Double = 0.5,
    /** Key word indexes, emoji, speaker name and colour, translated second line (by style). */
    val keys: Set<Int> = emptySet(),
    val emoji: String? = null,
    val speaker: String? = null,
    val speakerColor: Int? = null,
    val second: String? = null,
)

/**
 * Burns subtitles into the export, drawn exactly like the Flutter preview overlay
 * (subtitle_overlay.dart): sizes relative to a 1080-wide frame, 60 px side margins, centred,
 * up to two lines, block top at `y * height - fontSize`, current word in yellow.
 *
 * A full-frame bitmap is redrawn only when the visible text or the highlighted word changes.
 */
@UnstableApi
internal class SubtitleOverlay(
    private val width: Int,
    private val height: Int,
    subtitles: List<PlanSubtitle>,
    /** With a look (subtitles in plans from this version on) lines are drawn by SubtitleLookDraw. */
    private val context: android.content.Context? = null,
    private val look: SubtitleLook? = null,
) : BitmapOverlay() {
    private val items = subtitles.sortedBy { it.startUs }
    private val blank = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    private val frame = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    private var shownKey: Long = Long.MIN_VALUE
    private var cursor = 0

    private val typeface: Typeface =
        if (Build.VERSION.SDK_INT >= 28) Typeface.create(Typeface.DEFAULT, 800, false) else Typeface.DEFAULT_BOLD
    private val semi: Typeface =
        if (Build.VERSION.SDK_INT >= 28) Typeface.create(Typeface.DEFAULT, 600, false) else Typeface.DEFAULT_BOLD

    override fun getBitmap(presentationTimeUs: Long): Bitmap {
        val index = find(presentationTimeUs) ?: return blank.also { shownKey = Long.MIN_VALUE }
        val s = items[index]
        if (look != null && context != null) {
            val key = index.toLong() * 1_000_003L + SubtitleLookDraw.key(s, presentationTimeUs, look)
            if (key != shownKey) {
                frame.eraseColor(Color.TRANSPARENT)
                SubtitleLookDraw.draw(Canvas(frame), context, width, height, s, presentationTimeUs, look)
                shownKey = key
            }
            return frame
        }
        val highlighted = if (s.style == "highlight" && !edited(s)) {
            s.words.indexOfFirst { presentationTimeUs >= it.second && presentationTimeUs < it.third + 80_000 }
        } else {
            -1
        }
        val key = index.toLong() * 1000 + (highlighted + 1)
        if (key != shownKey) {
            draw(s, highlighted)
            shownKey = key
        }
        return frame
    }

    private fun find(t: Long): Int? {
        // Playback moves forward: start the search where the last one ended.
        if (cursor >= items.size || (cursor > 0 && items[cursor].startUs > t)) cursor = 0
        for (i in cursor until items.size) {
            val s = items[i]
            if (s.startUs > t) break
            if (t < s.endUs) {
                cursor = i
                return i
            }
        }
        return null
    }

    private fun edited(s: PlanSubtitle) = s.words.isNotEmpty() && s.words.joinToString(" ") { it.first } != s.text

    private fun draw(s: PlanSubtitle, highlighted: Int) {
        frame.eraseColor(Color.TRANSPARENT)
        val canvas = Canvas(frame)
        val k = minOf(width, height) / 1080f // shorter side: landscape exports stay readable
        val fontSize = (76 * k * s.scale).toFloat()
        val card = s.style == "boxed" || s.style == "caption"
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = fontSize
            // Captions: dark text on the brand amber card, like the preview.
            color = if (s.style == "caption") Color.rgb(26, 14, 6) else Color.WHITE
            typeface = if (s.style == "minimal") semi else this@SubtitleOverlay.typeface
            if (!card) setShadowLayer(fontSize * 0.12f, 0f, fontSize * 0.04f, Color.argb(217, 0, 0, 0))
        }

        val text = SpannableStringBuilder()
        if (s.words.isEmpty() || edited(s)) {
            text.append(s.text)
        } else {
            s.words.forEachIndexed { i, w ->
                val start = text.length
                text.append(w.first)
                if (i == highlighted) {
                    text.setSpan(ForegroundColorSpan(Color.rgb(255, 212, 59)), start, text.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                }
                if (i < s.words.size - 1) text.append(' ')
            }
        }
        // The block is centred on x and as wide as fits on both sides (60 px margins at 1080).
        val half = max(0.15f * width, min(s.x.toFloat(), 1f - s.x.toFloat()) * width - 60 * k)
        val boxWidth = (2 * half).toInt()
        val layout = StaticLayout.Builder.obtain(text, 0, text.length, paint, boxWidth)
            .setAlignment(Layout.Alignment.ALIGN_CENTER)
            .setLineSpacing(0f, 1.15f)
            .setIncludePad(false)
            .setMaxLines(2)
            .setEllipsize(TextUtils.TruncateAt.END)
            .build()

        val left = s.x.toFloat() * width - half
        val top = (height * s.y - fontSize).toFloat()
        if (card) {
            var minX = Float.MAX_VALUE
            var maxX = 0f
            for (line in 0 until layout.lineCount) {
                minX = min(minX, layout.getLineLeft(line))
                maxX = max(maxX, layout.getLineRight(line))
            }
            val padX = fontSize * 0.35f
            val padY = fontSize * 0.12f
            val r = fontSize * 0.22f
            val box = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = if (s.style == "caption") Color.argb(235, 255, 138, 61) else Color.argb(184, 0, 0, 0)
            }
            canvas.drawRoundRect(
                RectF(left + minX - padX, top - padY, left + maxX + padX, top + layout.height + padY),
                r,
                r,
                box,
            )
        }
        canvas.save()
        canvas.translate(left, top)
        layout.draw(canvas)
        canvas.restore()
    }
}
