package dev.storyforge.media_engine

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.os.Build
import android.text.Layout
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import android.text.style.CharacterStyle
import android.text.style.LineHeightSpan
import android.text.style.RelativeSizeSpan
import android.text.style.UpdateAppearance
import io.flutter.FlutterInjector
import org.json.JSONObject
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * How subtitles are drawn: the plan's `subtitle_look`, written by SubtitleLook.toJson() in
 * lib/features/edit/subtitle_look.dart. The Flutter preview (SubtitleLine in subtitle_overlay.dart)
 * draws from the same values the same way; keep the two in step.
 */
internal data class SubtitleLook(
    val font: String = "system",
    val weight: Int = 800,
    val uppercase: Boolean = false,
    val size: Double = 1.0,
    val letterSpacing: Double = 0.0,
    val text: Int = Color.WHITE,
    val highlight: Int = 0xFFFFD43B.toInt(),
    val highlightMode: String = "spoken",
    val outline: Int? = null,
    val outlineWidth: Double = 0.0,
    val shadow: Boolean = true,
    val box: String = "none",
    val boxColor: Int = 0xB8000000.toInt(),
    val gradientEnd: Int? = null,
    val depth: Int = 0,
    val depthColor: Int = 0xFF1A1A1A.toInt(),
    val effect: String = "none",
    val window: Int = 0,
    val bilingual: Boolean = false,
    val secondColor: Int = 0xFFFFD43B.toInt(),
    /** Capitals touch Latin letters only (an applied style decided them). */
    val latinOnlyCaps: Boolean = false,
) {
    /** [s] in capitals as this look wants them. Mirrors SubtitleLook.caps in subtitle_look.dart. */
    fun caps(s: String): String {
        if (!uppercase) return s
        if (!latinOnlyCaps) return s.uppercase()
        val out = StringBuilder(s.length)
        var i = 0
        while (i < s.length) {
            val cp = s.codePointAt(i)
            val latin = cp in 0x41..0x24F || cp in 0x1E00..0x1EFF
            val c = String(Character.toChars(cp))
            out.append(if (latin) c.uppercase() else c)
            i += Character.charCount(cp)
        }
        return out.toString()
    }

    companion object {
        fun parse(o: JSONObject): SubtitleLook {
            fun color(key: String, d: Int?): Int? = if (o.isNull(key) || !o.has(key)) d else o.getLong(key).toInt()
            return SubtitleLook(
                font = o.optString("font", "system"),
                weight = o.optInt("weight", 800),
                uppercase = o.optBoolean("uppercase", false),
                size = o.optDouble("size", 1.0),
                letterSpacing = o.optDouble("letter_spacing", 0.0),
                text = color("text", Color.WHITE)!!,
                highlight = color("highlight", 0xFFFFD43B.toInt())!!,
                highlightMode = o.optString("highlight_mode", "spoken"),
                outline = color("outline", null),
                outlineWidth = o.optDouble("outline_width", 0.0),
                shadow = o.optBoolean("shadow", true),
                box = o.optString("box", "none"),
                boxColor = color("box_color", 0xB8000000.toInt())!!,
                gradientEnd = color("gradient_end", null),
                depth = o.optInt("depth", 0),
                depthColor = color("depth_color", 0xFF1A1A1A.toInt())!!,
                effect = o.optString("effect", "none"),
                window = o.optInt("window", 0),
                bilingual = o.optBoolean("bilingual", false),
                secondColor = color("second_color", 0xFFFFD43B.toInt())!!,
                latinOnlyCaps = o.optBoolean("uppercase_latin_only", false),
            )
        }
    }
}

/** One piece of a line: 0 = normal, 1 = highlighted, 2 = hidden (keeps its space). */
internal data class SubPart(val text: String, val kind: Int, val scale: Float = 1f)

internal object SubtitleLookDraw {
    private val fontFiles = mapOf(
        "montserratBlack" to "fonts/Montserrat-Black.ttf",
        "luckiestGuy" to "fonts/LuckiestGuy-Regular.ttf",
        "bebasNeue" to "fonts/BebasNeue-Regular.ttf",
        "courierPrime" to "fonts/CourierPrime-Bold.ttf",
    )
    private val cache = mutableMapOf<String, Typeface>()

    /** The bundled font from the Flutter assets of this package, or the system font. */
    fun typeface(context: Context, look: SubtitleLook): Typeface = cache.getOrPut("${look.font}:${look.weight}") {
        val file = fontFiles[look.font]
        if (file != null) {
            try {
                val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(file, "media_engine")
                return@getOrPut Typeface.createFromAsset(context.assets, key)
            } catch (e: Exception) {
                // Asset missing (should not happen): fall back to the system font below.
            }
        }
        if (Build.VERSION.SDK_INT >= 28) {
            Typeface.create(Typeface.DEFAULT, look.weight.coerceIn(100, 1000), false)
        } else if (look.weight >= 600) {
            Typeface.DEFAULT_BOLD
        } else {
            Typeface.DEFAULT
        }
    }

