package dev.storyforge.media_engine

import android.content.Context
import android.media.MediaMetadataRetriever
import androidx.media3.common.C
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Crop
import androidx.media3.effect.FrameDropEffect
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.TextureOverlay
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import kotlin.math.abs

/**
 * Turns a render plan into a Media3 [Composition]. The same composition drives the live
 * preview (CompositionPlayer) and the export (Transformer), so what you see is what you get.
 *
 * Two sequences: video (audio removed) and voice (video removed). Both cover the same source
 * ranges, so they stay the same length. Phase B4 covers cuts, joining, crop/zoom, frame rate,
 * the cleaned voice and edge fades. Overlays, light and music are added by later steps.
 */
@UnstableApi
internal object PlanComposition {
    /**
     * [forExport] burns in the subtitles. The live preview leaves them out because the app
     * draws them over the preview itself, so switching them on or off is instant.
     */
    private var appContext: Context? = null

    fun build(context: Context, fullPlan: Plan, forExport: Boolean = false): Composition {
        appContext = context.applicationContext
        // The preview never renders above 1080p-class: a 2K/4K export would only slow it down.
        val plan = if (forExport) fullPlan else previewSized(fullPlan)
        val video = plan.segments.map { seg ->
            val src = plan.sources.getValue(seg.clipId)
            if (src.isImage) {
                // A photo: shown for its segment, framed like a video (crop, zoom, light).
                val item = MediaItem.Builder()
                    .setUri(Uris.parse(src.uri))
                    .setImageDurationMs(seg.srcEndMs - seg.srcStartMs)
                    .build()
                EditedMediaItem.Builder(item)
                    .setFrameRate(plan.fps.toInt().coerceAtLeast(1))
                    .setEffects(Effects(emptyList<AudioProcessor>(), videoEffects(plan, seg, src)))
                    .build()
            } else {
                // An AI-enhanced clip shows its enhanced picture; its sound stays the original's.
                val item = if (src.videoUri != null) aiMediaItem(src.videoUri, seg, src.videoOffsetUs) else mediaItem(src.uri, seg)
                EditedMediaItem.Builder(item)
                    .setRemoveAudio(true)
                    .setDurationUs(if (src.videoUri != null && src.videoDurationUs > 0) src.videoDurationUs else src.durationUs)
                    .setEffects(Effects(emptyList<AudioProcessor>(), videoEffects(plan, seg, src)))
                    .build()
            }
        }
        val videoSequence = EditedMediaItemSequence.withVideoFrom(video)
        // The voice sequence must be declared audio-only: otherwise CompositionPlayer also builds a
        // video pipeline for it, which clashes with the single-input video graph.
        val voiceSequence = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO)).apply {
            // One audio item per unbroken stretch: a Framing_Change splits the picture, never the voice.
            audioRuns(plan.segments).forEach { seg ->
                val src = plan.sources.getValue(seg.clipId)
                val cleaned = plan.voice[seg.clipId]?.path
                val lengthUs = (seg.srcEndMs - seg.srcStartMs) * 1000
                if (cleaned == null && (!src.hasAudio || src.isImage)) {
                    // Photos and silent clips: real silence keeps the voice track in step with the
                    // video (a gap cannot start a sequence, so silence works in any position).
                    silence(context, lengthUs).forEach { addItem(it) }
                } else {
                    addItem(
                        EditedMediaItem.Builder(mediaItem(cleaned ?: src.uri, seg))
                            .setRemoveVideo(true)
                            .setDurationUs(src.durationUs)
                            .setEffects(
                                Effects(
                                    listOf<AudioProcessor>(FadeAudioProcessor(plan.fadeMs, lengthUs, plan.voiceGain.toFloat())),
                                    emptyList<Effect>(),
                                ),
                            )
                            .build(),
                    )
                }
            }
        }.build()
        val sequences = mutableListOf(videoSequence, voiceSequence)
        plan.music?.let { music -> musicSequence(context, music, plan.durationMs / 1000.0)?.let { sequences += it } }
        // Sound of the videos the user added: one audio-only sequence each, silent until the video
        // appears. (Their pictures are drawn by VideoOverlay below: a single video layer keeps the
        // compositor deterministic, see VideoOverlay.)
        plan.videos.forEach { v -> videoSoundSequence(v)?.let { sequences += it } }
        val builder = Composition.Builder(sequences)
        val overlays = mutableListOf<TextureOverlay>()
        // Transitions sit right over the edit's own picture (preview and export draw the same code).
        // A plan without transitions gets no overlay at all, so it renders and performs as before.
        if (plan.segments.any { it.transitionOut != null }) overlays += TransitionOverlay(context, plan)
        // Pictures first, so subtitles and captions stay readable on top of them. Like subtitles,
        // the live preview leaves them to the app, which draws them so they can be dragged and pinched.
        if (forExport && plan.images.isNotEmpty()) overlays += ImageOverlay(plan.width, plan.height, plan.images)
        // Added videos play in the preview too: the app cannot draw them itself.
        if (plan.videos.isNotEmpty()) overlays += VideoOverlay(context, plan.width, plan.height, plan.videos)
        if (forExport && plan.subtitles.isNotEmpty()) {
            overlays += SubtitleOverlay(plan.width, plan.height, plan.subtitles, context, plan.subtitleLook)
        }
        if (forExport && plan.captions.isNotEmpty()) overlays += SubtitleOverlay(plan.width, plan.height, plan.captions)
        if (overlays.isNotEmpty()) {
            // Composition-level effects see output time, which is what the overlays are timed in.
            builder.setEffects(Effects(emptyList<AudioProcessor>(), listOf<Effect>(OverlayEffect(overlays))))
        }
        if (plan.hasHdr) builder.setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
        return builder.build()
    }

    /**
     * The track repeated until the video ends (the last copy trimmed), each copy with its own
     * ducking processor that knows where it starts on the output timeline.
     */
    private fun musicSequence(context: Context, music: PlanMusic, totalS: Double): EditedMediaItemSequence? {
        val trackUs = durationUs(context, music.path) ?: return null
        if (trackUs <= 0 || totalS <= 0) return null
        val envelope = MusicEnvelope(music, totalS)
        val items = mutableListOf<EditedMediaItem>()
        var startUs = 0L
        val totalUs = (totalS * 1_000_000).toLong()
        while (startUs < totalUs && items.size < 200) {
            val lengthUs = minOf(trackUs, totalUs - startUs)
            val item = MediaItem.Builder()
                .setUri(Uris.parse(music.path))
                .setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder().setEndPositionMs(lengthUs / 1000).build(),
                )
                .build()
            items += EditedMediaItem.Builder(item)
                .setRemoveVideo(true)
                .setDurationUs(trackUs)
                .setEffects(
                    Effects(listOf<AudioProcessor>(MusicDuckProcessor(envelope, startUs / 1e6)), emptyList<Effect>()),
                )
                .build()
            startUs += lengthUs
        }
        return EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO)).addItems(items).build()
    }

    /** [lengthUs] of silence from the bundled 60 s track, in as many pieces as needed. */
    private fun silence(context: Context, lengthUs: Long): List<EditedMediaItem> {
        val uri = android.net.Uri.parse("android.resource://${context.packageName}/${R.raw.sf_silence}")
        val out = mutableListOf<EditedMediaItem>()
        var left = lengthUs
        while (left > 0) {
            val pieceUs = minOf(left, SILENCE_US - 1_000_000)
            val item = MediaItem.Builder()
                .setUri(uri)
                .setClippingConfiguration(MediaItem.ClippingConfiguration.Builder().setEndPositionUs(pieceUs).build())
                .build()
            out += EditedMediaItem.Builder(item).setRemoveVideo(true).setDurationUs(SILENCE_US).build()
            left -= pieceUs
        }
        return out
    }

    private const val SILENCE_US = 60_000_000L

    private fun durationUs(context: Context, path: String): Long? {
        val mmr = MediaMetadataRetriever()
        return try {
            mmr.setDataSource(context, Uris.parse(path))
            mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?.times(1000)
        } catch (e: Exception) {
            null
        } finally {
            mmr.release()
        }
    }

    /** [silence until it appears, the video's sound]: null when it is muted or has none. */
    private fun videoSoundSequence(v: PlanVideoOverlay): EditedMediaItemSequence? {
        if (!v.hasAudio || v.muted || v.volume <= 0.001) return null
        val wanted = (v.endUs - v.startUs).coerceAtLeast(100_000)
        val lengthUs = if (v.srcDurationUs > 0) minOf(wanted, v.srcDurationUs) else wanted
        val item = EditedMediaItem.Builder(
            MediaItem.Builder()
                .setUri(Uris.parse(v.path))
                .setClippingConfiguration(MediaItem.ClippingConfiguration.Builder().setEndPositionMs(lengthUs / 1000).build())
                .build(),
        )
            .setRemoveVideo(true)
            .apply { if (v.srcDurationUs > 0) setDurationUs(v.srcDurationUs) }
            .setEffects(Effects(listOf<AudioProcessor>(FadeAudioProcessor(30, lengthUs, v.volume.toFloat())), emptyList<Effect>()))
            .build()
        return EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO)).apply {
            // A gap cannot start an audio sequence on every device; real silence can.
            if (v.startUs > 0) silence(appContext!!, v.startUs).forEach { addItem(it) }
            addItem(item)
        }.build()
    }

    /**
     * The AI picture of [seg]: the same moments as the original clip, moved by [offsetUs] (the
     * cut's real start, to the microsecond), so every cut picks the same frames as the original.
     *
     * Media3 keeps a clipped item's frames after its start and up to its end (measured on a Z Flip
     * 4: a frame exactly on the start is left out, one exactly on the end is kept). The AI frames'
     * times differ from the original's by a few microseconds of rounding (whole microseconds, the
     * 90 kHz MP4 clock), so the window is moved [AI_SLACK_US] later: a frame exactly on a cut then
     * falls on the same side as in the original, and frames are at least 16 ms apart, so no other
     * frame crosses. (A millisecond offset was up to 1 ms early: a frame just after a cut dropped.)
     */    private fun aiMediaItem(uri: String, seg: PlanSegment, offsetUs: Long): MediaItem =
        MediaItem.Builder()
            .setUri(Uris.parse(uri))
            .setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionUs((seg.srcStartMs * 1000 - offsetUs + AI_SLACK_US).coerceAtLeast(0))
                    .setEndPositionUs((seg.srcEndMs * 1000 - offsetUs + AI_SLACK_US).coerceAtLeast(1000))
                    .build(),
            )
            .build()

    private const val AI_SLACK_US = 10L

    private fun mediaItem(uri: String, seg: PlanSegment): MediaItem =
        MediaItem.Builder()
            .setUri(Uris.parse(uri))
            .setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionMs(seg.srcStartMs)
                    .setEndPositionMs(seg.srcEndMs)
                    .build(),
            )
            .build()

    /** [plan] scaled to fit 1920 px on its long side (same shape), for the live preview. */
    private fun previewSized(plan: Plan): Plan {
        val long = maxOf(plan.width, plan.height)
        if (long <= PREVIEW_MAX_LONG) return plan
        val k = PREVIEW_MAX_LONG.toDouble() / long
        fun even(v: Int) = maxOf(2, ((v * k) / 2).toInt() * 2)
        return plan.copy(width = even(plan.width), height = even(plan.height))
    }

    private const val PREVIEW_MAX_LONG = 1920

    private fun videoEffects(plan: Plan, seg: PlanSegment, src: PlanSource): List<Effect> {
        val effects = mutableListOf<Effect>()
        // On-phone enhancement works on the clip's own pixels, before framing and scaling. Clips
        // with an AI picture are already clean and sharp, and photos do not need it.
        val enhance = plan.enhance?.takeIf { src.videoUri == null && !src.isImage }
        if (enhance != null) effects += EnhanceEffect(enhance)
        val c = seg.crop
        if (!c.isFull) {
            // Plan crop is fractions from the top-left; Media3 wants -1..1 with y up.
            effects += Crop(
                (2 * c.x - 1).toFloat(),
                (2 * (c.x + c.w) - 1).toFloat(),
                (1 - 2 * (c.y + c.h)).toFloat(),
                (1 - 2 * c.y).toFloat(),
            )
        }
        val cropAspect = (c.w * src.displayWidth) / (c.h * src.displayHeight)
        val outAspect = plan.width.toDouble() / plan.height
        // A crop that already has the output shape fills the frame; anything else is fitted with bars.
        val layout = if (abs(cropAspect / outAspect - 1) < 0.02) {
            Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP
        } else {
            Presentation.LAYOUT_SCALE_TO_FIT
        }
        effects += Presentation.createForWidthAndHeight(plan.width, plan.height, layout)
        if (enhance != null) effects += SharpenEffect(enhance.sharpen)
        plan.light?.let { (preset, strength) ->
            // The face position inside the output frame: crop and zoom move it.
            val (fx, fy) = src.face ?: (0.5 to 0.38)
            val ox = ((fx - c.x) / c.w).coerceIn(0.0, 1.0)
            val oy = ((fy - c.y) / c.h).coerceIn(0.0, 1.0)
            effects += LightEffect(preset, strength.toFloat(), src.stats, ox.toFloat(), oy.toFloat())
        }
        plan.colourAdjust?.let { effects += ColourAdjustEffect(it) }
        if (src.fps > plan.fps + 1) effects += FrameDropEffect.createDefaultFrameDropEffect(plan.fps.toFloat())
        return effects
    }
}
