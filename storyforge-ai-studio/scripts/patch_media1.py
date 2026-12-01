"""Native support for user media: video layers, GIF frames, voice and overlay volume."""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
K = "mobile/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine"


def rd(rel):
    return (ROOT / rel).read_text(encoding="utf-8").replace("\r\n", "\n")


def wr(rel, s):
    (ROOT / rel).write_text(s, encoding="utf-8", newline="\n")
    print("ok", rel)


def sub(rel, old, new):
    s = rd(rel)
    if new in s:
        print("already", rel)
        return
    if s.count(old) != 1:
        raise SystemExit(f"{rel}: {s.count(old)} matches for {old[:90]!r}")
    wr(rel, s.replace(old, new))


# ---------------------------------------------------------------- gain in the audio processor
FA = f"{K}/FadeAudioProcessor.kt"
sub(FA, "internal class FadeAudioProcessor(private val fadeMs: Int, private val itemDurationUs: Long) : BaseAudioProcessor() {",
    "internal class FadeAudioProcessor(\n    private val fadeMs: Int,\n    private val itemDurationUs: Long,\n    /** Volume of this item: 1 = unchanged, 0 = silent, above 1 = louder (clipped at full scale). */\n    private val gain: Float = 1f,\n) : BaseAudioProcessor() {")
sub(FA, "    override fun isActive(): Boolean = fadeMs > 0 && super.isActive()", "    override fun isActive(): Boolean = (fadeMs > 0 || gain != 1f) && super.isActive()")
sub(FA, "            var gain = 1.0\n            if (fadeFrames > 0) {\n                gain = min(1.0, (frameIndex + 1).toDouble() / fadeFrames)\n                if (totalFrames > 0) gain = min(gain, ((totalFrames - frameIndex).coerceAtLeast(0)).toDouble() / fadeFrames)\n            }",
    "            var g = gain.toDouble()\n            if (fadeFrames > 0) {\n                var fade = min(1.0, (frameIndex + 1).toDouble() / fadeFrames)\n                if (totalFrames > 0) fade = min(fade, ((totalFrames - frameIndex).coerceAtLeast(0)).toDouble() / fadeFrames)\n                g *= fade\n            }")
sub(FA, "out.putFloat((input.getFloat() * gain).toFloat())", "out.putFloat((input.getFloat() * g).toFloat().coerceIn(-1f, 1f))")
sub(FA, "out.putShort((input.getShort() * gain).toInt().coerceIn(-32768, 32767).toShort())", "out.putShort((input.getShort() * g).toInt().coerceIn(-32768, 32767).toShort())")

# ---------------------------------------------------------------- plan model
PK = f"{K}/Plan.kt"
sub(PK, "    val images: List<PlanImage> = emptyList(),\n", "    val images: List<PlanImage> = emptyList(),\n    /** Videos added by the user, composited over the edit as extra video layers. */\n    val videos: List<PlanVideoOverlay> = emptyList(),\n    /** Volume of the speech and the video's own sound: 1 = as recorded. */\n    val voiceGain: Double = 1.0,\n")
sub(PK, "/** Where a clip's voice comes from", '''/** A video added by the user (plan overlays.videos). Times are on the output timeline. */
internal data class PlanVideoOverlay(
    val startUs: Long,
    val endUs: Long,
    val path: String,
    /** "full" fills the frame; "card" is a tile. */
    val layout: String,
    /** Centre as fractions of the frame, and the user's size (1 = as laid out). */
    val x: Double,
    val y: Double,
    val scale: Double,
    val crop: PlanCrop,
    val volume: Double,
    val muted: Boolean,
    /** Size of the whole source as the viewer sees it (before the crop). */
    val srcW: Int,
    val srcH: Int,
    val hasAudio: Boolean,
    val srcDurationUs: Long,
) {
    val cropAspect: Double get() = (crop.w * srcW) / (crop.h * srcH).coerceAtLeast(1e-6)
}

/**
 * Size in pixels of an overlay box before the user's pinch scale. Full screen covers the frame
 * (cropping what sticks out); a tile is at most 60% of the width and 40% of the height.
 * Mirrors `overlayBox` in lib/features/editor/render_plan.dart.
 */
internal fun overlayBox(layout: String, aspect: Double, w: Int, h: Int): Pair<Double, Double> {
    val a = aspect.coerceIn(0.05, 20.0)
    return if (layout == "full") {
        if (a >= w.toDouble() / h) (h * a) to h.toDouble() else w.toDouble() to (w / a)
    } else {
        val bw = minOf(0.6 * w, 0.4 * h * a)
        bw to (bw / a)
    }
}

/** Where a clip's voice comes from''')
sub(PK, '                        layout = if (p.optString("layout") == "card") "card" else "full",\n',
    '                        layout = if (p.optString("layout") == "card") "card" else "full",\n                        gif = p.optBoolean("gif", false),\n')