    /** Mirrors subtitleParts() in subtitle_overlay.dart (times in microseconds here). */
    fun parts(s: PlanSubtitle, t: Long, look: SubtitleLook): List<SubPart> {
        val timed = s.words.isNotEmpty() && s.words.joinToString(" ") { it.first } == s.text
        val words = if (timed) {
            s.words
        } else {
            s.text.split(Regex("\\s+")).filter { it.isNotEmpty() }.map { Triple(it, s.startUs, s.endUs) }
        }
        var active = -1
        var spoken = -1
        if (timed) {
            for (i in words.indices) {
                if (t >= words[i].second) spoken = i
                if (active < 0 && t >= words[i].second && t < words[i].third + 80_000) active = i
            }
        }
        var from = 0
        var to = words.size
        if (look.window > 0 && timed && words.isNotEmpty()) {
            val group = max(0, if (active >= 0) active else spoken) / look.window
            from = group * look.window
            to = min(words.size, from + look.window)
        }
        val out = mutableListOf<SubPart>()
        for (i in from until to) {
            val (raw, st, en) = words[i]
            val w = look.caps(raw)
            var kind = when (look.highlightMode) {
                "spoken" -> if (i == active) 1 else 0
                "karaoke" -> if (timed && t >= st) 1 else 0
                "keywords" -> if (i in s.keys) 1 else 0
                else -> 0
            }
            var scale = 1f
            var shown = w
            var tail = ""
            if (timed && look.effect == "bounce") {
                if (t < st) {
                    kind = 2
                } else {
                    val a = t - st
                    scale = if (a < 70_000) 1.25f else if (a < 140_000) 1.1f else 1f
                }
            } else if (timed && look.effect == "typewriter") {
                if (t < st) {
                    kind = 2
                } else if (t < en && w.length > 1) {
                    val n = ceil(w.length * (t - st).toDouble() / max(10_000L, en - st)).toInt().coerceIn(1, w.length)
                    shown = w.substring(0, n)
                    tail = w.substring(n)
                }
            } else if (look.effect == "pop" && i == active) {
                scale = 1.18f
            }
            out += SubPart(shown, kind, scale)
            if (tail.isNotEmpty()) out += SubPart(tail, 2)
            if (i < to - 1) out += SubPart(" ", if (kind == 2) 2 else 0)
        }
        return out
    }

    /** Sets the colour of a run, and drops the shadow where nothing should cast one. */
    private class PaintSpan(private val color: Int, private val noShadow: Boolean) : CharacterStyle(), UpdateAppearance {
        override fun updateDrawState(tp: TextPaint) {
            tp.color = color
            if (noShadow) tp.clearShadowLayer()
        }
    }

