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
)

/** Where a clip's voice comes from: its own audio or a cleaned file aligned with the clip. */
internal data class VoiceSource(val path: String?)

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
    val images: List<PlanImage> = emptyList(),
    /** (preset, strength) or null when the light is off. */
    val light: Pair<String, Double>? = null,
    val music: PlanMusic? = null,
) {
    val hasHdr get() = sources.values.any { it.isHdr }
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
                segments = segments,
                voice = voiceSources,
                fadeMs = voice.getInt("fade_ms"),
                subtitles = subtitles,
                captions = captions,
                images = images,
                light = root.optJSONObject("light")?.let { it.getString("preset") to it.getDouble("strength") },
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