sub(PK, "            val subtitles = overlays(\"subtitles\")",
    '''            val videos = root.optJSONObject("overlays")?.optJSONArray("videos")?.let { arr ->
                (0 until arr.length()).map { arr.getJSONObject(it) }.mapNotNull { o ->
                    val p = o.getJSONObject("payload")
                    val path = p.optString("path", "")
                    val c = p.optJSONObject("crop")
                    val srcW = p.optInt("src_w", 0)
                    val srcH = p.optInt("src_h", 0)
                    if (path.isEmpty() || srcW <= 0 || srcH <= 0) null else PlanVideoOverlay(
                        startUs = us(o.getDouble("start")),
                        endUs = us(o.getDouble("end")),
                        path = path,
                        layout = if (p.optString("layout") == "card") "card" else "full",
                        x = p.optDouble("x", 0.5),
                        y = p.optDouble("y", 0.5),
                        scale = p.optDouble("scale", 1.0),
                        crop = if (c == null) PlanCrop(0.0, 0.0, 1.0, 1.0) else PlanCrop(c.getDouble("x"), c.getDouble("y"), c.getDouble("w"), c.getDouble("h")),
                        volume = p.optDouble("volume", 1.0),
                        muted = p.optBoolean("muted", false),
                        srcW = srcW,
                        srcH = srcH,
                        hasAudio = p.optBoolean("has_audio", true),
                        srcDurationUs = us(p.optDouble("src_duration_s", 0.0)),
                    )
                }
            } ?: emptyList()
            val subtitles = overlays("subtitles")''')
sub(PK, "                images = images,\n", "                images = images,\n                videos = videos,\n                voiceGain = voice.optDouble(\"volume\", 1.0),\n")

# ---------------------------------------------------------------- composition: voice gain and video layers
PC = f"{K}/PlanComposition.kt"
sub(PC, "Effects(listOf<AudioProcessor>(FadeAudioProcessor(plan.fadeMs, lengthUs)), emptyList<Effect>()),", "Effects(\n                                    listOf<AudioProcessor>(FadeAudioProcessor(plan.fadeMs, lengthUs, plan.voiceGain.toFloat())),\n                                    emptyList<Effect>(),\n                                ),")
sub(PC, "        val builder = Composition.Builder(sequences)\n",
    "        // Videos the user added: one extra video layer each (hardware decoded, sound in step).\n        plan.videos.forEach { sequences += videoOverlaySequence(plan, it) }\n        val builder = Composition.Builder(sequences)\n        if (plan.videos.isNotEmpty()) builder.setVideoCompositorSettings(OverlayCompositor(plan))\n")
