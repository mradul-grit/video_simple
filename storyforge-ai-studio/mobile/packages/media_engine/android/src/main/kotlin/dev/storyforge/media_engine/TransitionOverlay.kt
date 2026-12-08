package dev.storyforge.media_engine

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.media.MediaMetadataRetriever
import android.util.Log
import androidx.media3.common.OverlaySettings
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.StaticOverlaySettings
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Draws the plan's transitions (dissolve, fade through colour, zoom, slide/push, flash) over the
 * join between two shots. It is one overlay in the composition's shared effect list, so the live
 * preview and the export run this same code.
 *
 * The main video already shows the outgoing shot up to the join and the incoming shot after it.
 * This overlay adds only the other shot, held on one frame of its own source range, or a colour
 * (see [TransitionMath]). Nothing outside the two adjoining shots is ever read, no time is
 * removed, and the audio is untouched. Outside a window the overlay is a transparent 1x1 and
 * decodes nothing; it is not added at all when the plan has no transitions.
 *
 * Each needed picture is one bitmap of the output's size (capped at 1920 px on the long side, then
 * scaled up by the overlay settings), drawn once. The animation (alpha, scale, slide) is done by
 * the overlay settings per frame, so the GPU texture is uploaded once per picture, not per frame.
 * Pictures are decoded shortly before a window starts and recycled once it has passed.
 */
