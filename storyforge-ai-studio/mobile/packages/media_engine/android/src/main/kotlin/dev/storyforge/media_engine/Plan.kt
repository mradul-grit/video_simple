package dev.storyforge.media_engine

import org.json.JSONObject
import kotlin.math.roundToLong

/** The parts of the render plan (EDIT_MANIFEST.v2.schema.json) the engine executes. */
internal data class PlanSource(
    val id: String,
    val uri: String,
    val durationUs: Long,
    val width: Int,
    val height: Int,
    val rotation: Int,
    val fps: Double,
    val hasAudio: Boolean,
    val isHdr: Boolean,
    val stats: ClipStats? = null,
    /** Face centre as fractions of the displayed frame, when known. */
    val face: Pair<Double, Double>? = null,
    /** A still photo shown for [durationUs]. */
    val isImage: Boolean = false,
    /**
     * The AI-enhanced picture of this clip (video only, the sound stays the original's), where it
     * starts in the clip (source time t is at t - [videoOffsetUs] in that file, to the microsecond)
     * and the file's own length.
     */
    val videoUri: String? = null,
    val videoOffsetUs: Long = 0,
    val videoDurationUs: Long = 0,
) {
    val displayWidth get() = if (rotation % 180 == 90) height else width
    val displayHeight get() = if (rotation % 180 == 90) width else height
}

internal data class PlanCrop(val x: Double, val y: Double, val w: Double, val h: Double) {
    val isFull get() = x <= 0.0005 && y <= 0.0005 && w >= 0.9995 && h >= 0.9995
}

internal data class PlanSegment(
    val id: String,
    val clipId: String,
    val srcStartMs: Long,
    val srcEndMs: Long,
    val crop: PlanCrop,
    /** The transition at the join after this segment; null = a hard cut (and for older plans). */
    val transitionOut: PlanTransitionSpec? = null,
)

/**
 * [segments] with every run of neighbours that is one unbroken stretch of the same clip joined
 * into one segment (the next starts in the clip exactly where the previous ends). The planner
 * splits a kept range at a Framing_Change into such neighbours, so the picture can change framing
 * there while the voice plays through: building the voice from the joined runs means no fade at
 * the split, so no dip or click in the middle of a word. A plan without such neighbours comes back
 * unchanged.
 */
internal fun audioRuns(segments: List<PlanSegment>): List<PlanSegment> {
    val out = ArrayList<PlanSegment>(segments.size)
    for (s in segments) {
        val last = out.lastOrNull()
        if (last != null && last.clipId == s.clipId && last.srcEndMs == s.srcStartMs) {
            out[out.size - 1] = last.copy(srcEndMs = s.srcEndMs, transitionOut = null)
        } else {
            out += s
        }
    }
    return out
}

/** The five transition kinds; [key] is the name in the plan. */
internal enum class PlanTransitionKind(val key: String) {
    CROSS_DISSOLVE("cross_dissolve"),
    FADE_COLOUR("fade_colour"),
    ZOOM("zoom"),
    SLIDE_PUSH("slide_push"),
    FLASH("flash");

    companion object {
        fun of(key: String?): PlanTransitionKind? = values().firstOrNull { it.key == key }
    }
}

/**
 * A transition centred on the join after a segment: it covers [boundaryTimeUs] +- [durationUs] / 2
 * on the output timeline. [durationUs] is already within 0.1-0.6 s and the shorter adjoining shot.
 */
internal data class PlanTransitionSpec(
    val kind: PlanTransitionKind,
    val boundaryTimeUs: Long,
    val durationUs: Long,
) {
    val startUs get() = boundaryTimeUs - durationUs / 2
    val endUs get() = boundaryTimeUs + durationUs / 2
}

internal const val MIN_TRANSITION_US = 100_000L
internal const val MAX_TRANSITION_US = 600_000L