sub(PC, "    private fun mediaItem(uri: String, seg: PlanSegment): MediaItem =",
    '''    /** [gap, the video, nothing]: the layer exists only while the video plays. */
    private fun videoOverlaySequence(plan: Plan, v: PlanVideoOverlay): EditedMediaItemSequence {
        val wanted = (v.endUs - v.startUs).coerceAtLeast(100_000)
        val lengthUs = if (v.srcDurationUs > 0) minOf(wanted, v.srcDurationUs) else wanted
        val withAudio = v.hasAudio && !v.muted && v.volume > 0.001
        val effects = mutableListOf<Effect>()
        val c = v.crop
        if (!c.isFull) {
            effects += Crop(
                (2 * c.x - 1).toFloat(),
                (2 * (c.x + c.w) - 1).toFloat(),
                (1 - 2 * (c.y + c.h)).toFloat(),
                (1 - 2 * c.y).toFloat(),
            )
        }
        // Stretched to the frame's shape here and shrunk back by the compositor to the box's shape
        // (see OverlayCompositor): the picture keeps its own proportions.
        effects += Presentation.createForWidthAndHeight(plan.width, plan.height, Presentation.LAYOUT_STRETCH_TO_FIT)
        val mediaItem = MediaItem.Builder()
            .setUri(Uris.parse(v.path))
            .setClippingConfiguration(MediaItem.ClippingConfiguration.Builder().setEndPositionMs(lengthUs / 1000).build())
            .build()
        val audio: List<AudioProcessor> =
            if (withAudio) listOf(FadeAudioProcessor(20, lengthUs, v.volume.toFloat())) else emptyList()
        val item = EditedMediaItem.Builder(mediaItem)
            .setRemoveAudio(!withAudio)
            .apply { if (v.srcDurationUs > 0) setDurationUs(v.srcDurationUs) }
            .setEffects(Effects(audio, effects))
            .build()
        val tracks = if (withAudio) setOf(C.TRACK_TYPE_VIDEO, C.TRACK_TYPE_AUDIO) else setOf(C.TRACK_TYPE_VIDEO)
        return EditedMediaItemSequence.Builder(tracks).apply {
            if (v.startUs > 0) addGap(v.startUs)
            addItem(item)
        }.build()
    }

    /** Places each added video: box, position, pinch size, and invisible outside its time. */
    private class OverlayCompositor(private val plan: Plan) : VideoCompositorSettings {
        override fun getOutputSize(inputSizes: List<Size>): Size = Size(plan.width, plan.height)

        override fun getOverlaySettings(inputId: Int, presentationTimeUs: Long): OverlaySettings {
            // Input 0 is the edit itself; the added videos follow in plan order.
            val v = plan.videos.getOrNull(inputId - 1) ?: return StaticOverlaySettings.Builder().build()
            val t = presentationTimeUs
            if (t < v.startUs || t >= v.endUs) return StaticOverlaySettings.Builder().setAlphaScale(0f).build()
            val fade = minOf(250_000L, (v.endUs - v.startUs) / 3)
            val alpha = minOf(1f, minOf((t - v.startUs).toFloat() / fade, (v.endUs - t).toFloat() / fade)).coerceIn(0f, 1f)
            val (bw, bh) = overlayBox(v.layout, v.cropAspect, plan.width, plan.height)
            val u = v.scale
            return StaticOverlaySettings.Builder()
                .setAlphaScale(alpha)
                .setScale((bw * u / plan.width).toFloat(), (bh * u / plan.height).toFloat())
                .setBackgroundFrameAnchor((2 * v.x - 1).toFloat(), (1 - 2 * v.y).toFloat())
                .build()
        }
    }

    private fun mediaItem(uri: String, seg: PlanSegment): MediaItem =''')
sub(PC, "import androidx.media3.common.Effect\n", "import androidx.media3.common.Effect\nimport androidx.media3.common.OverlaySettings\nimport androidx.media3.common.VideoCompositorSettings\nimport androidx.media3.common.util.Size\nimport androidx.media3.effect.StaticOverlaySettings\n")

