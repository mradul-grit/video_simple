"""Composition: added videos drawn by VideoOverlay; their sound as gap-first audio sequences."""

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PC = ROOT / "mobile/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine/PlanComposition.kt"
s = PC.read_text(encoding="utf-8").replace("\r\n", "\n")

# 1. no extra video layers or compositor settings
s = s.replace(
    "        // Videos the user added: one extra video layer each (hardware decoded, sound in step).\n        plan.videos.forEach { sequences += videoOverlaySequence(plan, it) }\n        val builder = Composition.Builder(sequences)\n        if (plan.videos.isNotEmpty()) builder.setVideoCompositorSettings(OverlayCompositor(plan))\n",
    "        // Sound of the videos the user added: one audio-only sequence each, silent until the video\n        // appears. (Their pictures are drawn by VideoOverlay below: a single video layer keeps the\n        // compositor deterministic, see VideoOverlay.)\n        plan.videos.forEach { v -> videoSoundSequence(v)?.let { sequences += it } }\n        val builder = Composition.Builder(sequences)\n",
)
# 2. overlay order: pictures, then added videos, then subtitles/captions on top
s = s.replace(
    "        if (forExport && plan.images.isNotEmpty()) overlays += ImageOverlay(plan.width, plan.height, plan.images)\n",
    "        if (forExport && plan.images.isNotEmpty()) overlays += ImageOverlay(plan.width, plan.height, plan.images)\n        // Added videos play in the preview too: the app cannot draw them itself.\n        if (plan.videos.isNotEmpty()) overlays += VideoOverlay(context, plan.width, plan.height, plan.videos)\n",
)
# 3. replace the video-layer builder and compositor with the sound sequence
a = s.index("    /** [gap, the video, nothing]: the layer exists only while the video plays. */")
b = s.index("    private fun mediaItem(uri: String, seg: PlanSegment): MediaItem =")
s = (
    s[:a]
    + '''    /** [silence until it appears, the video's sound]: null when it is muted or has none. */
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
            if (v.startUs > 0) silenceItems(v.startUs).forEach { addItem(it) }
            addItem(item)
        }.build()
    }

'''
    + s[b:]
)
# the silence helper needs a context-free variant: reuse the existing one through a stored context
s = s.replace("            if (v.startUs > 0) silenceItems(v.startUs).forEach { addItem(it) }", "            if (v.startUs > 0) silence(appContext!!, v.startUs).forEach { addItem(it) }")
s = s.replace("    fun build(context: Context, plan: Plan, forExport: Boolean = false): Composition {\n", "    private var appContext: Context? = null\n\n    fun build(context: Context, plan: Plan, forExport: Boolean = false): Composition {\n        appContext = context.applicationContext\n", 1)
for imp in (
    "import androidx.media3.common.OverlaySettings\n",
    "import androidx.media3.common.VideoCompositorSettings\n",
    "import androidx.media3.common.util.Size\n",
    "import androidx.media3.effect.StaticOverlaySettings\n",
):
    s = s.replace(imp, "", 1)
PC.write_text(s, encoding="utf-8", newline="\n")
print("ok", PC.name)

# ImageOverlay keeps preview drawing to the app; VideoOverlay is not in Plan's overlay order
