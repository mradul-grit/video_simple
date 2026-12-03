"""Native export: subtitle look and per-line extras (idempotent)."""
from pathlib import Path

d = Path(__file__).resolve().parents[1] / "mobile/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine"


def patch(name, pairs):
    p = d / name
    s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
    for old, new in pairs:
        if new in s:
            continue
        if old not in s:
            raise SystemExit(f"{name}: missing {old[:70]!r}")
        s = s.replace(old, new, 1)
    p.write_text(s, encoding="utf-8")
    print("ok", name)


patch("SubtitleOverlay.kt", [
    (
        "    /** Horizontal centre of the block, fraction of the width (the user can drag it). */\n    val x: Double = 0.5,\n)",
        "    /** Horizontal centre of the block, fraction of the width (the user can drag it). */\n    val x: Double = 0.5,\n"
        "    /** Key word indexes, emoji, speaker name and colour, translated second line (by style). */\n"
        "    val keys: Set<Int> = emptySet(),\n    val emoji: String? = null,\n    val speaker: String? = null,\n"
        "    val speakerColor: Int? = null,\n    val second: String? = null,\n)",
    ),
    (
        "internal class SubtitleOverlay(\n    private val width: Int,\n    private val height: Int,\n    subtitles: List<PlanSubtitle>,\n) : BitmapOverlay() {\n",
        "internal class SubtitleOverlay(\n    private val width: Int,\n    private val height: Int,\n    subtitles: List<PlanSubtitle>,\n"
        "    /** With a look (subtitles in plans from this version on) lines are drawn by SubtitleLookDraw. */\n"
        "    private val context: android.content.Context? = null,\n    private val look: SubtitleLook? = null,\n) : BitmapOverlay() {\n",
    ),
    (
        "        val s = items[index]\n        val highlighted = ",
        "        val s = items[index]\n"
        "        if (look != null && context != null) {\n"
        "            val key = index.toLong() * 1_000_003L + SubtitleLookDraw.key(s, presentationTimeUs, look)\n"
        "            if (key != shownKey) {\n"
        "                frame.eraseColor(Color.TRANSPARENT)\n"
        "                SubtitleLookDraw.draw(Canvas(frame), context, width, height, s, presentationTimeUs, look)\n"
        "                shownKey = key\n"
        "            }\n"
        "            return frame\n"
        "        }\n"
        "        val highlighted = ",
    ),
])

patch("Plan.kt", [
    (
        "    val captions: List<PlanSubtitle> = emptyList(),\n",
        "    val captions: List<PlanSubtitle> = emptyList(),\n    /** How subtitles are drawn; null in plans from before subtitle looks. */\n"
        "    val subtitleLook: SubtitleLook? = null,\n",
    ),
    (
        "                        x = p.optDouble(\"x\", 0.5),\n                    )",
        "                        x = p.optDouble(\"x\", 0.5),\n"
        "                        keys = p.optJSONArray(\"keys\")?.let { a -> (0 until a.length()).map { a.getInt(it) }.toSet() } ?: emptySet(),\n"
        "                        emoji = p.optString(\"emoji\", \"\").ifEmpty { null },\n"
        "                        speaker = p.optString(\"speaker\", \"\").ifEmpty { null },\n"
        "                        speakerColor = if (p.has(\"speaker_color\") && !p.isNull(\"speaker_color\")) p.getLong(\"speaker_color\").toInt() else null,\n"
        "                        second = p.optString(\"second\", \"\").ifEmpty { null },\n"
        "                    )",
    ),
    (
        "                subtitles = subtitles,\n",
        "                subtitles = subtitles,\n"
        "                subtitleLook = root.optJSONObject(\"subtitle_look\")?.let { SubtitleLook.parse(it) },\n",
    ),
])

patch("PlanComposition.kt", [
    (
        "        if (forExport && plan.subtitles.isNotEmpty()) overlays += SubtitleOverlay(plan.width, plan.height, plan.subtitles)\n",
        "        if (forExport && plan.subtitles.isNotEmpty()) {\n"
        "            overlays += SubtitleOverlay(plan.width, plan.height, plan.subtitles, context, plan.subtitleLook)\n"
        "        }\n",
    ),
])