/** One entry of the plan's `transitions` array, as written. Times are microseconds. */
internal data class RawTransition(
    val outSegment: String,
    val inSegment: String,
    val kind: String,
    val boundaryTimeUs: Long,
    val durationUs: Long,
)

/**
 * Gives each segment its [PlanSegment.transitionOut]. An entry is dropped (that join stays a hard
 * cut) when its kind is unknown, it is not between two segments that play one after the other, or
 * nothing is left of it. The duration is limited to 0.1-0.6 s and then to the shorter adjoining
 * shot, so a hand-edited or older plan cannot ask for more than the shots can give.
 */
internal fun attachTransitions(segments: List<PlanSegment>, raw: List<RawTransition>): List<PlanSegment> {
    if (raw.isEmpty()) return segments
    val byOut = HashMap<String, PlanTransitionSpec>()
    for (r in raw) {
        val i = segments.indexOfFirst { it.id == r.outSegment }
        if (i < 0 || i + 1 >= segments.size || segments[i + 1].id != r.inSegment) continue
        val kind = PlanTransitionKind.of(r.kind) ?: continue
        val shorterUs = minOf(segments[i].srcEndMs - segments[i].srcStartMs, segments[i + 1].srcEndMs - segments[i + 1].srcStartMs) * 1000
        val d = minOf(r.durationUs.coerceIn(MIN_TRANSITION_US, MAX_TRANSITION_US), shorterUs)
        if (d <= 0 || r.boundaryTimeUs < 0) continue
        byOut[r.outSegment] = PlanTransitionSpec(kind, r.boundaryTimeUs, d)
    }
    return segments.map { s -> byOut[s.id]?.let { s.copy(transitionOut = it) } ?: s }
}

/** A video added by the user (plan overlays.videos). Times are on the output timeline. */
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

/** Where a clip's voice comes from: its own audio or a cleaned file aligned with the clip. */
internal data class VoiceSource(val path: String?)

/** Colour change of a matched reference style: warmth (+-0.10), contrast and saturation (fractions). */
internal data class ColourAdjust(val warmth: Double, val contrast: Double, val saturation: Double)

internal data class Plan(
    val width: Int,
    val height: Int,
    val fps: Double,
    val durationMs: Long,
    val sources: Map<String, PlanSource>,
    val segments: List<PlanSegment>,
    val voice: Map<String, VoiceSource>,
    val fadeMs: Int,
    val subtitles: List<PlanSubtitle> = emptyList(),
    val captions: List<PlanSubtitle> = emptyList(),
    /** How subtitles are drawn; null in plans from before subtitle looks. */
    val subtitleLook: SubtitleLook? = null,
    val images: List<PlanImage> = emptyList(),
    /** Videos added by the user, composited over the edit as extra video layers. */
    val videos: List<PlanVideoOverlay> = emptyList(),
    /** Volume of the speech and the video's own sound: 1 = as recorded. */
    val voiceGain: Double = 1.0,
    /** (preset, strength) or null when the light is off. */
    val light: Pair<String, Double>? = null,
    val music: PlanMusic? = null,
    /** On-phone enhancement for clips without an AI picture: "natural" or "strong". */
    val enhance: EnhanceLevel? = null,
    /** Warmth, contrast and saturation change for every clip; null = none (older plans). */
    val colourAdjust: ColourAdjust? = null,
) {
    val hasHdr get() = sources.values.any { it.isHdr && it.videoUri == null }
}

internal object PlanParser {
    private fun us(seconds: Double) = (seconds * 1_000_000).roundToLong()