@UnstableApi
internal class TransitionOverlay(
    private val context: Context,
    private val plan: Plan,
) : BitmapOverlay() {
    private val items = TransitionMath.items(plan.segments)
    private val blank = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)

    /** Box size: the output size, capped so a 4K export stays affordable. */
    private val k = min(1.0, MAX_LONG.toDouble() / max(plan.width, plan.height))
    private val boxW = max(2, (plan.width * k).roundToInt())
    private val boxH = max(2, (plan.height * k).roundToInt())
    private val upscale = (1.0 / k).toFloat()

    /** Pictures by key (see [key]); a null value means decoding failed (that side stays a hard cut). */
    private val sheets = HashMap<Int, Bitmap?>()
    private var sheetsFor = -1

    override fun getBitmap(presentationTimeUs: Long): Bitmap {
        val t = presentationTimeUs
        val active = TransitionMath.activeIndex(items, t)
        if (active < 0) {
            val next = TransitionMath.upcomingIndex(items, t)
            if (next >= 0) prepare(next) else dropSheets()
            return blank
        }
        val item = items[active]
        prepare(active)
        val layer = TransitionMath.layer(item.spec.kind, item.spec, t)
        if (layer.source == LayerSource.NONE) return blank
        return sheets[key(active, layer.source)] ?: blank
    }

    override fun getOverlaySettings(presentationTimeUs: Long): OverlaySettings {
        val t = presentationTimeUs
        val active = TransitionMath.activeIndex(items, t)
        if (active < 0) return HIDDEN
        val item = items[active]
        val layer = TransitionMath.layer(item.spec.kind, item.spec, t)
        if (layer.source == LayerSource.NONE || sheets[key(active, layer.source)] == null) return HIDDEN
        val s = layer.scale * upscale
        return StaticOverlaySettings.Builder()
            .setAlphaScale(layer.alpha.coerceIn(0f, 1f))
            .setScale(s, s)
            .setBackgroundFrameAnchor(layer.offsetX, 0f)
            .build()
    }

    private fun key(index: Int, source: LayerSource) = index * 8 + source.ordinal

    /** Draws the pictures transition [index] needs (once), dropping those of any other transition. */
    private fun prepare(index: Int) {
        if (sheetsFor != index) {
            dropSheets()
            sheetsFor = index
        }
        val item = items[index]
        for (source in neededSources(item.spec.kind)) {
            val k = key(index, source)
            if (sheets.containsKey(k)) continue
            sheets[k] = try {
                draw(item, source)
            } catch (e: Exception) {
                Log.w(TAG, "transition picture unavailable: ${e.message}")
                null
            } catch (e: OutOfMemoryError) {
                Log.w(TAG, "transition picture out of memory")
                null
            }
        }
    }

    private fun neededSources(kind: PlanTransitionKind): List<LayerSource> = when (kind) {
        PlanTransitionKind.CROSS_DISSOLVE, PlanTransitionKind.ZOOM -> listOf(LayerSource.INCOMING_FIRST, LayerSource.OUTGOING_LAST)
        PlanTransitionKind.SLIDE_PUSH -> listOf(LayerSource.INCOMING_FIRST)
        PlanTransitionKind.FADE_COLOUR -> listOf(LayerSource.BLACK)
        PlanTransitionKind.FLASH -> listOf(LayerSource.WHITE)
    }

    private fun draw(item: TransitionItem, source: LayerSource): Bitmap? {
        val out = Bitmap.createBitmap(boxW, boxH, Bitmap.Config.ARGB_8888)
        when (source) {
            LayerSource.BLACK -> out.eraseColor(Color.BLACK)
            LayerSource.WHITE -> out.eraseColor(Color.WHITE)
            else -> {
                val seg = if (source == LayerSource.INCOMING_FIRST) item.incoming else item.outgoing
                val frame = decode(seg, TransitionMath.sourceTimeUs(item, source) ?: return recycled(out))
                    ?: return recycled(out)
                try {
                    paintFramed(out, frame, seg)
                } finally {
                    frame.recycle()
                }
            }
        }
        return out
    }

    private fun recycled(b: Bitmap): Bitmap? {
        b.recycle()
        return null
    }

    /** The frame at [srcUs] of the segment's clip (its AI picture when it has one), upright and scaled down. */
    private fun decode(seg: PlanSegment, srcUs: Long): Bitmap? {
        val src = plan.sources[seg.clipId] ?: return null
        if (src.isImage) return null // photos stay a hard cut for the picture kinds
        val uri = src.videoUri ?: src.uri
        val timeUs = if (src.videoUri != null) (srcUs - src.videoOffsetUs).coerceAtLeast(0) else srcUs
        val mmr = MediaMetadataRetriever()
        try {
            mmr.setDataSource(context, Uris.parse(uri))
            val rotation = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            val c = seg.crop
            val dispW = src.displayWidth.toDouble()
            val dispH = src.displayHeight.toDouble()
            val scale = min(1.0, max(boxW / (c.w * dispW), boxH / (c.h * dispH)))
            val dw = max(16, (dispW * scale).roundToInt())
            val dh = max(16, (dispH * scale).roundToInt())
            val frame = if (android.os.Build.VERSION.SDK_INT >= 27) {
                val (qw, qh) = if (rotation % 180 != 0) dh to dw else dw to dh
                mmr.getScaledFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST, qw, qh)
            } else {
                mmr.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST)
            } ?: return null
            // An HDR clip is tone-mapped to SDR in the composition; bring this frame to the same range.
            if (src.videoUri == null && src.isHdr) HdrToSdr.lutFor(HdrToSdr.hdrTransferOf(mmr))?.let { applyLut(frame, it) }
            return frame
        } catch (e: Exception) {
            return null
        } finally {
            try {
                mmr.release()
            } catch (e: Exception) {
                // already released
            }
        }
    }

    /** Crops [frame] like the segment's crop and fills or fits it into [out], as the video itself is framed. */
    private fun paintFramed(out: Bitmap, frame: Bitmap, seg: PlanSegment) {
        val c = seg.crop
        val cx = (c.x * frame.width).toFloat()
        val cy = (c.y * frame.height).toFloat()
        val cw = (c.w * frame.width).toFloat().coerceAtLeast(1f)
        val ch = (c.h * frame.height).toFloat().coerceAtLeast(1f)
        val fill = TransitionMath.fillsOutput(cw.toDouble() / ch, boxW.toDouble() / boxH)
        val r = TransitionMath.framing(cw, ch, boxW.toFloat(), boxH.toFloat(), fill)
        out.eraseColor(Color.BLACK)
        val canvas = Canvas(out)
        val srcRect = Rect(cx.roundToInt(), cy.roundToInt(), (cx + cw).roundToInt(), (cy + ch).roundToInt())
        canvas.drawBitmap(frame, srcRect, RectF(r.left, r.top, r.right, r.bottom), Paint(Paint.FILTER_BITMAP_FLAG))
    }

    private fun applyLut(b: Bitmap, lut: IntArray) {
        if (!b.isMutable) return
        val px = IntArray(b.width * b.height)
        b.getPixels(px, 0, b.width, 0, 0, b.width, b.height)
        for (i in px.indices) {
            val p = px[i]
            px[i] = (p and 0xFF000000.toInt()) or (lut[(p shr 16) and 0xFF] shl 16) or (lut[(p shr 8) and 0xFF] shl 8) or lut[p and 0xFF]
        }
        b.setPixels(px, 0, b.width, 0, 0, b.width, b.height)
    }

    private fun dropSheets() {
        if (sheets.isEmpty() && sheetsFor < 0) return
        sheets.values.forEach { it?.recycle() }
        sheets.clear()
        sheetsFor = -1
    }

    override fun release() {
        dropSheets()
        super.release()
    }

    private companion object {
        const val TAG = "TransitionOverlay"
        const val MAX_LONG = 1920
        val HIDDEN: OverlaySettings = StaticOverlaySettings.Builder().setAlphaScale(0f).build()
    }
}
