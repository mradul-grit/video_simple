"""Adds enhancement to the native plan: AI video per source, enhance level, preview size cap."""

from pathlib import Path

root = Path(__file__).resolve().parents[1] / "mobile/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine"


def patch(name: str, pairs: list[tuple[str, str]]) -> None:
    p = root / name
    s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
    for old, new in pairs:
        if new in s:
            continue
        if old not in s:
            raise SystemExit(f"{name}: missing {old[:70]!r}")
        s = s.replace(old, new, 1)
    p.write_text(s, encoding="utf-8")
    print("ok", name)


patch(
    "Plan.kt",
    [
        (
            "    /** A still photo shown for [durationUs]. */\n    val isImage: Boolean = false,\n) {",
            "    /** A still photo shown for [durationUs]. */\n    val isImage: Boolean = false,\n"
            "    /**\n"
            "     * The AI-enhanced picture of this clip (video only, the sound stays the original's), and where\n"
            "     * it starts in the clip: source time t is at t - [videoOffsetMs] in that file.\n"
            "     */\n"
            "    val videoUri: String? = null,\n"
            "    val videoOffsetMs: Long = 0,\n"
            ") {",
        ),
        (
            "    val music: PlanMusic? = null,\n) {\n    val hasHdr get() = sources.values.any { it.isHdr }",
            "    val music: PlanMusic? = null,\n"
            "    /** On-phone enhancement for clips without an AI picture: \"natural\" or \"strong\". */\n"
            "    val enhance: EnhanceLevel? = null,\n"
            ") {\n    val hasHdr get() = sources.values.any { it.isHdr && it.videoUri == null }",
        ),
        (
            "                        isImage = s.optBoolean(\"is_image\", false),\n                    )",
            "                        isImage = s.optBoolean(\"is_image\", false),\n"
            "                        videoUri = s.optJSONObject(\"video\")?.optString(\"uri\")?.takeIf { it.isNotEmpty() },\n"
            "                        videoOffsetMs = ((s.optJSONObject(\"video\")?.optDouble(\"offset_s\", 0.0) ?: 0.0) * 1000).roundToLong(),\n"
            "                    )",
        ),
        (
            "                light = root.optJSONObject(\"light\")?.let { it.getString(\"preset\") to it.getDouble(\"strength\") },",
            "                light = root.optJSONObject(\"light\")?.let { it.getString(\"preset\") to it.getDouble(\"strength\") },\n"
            "                enhance = root.optJSONObject(\"enhance\")?.let { EnhanceLevel.of(it.optString(\"level\")) },",
        ),
    ],
)

patch(
    "PlanComposition.kt",
    [
        (
            "    fun build(context: Context, plan: Plan, forExport: Boolean = false): Composition {\n"
            "        appContext = context.applicationContext\n",
            "    fun build(context: Context, fullPlan: Plan, forExport: Boolean = false): Composition {\n"
            "        appContext = context.applicationContext\n"
            "        // The preview never renders above 1080p-class: a 2K/4K export would only slow it down.\n"
            "        val plan = if (forExport) fullPlan else previewSized(fullPlan)\n",
        ),
        (
            "            } else {\n                EditedMediaItem.Builder(mediaItem(src.uri, seg))\n"
            "                    .setRemoveAudio(true)\n                    .setDurationUs(src.durationUs)",
            "            } else {\n"
            "                // An AI-enhanced clip shows its enhanced picture; its sound stays the original's.\n"
            "                val item = if (src.videoUri != null) mediaItem(src.videoUri, seg, src.videoOffsetMs) else mediaItem(src.uri, seg)\n"
            "                EditedMediaItem.Builder(item)\n"
            "                    .setRemoveAudio(true)\n"
            "                    .apply { if (src.videoUri == null) setDurationUs(src.durationUs) }",
        ),
        (
            "    private fun mediaItem(uri: String, seg: PlanSegment): MediaItem =\n"
            "        MediaItem.Builder()\n"
            "            .setUri(Uris.parse(uri))\n"
            "            .setClippingConfiguration(\n"
            "                MediaItem.ClippingConfiguration.Builder()\n"
            "                    .setStartPositionMs(seg.srcStartMs)\n"
            "                    .setEndPositionMs(seg.srcEndMs)\n",
            "    private fun mediaItem(uri: String, seg: PlanSegment, offsetMs: Long = 0): MediaItem =\n"
            "        MediaItem.Builder()\n"
            "            .setUri(Uris.parse(uri))\n"
            "            .setClippingConfiguration(\n"
            "                MediaItem.ClippingConfiguration.Builder()\n"
            "                    .setStartPositionMs((seg.srcStartMs - offsetMs).coerceAtLeast(0))\n"
            "                    .setEndPositionMs((seg.srcEndMs - offsetMs).coerceAtLeast(1))\n",
        ),
        (
            "    private fun videoEffects(plan: Plan, seg: PlanSegment, src: PlanSource): List<Effect> {\n"
            "        val effects = mutableListOf<Effect>()\n",
            "    /** [plan] scaled to fit 1920 px on its long side (same shape), for the live preview. */\n"
            "    private fun previewSized(plan: Plan): Plan {\n"
            "        val long = maxOf(plan.width, plan.height)\n"
            "        if (long <= PREVIEW_MAX_LONG) return plan\n"
            "        val k = PREVIEW_MAX_LONG.toDouble() / long\n"
            "        fun even(v: Int) = maxOf(2, ((v * k) / 2).toInt() * 2)\n"
            "        return plan.copy(width = even(plan.width), height = even(plan.height))\n"
            "    }\n\n"
            "    private const val PREVIEW_MAX_LONG = 1920\n\n"
            "    private fun videoEffects(plan: Plan, seg: PlanSegment, src: PlanSource): List<Effect> {\n"
            "        val effects = mutableListOf<Effect>()\n"
            "        // On-phone enhancement works on the clip's own pixels, before framing and scaling. Clips\n"
            "        // with an AI picture are already clean and sharp, and photos do not need it.\n"
            "        val enhance = plan.enhance?.takeIf { src.videoUri == null && !src.isImage }\n"
            "        if (enhance != null) effects += EnhanceEffect(enhance)\n",
        ),
        (
            "        effects += Presentation.createForWidthAndHeight(plan.width, plan.height, layout)\n",
            "        effects += Presentation.createForWidthAndHeight(plan.width, plan.height, layout)\n"
            "        if (enhance != null) effects += SharpenEffect(enhance.sharpen)\n",
        ),
    ],
)