    fun parse(json: String): Plan {
        val root = try {
            JSONObject(json)
        } catch (e: Exception) {
            throw FlutterError("PLAN_INVALID", "The edit plan is not valid JSON.", e.message)
        }
        try {
            if (root.getString("schema_version") != "2.0") {
                throw FlutterError("PLAN_INVALID", "Unsupported plan version.", root.optString("schema_version"))
            }
            val out = root.getJSONObject("output")
            val sources = root.getJSONArray("sources").let { arr ->
                (0 until arr.length()).map { arr.getJSONObject(it) }.associate { s ->
                    s.getString("id") to PlanSource(
                        id = s.getString("id"),
                        uri = s.getString("uri"),
                        durationUs = (s.getDouble("duration_s") * 1_000_000).roundToLong(),
                        width = s.getInt("width"),
                        height = s.getInt("height"),
                        rotation = s.getInt("rotation"),
                        fps = s.getDouble("fps"),
                        hasAudio = s.getBoolean("has_audio"),
                        isHdr = s.optBoolean("is_hdr", false),
                        stats = s.optJSONObject("stats")?.let {
                            ClipStats(it.getDouble("luma"), it.getDouble("r"), it.getDouble("g"), it.getDouble("b"))
                        },
                        face = s.optJSONObject("face")?.let { it.getDouble("x") to it.getDouble("y") },
                        isImage = s.optBoolean("is_image", false),
                        videoUri = s.optJSONObject("video")?.optString("uri")?.takeIf { it.isNotEmpty() },
                        videoOffsetUs = ((s.optJSONObject("video")?.optDouble("offset_s", 0.0) ?: 0.0) * 1_000_000).roundToLong(),
                        videoDurationUs = ((s.optJSONObject("video")?.optDouble("duration_s", 0.0) ?: 0.0) * 1_000_000).roundToLong(),
                    )
                }
            }
            val segments = root.getJSONArray("video").let { arr ->
                (0 until arr.length()).map { arr.getJSONObject(it) }.map { v ->
                    val c = v.getJSONObject("crop")
                    PlanSegment(
                        id = v.getString("id"),
                        clipId = v.getString("clip_id"),
                        srcStartMs = (v.getDouble("src_start") * 1000).roundToLong(),
                        srcEndMs = (v.getDouble("src_end") * 1000).roundToLong(),
                        crop = PlanCrop(c.getDouble("x"), c.getDouble("y"), c.getDouble("w"), c.getDouble("h")),
                    )
                }
            }
            val rawTransitions = root.optJSONArray("transitions")?.let { arr ->
                (0 until arr.length()).map { arr.getJSONObject(it) }.map { t ->
                    RawTransition(
                        outSegment = t.getString("out_segment"),
                        inSegment = t.getString("in_segment"),
                        kind = t.getString("kind"),
                        boundaryTimeUs = us(t.getDouble("time_s")),
                        durationUs = us(t.getDouble("duration_s")),
                    )
                }
            } ?: emptyList()
            if (segments.isEmpty()) {
                throw FlutterError("PLAN_EMPTY", "Everything in this video is cut. Turn some cuts off.", null)
            }
            for (s in segments) {
                if (s.clipId !in sources) throw FlutterError("PLAN_INVALID", "Unknown clip ${s.clipId}.", null)
                if (s.srcEndMs <= s.srcStartMs) throw FlutterError("PLAN_INVALID", "Empty segment ${s.id}.", null)
            }
            val voice = root.getJSONObject("voice")
            val voiceSources = voice.getJSONObject("sources").let { o ->
                o.keys().asSequence().associateWith { k ->
                    val v = o.getJSONObject(k)
                    VoiceSource(if (v.getString("kind") == "file" && !v.isNull("path")) v.getString("path") else null)
                }
            }
            fun overlays(kind: String) = root.optJSONObject("overlays")?.optJSONArray(kind)?.let { arr ->
                (0 until arr.length()).map { arr.getJSONObject(it) }.map { o ->
                    val p = o.getJSONObject("payload")
                    val words = p.optJSONArray("out_words")?.let { w ->
                        (0 until w.length()).map { w.getJSONObject(it) }.map {
                            Triple(it.getString("t"), us(it.getDouble("s")), us(it.getDouble("e")))
                        }
                    } ?: emptyList()
                    PlanSubtitle(
                        startUs = us(o.getDouble("start")),
                        endUs = us(o.getDouble("end")),
                        text = p.optString("text", ""),
                        words = words,
                        style = p.optString("style", if (kind == "captions") "caption" else "highlight"),
                        y = p.optDouble("y", if (kind == "captions") 0.13 else 0.72),
                        scale = p.optDouble("scale", if (kind == "captions") 0.8 else 1.0),
                        x = p.optDouble("x", 0.5),
                        keys = p.optJSONArray("keys")?.let { a -> (0 until a.length()).map { a.getInt(it) }.toSet() } ?: emptySet(),
                        emoji = p.optString("emoji", "").ifEmpty { null },
                        speaker = p.optString("speaker", "").ifEmpty { null },
                        speakerColor = if (p.has("speaker_color") && !p.isNull("speaker_color")) p.getLong("speaker_color").toInt() else null,
                        second = p.optString("second", "").ifEmpty { null },
                    )
                }
            } ?: emptyList()
            val videos = root.optJSONObject("overlays")?.optJSONArray("videos")?.let { arr ->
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
            val subtitles = overlays("subtitles")
            val captions = overlays("captions")
            val images = root.optJSONObject("overlays")?.optJSONArray("images")?.let { arr ->
                (0 until arr.length()).map { arr.getJSONObject(it) }.mapNotNull { o ->
                    val p = o.getJSONObject("payload")
                    val path = p.optString("path", "")
                    if (path.isEmpty()) null else PlanImage(
                        startUs = us(o.getDouble("start")),
                        endUs = us(o.getDouble("end")),
                        path = path,
                        layout = if (p.optString("layout") == "card") "card" else "full",
                        gif = p.optBoolean("gif", false),
                        x = p.optDouble("x", 0.5),
                        y = p.optDouble("y", if (p.optString("layout") == "card") 0.36 else 0.5),
                        scale = p.optDouble("scale", 1.0),
                    )
                }
            } ?: emptyList()
            return Plan(
                width = out.getInt("width"),
                height = out.getInt("height"),
                fps = out.getDouble("fps"),
                durationMs = (root.getDouble("duration_s") * 1000).roundToLong(),
                sources = sources,
                segments = attachTransitions(segments, rawTransitions),
                voice = voiceSources,
                fadeMs = voice.getInt("fade_ms"),
                subtitles = subtitles,
                subtitleLook = root.optJSONObject("subtitle_look")?.let { SubtitleLook.parse(it) },
                captions = captions,
                images = images,
                videos = videos,
                voiceGain = voice.optDouble("volume", 1.0),
                light = root.optJSONObject("light")?.let { it.getString("preset") to it.getDouble("strength") },
                enhance = root.optJSONObject("enhance")?.let { EnhanceLevel.of(it.optString("level")) },
                colourAdjust = root.optJSONObject("colour_adjust")?.let {
                    ColourAdjust(
                        warmth = it.optDouble("warmth", 0.0).coerceIn(-0.10, 0.10),
                        contrast = it.optDouble("contrast", 0.0).coerceIn(-0.25, 0.25),
                        saturation = it.optDouble("saturation", 0.0).coerceIn(-0.30, 0.30),
                    )
                },
                music = root.optJSONObject("music")?.let { m ->
                    val sp = m.getJSONArray("speech")
                    PlanMusic(
                        path = m.getString("path"),
                        volume = m.getDouble("volume"),
                        fadeOutS = m.getDouble("fade_out_s"),
                        duckDb = m.getDouble("duck_db"),
                        speech = (0 until sp.length()).map { sp.getJSONArray(it).let { r -> r.getDouble(0) to r.getDouble(1) } },
                    )
                },
            )
        } catch (e: FlutterError) {
            throw e
        } catch (e: Exception) {
            throw FlutterError("PLAN_INVALID", "The edit plan is incomplete.", e.message)
        }
    }
}