# ---------------------------------------------------------------- GIFs in the picture overlay
IO = f"{K}/ImageOverlay.kt"
sub(IO, "    val scale: Double = 1.0,\n)\n", "    val scale: Double = 1.0,\n    /** An animated GIF: its frames play from the moment the picture appears, looping. */\n    val gif: Boolean = false,\n)\n")
sub(IO, "import android.graphics.Matrix\n", "import android.graphics.Matrix\nimport android.graphics.Movie\n")
sub(
    IO,
    "    override fun getBitmap(presentationTimeUs: Long): Bitmap {\n        val i = find(presentationTimeUs) ?: return blank\n",
    '''    private val movies = ConcurrentHashMap<Int, Movie>()
    private val gifSrc = HashMap<Int, Bitmap>()
    private val gifOut = HashMap<Int, Bitmap>()
    private val gifFrame = HashMap<Int, Int>()
    private val notGif = ConcurrentHashMap.newKeySet<Int>()

    private fun movieOf(i: Int): Movie? {
        if (!items[i].gif || i in notGif) return null
        movies[i]?.let { return it }
        val m = try {
            Movie.decodeFile(items[i].path.removePrefix("file://"))
        } catch (e: Throwable) {
            null
        }
        if (m == null || m.width() <= 0 || m.height() <= 0) {
            notGif += i // a still image with a .gif name: the normal path draws it
            return null
        }
        movies[i] = m
        return m
    }

    /** The GIF frame for [t], drawn in place at 15 frames a second. */
    private fun gifBitmap(i: Int, t: Long, movie: Movie): Bitmap {
        val img = items[i]
        val duration = movie.duration().let { if (it <= 0) 1000 else it }
        val ms = (((t - img.startUs) / 1000).coerceAtLeast(0) % duration).toInt()
        val frame = ms / 66
        val cached = gifOut[i]
        if (cached != null && gifFrame[i] == frame) return cached
        val src = gifSrc.getOrPut(i) { Bitmap.createBitmap(movie.width(), movie.height(), Bitmap.Config.ARGB_8888) }
        src.eraseColor(Color.TRANSPARENT)
        movie.setTime(ms)
        movie.draw(Canvas(src), 0f, 0f)
        val out = gifOut.getOrPut(i) {
            if (img.layout == "card") {
                val (w, h, _) = cardSize(src.width, src.height)
                Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            } else {
                Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            }
        }
        out.eraseColor(Color.TRANSPARENT)
        if (img.layout == "card") drawCard(Canvas(out), src, out.width, out.height) else drawCover(Canvas(out), src)
        gifFrame[i] = frame
        return out
    }

    override fun getBitmap(presentationTimeUs: Long): Bitmap {
        val i = find(presentationTimeUs) ?: return blank
        movieOf(i)?.let { return gifBitmap(i, presentationTimeUs, it) }
''',
)
sub(IO, "        if (i == null || ready[i] == null) return HIDDEN\n", "        if (i == null || (ready[i] == null && movies[i] == null)) return HIDDEN\n")
# cover / card refactor: drawing separated from allocation
s = rd(IO)
a = s.index("    /** Cropped to fill the whole frame, centred. */")
b = s.index("    private fun easeOut")
s = (
    s[:a]
    + '''    /** Cropped to fill the whole frame, centred. */
    private fun cover(src: Bitmap): Bitmap {
        val out = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        drawCover(Canvas(out), src)
        src.recycle()
        return out
    }

    private fun drawCover(canvas: Canvas, src: Bitmap) {
        val scale = max(width.toFloat() / src.width, height.toFloat() / src.height)
        val m = Matrix().apply {
            postScale(scale, scale)
            postTranslate((width - src.width * scale) / 2f, (height - src.height * scale) / 2f)
        }
        canvas.drawBitmap(src, m, Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG))
    }

    /** Width, height and padding of the card bitmap for a [srcW] x [srcH] picture. */
    private fun cardSize(srcW: Int, srcH: Int): Triple<Int, Int, Float> {
        val k = minOf(width, height) / 1080f
        val scale = min(min(width * CARD_W / srcW, height * CARD_H / srcH), 2f)
        val pad = 36 * k
        return Triple((srcW * scale + 2 * pad).toInt(), (srcH * scale + 2 * pad).toInt(), pad)
    }

    /** Whole picture with rounded corners, a thin white edge and a soft shadow. */
    private fun card(src: Bitmap): Bitmap {
        val (w, h, _) = cardSize(src.width, src.height)
        val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        drawCard(Canvas(out), src, w, h)
        src.recycle()
        return out
    }

    private fun drawCard(canvas: Canvas, src: Bitmap, outW: Int, outH: Int) {
        val k = minOf(width, height) / 1080f
        val pad = 36 * k
        val edge = 6 * k
        val radius = 32 * k
        val rect = RectF(pad, pad, outW - pad, outH - pad)
        val shadow = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            setShadowLayer(pad * 0.8f, 0f, pad * 0.3f, Color.argb(120, 0, 0, 0))
        }
        canvas.drawRoundRect(rect, radius, radius, shadow)
        val inner = RectF(rect.left + edge, rect.top + edge, rect.right - edge, rect.bottom - edge)
        canvas.save()
        canvas.clipPath(Path().apply { addRoundRect(inner, radius - edge, radius - edge, Path.Direction.CW) })
        canvas.drawBitmap(src, null, inner, Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG))
        canvas.restore()
    }

'''
    + s[b:]
)
wr(IO, s)
sub(IO, "    override fun release() {\n        loader.shutdownNow()\n        ready.clear()\n", "    override fun release() {\n        loader.shutdownNow()\n        ready.clear()\n        gifSrc.values.forEach { it.recycle() }\n        gifOut.values.forEach { it.recycle() }\n        gifSrc.clear()\n        gifOut.clear()\n        movies.clear()\n")