    private fun spans(s: PlanSubtitle, parts: List<SubPart>, look: SubtitleLook, layer: String): SpannableStringBuilder {
        val b = SpannableStringBuilder()
        fun add(text: String, color: Int, noShadow: Boolean, scale: Float) {
            val start = b.length
            b.append(text)
            b.setSpan(PaintSpan(color, noShadow), start, b.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            if (scale != 1f) b.setSpan(RelativeSizeSpan(scale), start, b.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        val textColor = s.speakerColor ?: look.text
        fun colourOf(kind: Int, decorative: Boolean = true): Int {
            if (kind == 2 || (!decorative && layer != "fill")) return Color.TRANSPARENT
            return when (layer) {
                "outline" -> look.outline ?: Color.TRANSPARENT
                "depth" -> look.depthColor
                else -> if (kind == 1) look.highlight else textColor
            }
        }
        val noShadow = layer != "fill" || !look.shadow
        s.speaker?.let { add("${it.uppercase()}: ", colourOf(0, decorative = false), true, 0.6f) }
        for (p in parts) add(p.text, colourOf(p.kind), noShadow || p.kind == 2, p.scale)
        s.emoji?.let { add(" $it", colourOf(0, decorative = false), true, 1f) }
        if (look.bilingual && s.second != null) {
            val second = look.caps(s.second)
            add("\n$second", if (layer == "fill") look.secondColor else colourOf(0), noShadow, 0.72f)
        }
        return b
    }

    /**
     * Lines exactly 1.15 font sizes tall, ascent and descent scaled alike: what Flutter's
     * `height: 1.15` does in the preview. (setLineSpacing would multiply the font's own line
     * height, which is taller than its size for most fonts.)
     */
    private class LineHeight(private val scale: Float) : LineHeightSpan {
        override fun chooseHeight(text: CharSequence, start: Int, end: Int, spanstartv: Int, lineHeight: Int, fm: Paint.FontMetricsInt) {
            fm.ascent = (fm.ascent * scale).roundToInt()
            fm.descent = (fm.descent * scale).roundToInt()
            fm.top = fm.ascent
            fm.bottom = fm.descent
        }
    }

    private fun layout(text: CharSequence, paint: TextPaint, width: Int, maxLines: Int): StaticLayout {
        val fm = paint.fontMetrics
        val spanned = SpannableStringBuilder(text)
        spanned.setSpan(LineHeight(1.15f * paint.textSize / (fm.descent - fm.ascent)), 0, spanned.length, Spanned.SPAN_INCLUSIVE_INCLUSIVE)
        val b = StaticLayout.Builder.obtain(spanned, 0, spanned.length, paint, width)
            .setAlignment(Layout.Alignment.ALIGN_CENTER)
            .setLineSpacing(0f, 1f)
            .setIncludePad(false)
            .setMaxLines(maxLines)
            .setEllipsize(TextUtils.TruncateAt.END)
        // Emoji and other scripts come from fallback fonts; their taller lines must not count.
        if (Build.VERSION.SDK_INT >= 28) b.setUseLineSpacingFromFallbacks(false)
        return b.build()
    }

    /** Draws [s] at time [t] into [canvas] of [width] x [height] (output pixels). */
    fun draw(canvas: Canvas, context: Context, width: Int, height: Int, s: PlanSubtitle, t: Long, look: SubtitleLook) {
        val parts = parts(s, t, look)
        val k = minOf(width, height) / 1080f
        val fontSize = (76 * k * s.scale * look.size).toFloat()
        val face = typeface(context, look)
        // Exact (unhinted) glyph advances, as Flutter measures them: lines break at the same words.
        fun paint(): TextPaint = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG).apply {
            textSize = fontSize
            typeface = face
            letterSpacing = look.letterSpacing.toFloat()
        }
        val half = max(0.15f * width, min(s.x.toFloat(), 1f - s.x.toFloat()) * width - 60 * k)
        val boxWidth = (2 * half).toInt()
        val maxLines = if (look.bilingual) 4 else 2
        val fillPaint = paint().apply {
            if (look.shadow) setShadowLayer(fontSize * 0.12f, 0f, fontSize * 0.04f, Color.argb(217, 0, 0, 0))
        }
        val fill = layout(spans(s, parts, look, "fill"), fillPaint, boxWidth, maxLines)
        val left = s.x.toFloat() * width - half
        val top = (height * s.y - fontSize).toFloat()

        if (look.box != "none") {
            var minX = Float.MAX_VALUE
            var maxX = 0f
            for (line in 0 until fill.lineCount) {
                minX = min(minX, fill.getLineLeft(line))
                maxX = max(maxX, fill.getLineRight(line))
            }
            val bubble = look.box == "bubble"
            val padX = fontSize * if (bubble) 0.5f else 0.35f
            val padY = fontSize * if (bubble) 0.2f else 0.12f
            val r = fontSize * if (bubble) 0.5f else 0.22f
            val boxPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = look.boxColor }
            canvas.drawRoundRect(RectF(left + minX - padX, top - padY, left + maxX + padX, top + fill.height + padY), r, r, boxPaint)
        }
        val step = 0.02f * fontSize
        if (look.depth > 0) {
            val depth = layout(spans(s, parts, look, "depth"), paint(), boxWidth, maxLines)
            for (d in look.depth downTo 1) {
                canvas.save()
                canvas.translate(left + d * step, top + d * step)
                depth.draw(canvas)
                canvas.restore()
            }
        }
        if (look.outline != null && look.outlineWidth > 0) {
            val strokePaint = paint().apply {
                style = Paint.Style.STROKE
                strokeWidth = (look.outlineWidth * fontSize * 2).toFloat()
                strokeJoin = Paint.Join.ROUND
            }
            val outline = layout(spans(s, parts, look, "outline"), strokePaint, boxWidth, maxLines)
            canvas.save()
            canvas.translate(left, top)
            outline.draw(canvas)
            canvas.restore()
        }
        look.gradientEnd?.let { end ->
            fillPaint.shader = LinearGradient(0f, 0f, 0f, fill.height.toFloat(), look.text, end, Shader.TileMode.CLAMP)
        }
        canvas.save()
        canvas.translate(left, top)
        fill.draw(canvas)
        canvas.restore()
    }

    /** Changes whenever what [draw] would show changes (the bitmap is redrawn only then). */
    fun key(s: PlanSubtitle, t: Long, look: SubtitleLook): Int = parts(s, t, look).hashCode()
}