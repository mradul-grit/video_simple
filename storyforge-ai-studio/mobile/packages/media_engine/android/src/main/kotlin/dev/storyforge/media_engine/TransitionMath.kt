package dev.storyforge.media_engine

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * The pure maths behind [TransitionOverlay]: what to draw for a transition at a time, which source
 * frames it may use, and how a frame is framed. No Android types, so it is unit-testable.
 *
 * The main video layer already shows the outgoing shot until the join and the incoming shot after
 * it. The overlay therefore only adds the *other* shot, held on one frame (the incoming shot's
 * first frame before the join, the outgoing shot's last frame after it), plus a fade colour. This
 * keeps the result identical to the plain edit at both ends of the window, draws only frames the
 * edit already shows, and needs just two decoded frames per transition.
 */
internal enum class LayerSource { NONE, BLACK, WHITE, INCOMING_FIRST, OUTGOING_LAST }

/**
 * One overlay layer: [alpha] 0-1, [scale] about the frame centre, [offsetX] in frame-width units
 * of 2 per full width (-1..1 is on screen) as a horizontal shift of the layer.
 */
internal data class TransitionLayer(
    val source: LayerSource,
    val alpha: Float,
    val scale: Float = 1f,
    val offsetX: Float = 0f,
) {
    companion object {
        val NONE = TransitionLayer(LayerSource.NONE, 0f)
    }
}

/** A transition with the two shots it joins. */
internal data class TransitionItem(
    val spec: PlanTransitionSpec,
    val outgoing: PlanSegment,
    val incoming: PlanSegment,
)

/** A rectangle in pixels (kept free of android.graphics so tests run on the JVM). */
internal data class FrameRect(val left: Float, val top: Float, val right: Float, val bottom: Float) {
    val width get() = right - left
    val height get() = bottom - top
}

internal object TransitionMath {
    /** How far a zoom transition's frame is scaled away from 1 at the window's ends. */
    const val ZOOM_AMOUNT = 0.15f

    /** Frames needed this long before the window starts are decoded ahead of time. */
    const val PREWARM_US = 600_000L

    /** The transitions of [segments]: one per segment that has [PlanSegment.transitionOut]. */
    fun items(segments: List<PlanSegment>): List<TransitionItem> =
        segments.indices.mapNotNull { i ->
            val t = segments[i].transitionOut
            if (t == null || i + 1 >= segments.size) null else TransitionItem(t, segments[i], segments[i + 1])
        }

    fun inWindow(spec: PlanTransitionSpec, tUs: Long): Boolean = tUs >= spec.startUs && tUs < spec.endUs

    /** 0 at the window's start, 0.5 at the join, 1 at its end. */
    fun progress(spec: PlanTransitionSpec, tUs: Long): Float {
        if (spec.durationUs <= 0) return 0f
        return ((tUs - spec.startUs).toDouble() / spec.durationUs).toFloat().coerceIn(0f, 1f)
    }

    /** Index of the transition whose window holds [tUs], or -1. Windows never overlap (each is within its shots). */
    fun activeIndex(items: List<TransitionItem>, tUs: Long): Int = items.indexOfFirst { inWindow(it.spec, tUs) }

    /** Index of the next transition starting within [PREWARM_US] after [tUs], or -1. */
    fun upcomingIndex(items: List<TransitionItem>, tUs: Long): Int =
        items.indexOfFirst { tUs < it.spec.startUs && it.spec.startUs - tUs <= PREWARM_US }

    /**
     * What to draw over the main video at [tUs]. Before the join the video shows the outgoing shot,
     * after it the incoming shot; every kind starts and ends at alpha 0 (the plain edit) and the two
     * halves meet at the join with the same picture.
     */
    fun layer(kind: PlanTransitionKind, spec: PlanTransitionSpec, tUs: Long): TransitionLayer {
        if (!inWindow(spec, tUs)) return TransitionLayer.NONE
        val p = progress(spec, tUs)
        val before = tUs < spec.boundaryTimeUs
        return when (kind) {
            PlanTransitionKind.CROSS_DISSOLVE ->
                if (before) TransitionLayer(LayerSource.INCOMING_FIRST, p) else TransitionLayer(LayerSource.OUTGOING_LAST, 1f - p)
            PlanTransitionKind.FADE_COLOUR -> {
                val a = if (before) 2f * p else 2f * (1f - p)
                TransitionLayer(LayerSource.BLACK, a.coerceIn(0f, 1f))
            }
            PlanTransitionKind.FLASH -> {
                val triangle = 1f - abs(2f * p - 1f)
                TransitionLayer(LayerSource.WHITE, min(1f, 2f * triangle))
            }
            PlanTransitionKind.ZOOM ->
                if (before) {
                    TransitionLayer(LayerSource.INCOMING_FIRST, p, scale = 1f - ZOOM_AMOUNT * (1f - 2f * p))
                } else {
                    TransitionLayer(LayerSource.OUTGOING_LAST, 1f - p, scale = 1f + ZOOM_AMOUNT * (2f * p - 1f))
                }
            // The incoming shot slides in over the outgoing one and lands exactly on the join.
            PlanTransitionKind.SLIDE_PUSH ->
                if (before) TransitionLayer(LayerSource.INCOMING_FIRST, 1f, offsetX = 2f * (1f - 2f * p)) else TransitionLayer.NONE
        }
    }

    /**
     * The source time (microseconds in the clip's own file, before any AI-picture offset) of the
     * frame held for [source]: the incoming shot's first frame or the outgoing shot's last frame.
     * Always inside that shot's own source range.
     */
    fun sourceTimeUs(item: TransitionItem, source: LayerSource): Long? = when (source) {
        LayerSource.INCOMING_FIRST -> {
            val s = item.incoming
            min(s.srcStartMs * 1000 + FRAME_EDGE_US, s.srcEndMs * 1000)
        }
        LayerSource.OUTGOING_LAST -> {
            val s = item.outgoing
            max(s.srcEndMs * 1000 - FRAME_EDGE_US, s.srcStartMs * 1000)
        }
        else -> null
    }

    /** A moment just inside the shot, so the frame comes from the shot and not its neighbour. */
    const val FRAME_EDGE_US = 1_000L

    /**
     * Where the cropped part of a frame goes in an output of [outW] x [outH]: filled (cropping
     * what sticks out) when [fill], else fitted with bars. [cropW] x [cropH] is the crop in pixels.
     */
    fun framing(cropW: Float, cropH: Float, outW: Float, outH: Float, fill: Boolean): FrameRect {
        val s = if (fill) max(outW / cropW, outH / cropH) else min(outW / cropW, outH / cropH)
        val w = cropW * s
        val h = cropH * s
        val l = (outW - w) / 2f
        val t = (outH - h) / 2f
        return FrameRect(l, t, l + w, t + h)
    }

    /** True when a crop of this shape fills the output frame (same rule as PlanComposition.videoEffects). */
    fun fillsOutput(cropAspect: Double, outAspect: Double): Boolean = abs(cropAspect / outAspect - 1) < 0.02
}
