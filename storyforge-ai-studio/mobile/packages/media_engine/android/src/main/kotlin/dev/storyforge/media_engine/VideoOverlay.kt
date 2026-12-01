package dev.storyforge.media_engine

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.util.Log
import androidx.media3.common.OverlaySettings
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.StaticOverlaySettings
import java.nio.ByteBuffer
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Videos the user added, drawn over the edit as a picture overlay (frames as bitmaps).
 *
 * Why not a second video layer: in Media3 1.11 the compositor picks its main input and the
 * stacking order from which layer *registers first*, which depends on decoder start-up timing
 * (androidx/media#3542). That can intermittently put the edit over the added video or drop the
 * first frame. A single video layer plus this overlay is deterministic, and preview and export
 * draw exactly the same thing.
 *
 * Each added video gets a sequential decoder (MediaCodec, decoding to a ByteBuffer in YUV) that only
 * moves forward in time; a seek backwards restarts it. Frames are converted to the box size once
 * (cropped, scaled, rounded for a tile) into one reused bitmap, so the GPU upload happens only when
 * the picture changes, at most at the overlay video's own frame rate.
 */
@UnstableApi
internal class VideoOverlay(
    private val context: Context,
    private val width: Int,
    private val height: Int,
    videos: List<PlanVideoOverlay>,
) : BitmapOverlay() {
    private val items = videos.sortedBy { it.startUs }
    private val blank = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
    private val players = HashMap<Int, FramePlayer>()
    private var shown: Int = -1

    override fun getBitmap(presentationTimeUs: Long): Bitmap {
        val i = find(presentationTimeUs) ?: return blank.also { release(shown); shown = -1 }
        if (shown != i) {
            release(shown)
            shown = i
        }
        val v = items[i]
        val p = players.getOrPut(i) { FramePlayer(context, v, box(v)) }
        return p.frameAt(presentationTimeUs - v.startUs) ?: blank
    }

    override fun getOverlaySettings(presentationTimeUs: Long): OverlaySettings {
        val i = find(presentationTimeUs) ?: return HIDDEN
        if (players[i]?.hasFrame != true) return HIDDEN
        val v = items[i]
        val fade = min(250_000L, (v.endUs - v.startUs) / 3).coerceAtLeast(1)
        val t = presentationTimeUs
        val alpha = min(1f, min((t - v.startUs).toFloat() / fade, (v.endUs - t).toFloat() / fade)).coerceIn(0f, 1f)
        val s = v.scale.toFloat()
        return StaticOverlaySettings.Builder()
            .setAlphaScale(alpha)
            .setScale(s, s)
            .setBackgroundFrameAnchor((2 * v.x - 1).toFloat(), (1 - 2 * v.y).toFloat())
            .build()
    }

    /** Bitmap size for [v]: its box, capped so a full-screen 4K overlay stays affordable. */
    private fun box(v: PlanVideoOverlay): Pair<Int, Int> {
        val (bw, bh) = overlayBox(v.layout, v.cropAspect, width, height)
        val cap = 1920.0 / max(bw, bh)
        val k = min(1.0, cap)
        return max(2, (bw * k).roundToInt()) to max(2, (bh * k).roundToInt())
    }

    private fun find(t: Long): Int? {
        for (i in items.indices) {
            val v = items[i]
            if (t >= v.startUs && t < v.endUs) return i
        }
        return null
    }

    private fun release(i: Int) {
        if (i < 0) return
        players.remove(i)?.close()
    }

    override fun release() {
        players.values.forEach { it.close() }
        players.clear()
        super.release()
    }

    private companion object {
        val HIDDEN: OverlaySettings = StaticOverlaySettings.Builder().setAlphaScale(0f).build()
    }
}

/**
 * Frames of one added video at box size, from MediaMetadataRetriever (hardware decoding, scaled
 * by the platform). A frame is reused for [FRAME_US] so cost is bounded (about 12 fps for an
 * overlay; the main video keeps its full frame rate). Seeking any direction is supported.
 */
@UnstableApi
private class FramePlayer(context: Context, private val v: PlanVideoOverlay, box: Pair<Int, Int>) {
    private val out = Bitmap.createBitmap(box.first, box.second, Bitmap.Config.ARGB_8888)
    private val mmr = MediaMetadataRetriever()
    private var dead = false
    private var lastAtUs = Long.MIN_VALUE
    private var rotation = 0
    var hasFrame = false
        private set
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
    private val clip = if (v.layout == "card") {
        val r = 28f * min(box.first, box.second) / 400f
        Path().apply { addRoundRect(RectF(0f, 0f, box.first.toFloat(), box.second.toFloat()), r, r, Path.Direction.CW) }
    } else {
        null
    }

    init {
        try {
            mmr.setDataSource(context, Uris.parse(v.path))
            rotation = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
        } catch (e: Exception) {
            Log.w(TAG, "added video unusable: ${e.message}")
            dead = true
        }
    }

    fun frameAt(tUs: Long): Bitmap? {
        if (dead) return if (hasFrame) out else null
        val t = (tUs / FRAME_US) * FRAME_US
        if (t == lastAtUs && hasFrame) return out
        lastAtUs = t
        // Decode at about the size shown: the crop window is enlarged to the box.
        val c = v.crop
        val wantW = (out.width / c.w).roundToInt().coerceIn(16, 2048)
        val wantH = (out.height / c.h).roundToInt().coerceIn(16, 2048)
        val frame = try {
            if (android.os.Build.VERSION.SDK_INT >= 27) {
                val (dw, dh) = if (rotation % 180 != 0) wantH to wantW else wantW to wantH
                mmr.getScaledFrameAtTime(t, MediaMetadataRetriever.OPTION_CLOSEST, dw, dh)
            } else {
                mmr.getFrameAtTime(t, MediaMetadataRetriever.OPTION_CLOSEST)
            }
        } catch (e: Exception) {
            null
        } ?: return if (hasFrame) out else null
        draw(frame)
        frame.recycle()
        hasFrame = true
        return out
    }

    /** Crop the (already upright) frame and cover the box with it. */
    private fun draw(frame: Bitmap) {
        val c = v.crop
        val cx = (c.x * frame.width).toFloat()
        val cy = (c.y * frame.height).toFloat()
        val cw = (c.w * frame.width).toFloat().coerceAtLeast(1f)
        val ch = (c.h * frame.height).toFloat().coerceAtLeast(1f)
        out.eraseColor(Color.TRANSPARENT)
        val canvas = Canvas(out)
        canvas.save()
        clip?.let { canvas.clipPath(it) }
        val s = max(out.width / cw, out.height / ch)
        val m = Matrix().apply {
            postTranslate(-cx, -cy)
            postScale(s, s)
            postTranslate((out.width - cw * s) / 2f, (out.height - ch * s) / 2f)
        }
        canvas.drawBitmap(frame, m, paint)
        canvas.restore()
    }

    fun close() {
        try {
            mmr.release()
        } catch (e: Exception) {
            // already released
        }
        out.recycle()
    }

    private companion object {
        const val TAG = "VideoOverlay"
        const val FRAME_US = 80_000L
    }
}