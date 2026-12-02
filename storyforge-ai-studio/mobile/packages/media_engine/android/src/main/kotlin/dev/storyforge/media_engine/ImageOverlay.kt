package dev.storyforge.media_engine

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Movie
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.media.ExifInterface
import android.util.Log
import androidx.media3.common.OverlaySettings
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.StaticOverlaySettings
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min

/** A picture on the output timeline (plan overlays.images). */
internal data class PlanImage(
    val startUs: Long,
    val endUs: Long,
    val path: String,
    /** "full" covers the frame; "card" floats above the speaker with rounded corners. */
    val layout: String,
    /** Centre of the picture as fractions of the frame, and the user's size (1 = as laid out). */
    val x: Double = 0.5,
    val y: Double = 0.5,
    val scale: Double = 1.0,
    /** An animated GIF: its frames play from the moment the picture appears, looping. */
    val gif: Boolean = false,
)

/**
 * Pictures over the video, in the preview and the export alike.
 *
 * Each picture is decoded once into a bitmap that is already laid out (cropped to fill the
 * frame, or drawn as a card with a shadow) and uploaded once. The slow zoom and the fades come
 * from [getOverlaySettings], which the GPU applies per frame, so nothing is redrawn while a
 * picture is on screen. The next picture is decoded in the background.
 */
@UnstableApi
internal class ImageOverlay(
    private val width: Int,
    private val height: Int,
    images: List<PlanImage>,
) : BitmapOverlay() {
    private val items = images.sortedBy { it.startUs }
    private val blank = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
    private val ready = ConcurrentHashMap<Int, Bitmap>()
    private val failed = ConcurrentHashMap.newKeySet<Int>()
    private val loader = Executors.newSingleThreadExecutor { r -> Thread(r, "sf-image-overlay") }
    private var cursor = 0

    init {
        if (items.isNotEmpty()) prefetch(0)
    }

    private val movies = ConcurrentHashMap<Int, Movie>()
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
        val bmp = ready[i] ?: load(i) ?: return blank
        // Keep only this picture and the next one in memory.
        ready.keys.filter { it != i && it != i + 1 }.forEach { ready.remove(it) }
        if (i + 1 < items.size) prefetch(i + 1)
        return bmp
    }

    override fun getOverlaySettings(presentationTimeUs: Long): OverlaySettings {
        val i = find(presentationTimeUs)
        if (i == null || (ready[i] == null && movies[i] == null)) return HIDDEN
        val img = items[i]
        val t = presentationTimeUs - img.startUs
        val length = (img.endUs - img.startUs).coerceAtLeast(1)
        val p = (t.toFloat() / length).coerceIn(0f, 1f)
        val fade = min(FADE_US, length / 3)
        val alpha = min(1f, min(t.toFloat() / fade, (img.endUs - presentationTimeUs).toFloat() / fade)).coerceIn(0f, 1f)
        val user = img.scale.toFloat()
        val s = if (img.layout == "card") {
            // A small pop as it appears, then a slow drift.
            val pop = 0.92f + 0.08f * easeOut((t.toFloat() / fade).coerceIn(0f, 1f))
            pop * (1f + 0.03f * p) * user
        } else {
            (1f + 0.07f * p) * user // slow push-in (Ken Burns)
        }
        // Where the user put it: the picture's centre on the frame (-1..1, y up).
        return StaticOverlaySettings.Builder()
            .setAlphaScale(alpha)
            .setScale(s, s)
            .setBackgroundFrameAnchor((2 * img.x - 1).toFloat(), (1 - 2 * img.y).toFloat())
            .build()
    }

    override fun release() {
        loader.shutdownNow()
        ready.clear()
        gifSrc.values.forEach { it.recycle() }
        gifOut.values.forEach { it.recycle() }
        gifSrc.clear()
        gifOut.clear()
        movies.clear()
        super.release()
    }

    private fun find(t: Long): Int? {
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

    private fun prefetch(i: Int) {
        if (ready.containsKey(i) || i in failed || loader.isShutdown) return
        try {
            loader.execute { load(i) }
        } catch (e: Exception) {
            // shutting down
        }
    }

    @Synchronized
    private fun load(i: Int): Bitmap? {
        ready[i]?.let { return it }
        if (i in failed) return null
        val img = items[i]
        val bmp = try {
            val src = decode(img.path, if (img.layout == "card") (width * CARD_W).toInt() else width,
                if (img.layout == "card") (height * CARD_H).toInt() else height)
            if (img.layout == "card") card(src) else cover(src)
        } catch (e: Throwable) {
            Log.w(TAG, "picture ${img.path} unusable: ${e.message}")
            null
        }
        if (bmp == null) failed += i else ready[i] = bmp
        return bmp
    }

    /** Decoded close to the size it is shown at, upright (camera photos carry EXIF rotation). */
    private fun decode(path: String, wantW: Int, wantH: Int): Bitmap {
        val file = path.removePrefix("file://")
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file, bounds)
        require(bounds.outWidth > 0 && bounds.outHeight > 0) { "not a picture" }
        val rotation = try {
            when (ExifInterface(file).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90
                ExifInterface.ORIENTATION_ROTATE_180 -> 180
                ExifInterface.ORIENTATION_ROTATE_270 -> 270
                else -> 0
            }
        } catch (e: Exception) {
            0
        }
        val (w, h) = if (rotation % 180 == 90) bounds.outHeight to bounds.outWidth else bounds.outWidth to bounds.outHeight
        var sample = 1
        while (w / (sample * 2) >= wantW && h / (sample * 2) >= wantH) sample *= 2
        val raw = BitmapFactory.decodeFile(file, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: error("could not decode")
        if (rotation == 0) return raw
        val m = Matrix().apply { postRotate(rotation.toFloat()) }
        return Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, m, true).also { if (it !== raw) raw.recycle() }
    }

    /** Cropped to fill the whole frame, centred. */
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

    private fun easeOut(x: Float) = 1f - (1f - x) * (1f - x)

    private companion object {
        const val TAG = "ImageOverlay"
        const val FADE_US = 300_000L
        const val CARD_W = 0.86f
        const val CARD_H = 0.40f

        val HIDDEN: OverlaySettings = StaticOverlaySettings.Builder().setAlphaScale(0f).build()
    }
}
