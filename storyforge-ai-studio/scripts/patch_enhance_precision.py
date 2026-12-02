"""AI picture timing to the microsecond, its own duration in the plan, and a probe of every
download before it is used (idempotent, exact matches)."""

from pathlib import Path

root = Path(__file__).resolve().parents[1]
kt = "mobile/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine"


def patch(rel: str, pairs: list[tuple[str, str]]) -> None:
    p = root / rel
    s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
    for old, new in pairs:
        if new in s:
            continue
        if old not in s:
            raise SystemExit(f"{rel}: missing {old[:90]!r}")
        s = s.replace(old, new, 1)
    p.write_text(s, encoding="utf-8")
    print("ok", rel)


patch(
    f"{kt}/Plan.kt",
    [
        (
            "     * The AI-enhanced picture of this clip (video only, the sound stays the original's), and where\n"
            "     * it starts in the clip: source time t is at t - [videoOffsetMs] in that file.\n"
            "     */\n"
            "    val videoUri: String? = null,\n"
            "    val videoOffsetMs: Long = 0,\n",
            "     * The AI-enhanced picture of this clip (video only, the sound stays the original's), where it\n"
            "     * starts in the clip (source time t is at t - [videoOffsetUs] in that file, to the microsecond)\n"
            "     * and the file's own length.\n"
            "     */\n"
            "    val videoUri: String? = null,\n"
            "    val videoOffsetUs: Long = 0,\n"
            "    val videoDurationUs: Long = 0,\n",
        ),
        (
            "                        videoOffsetMs = ((s.optJSONObject(\"video\")?.optDouble(\"offset_s\", 0.0) ?: 0.0) * 1000).roundToLong(),\n",
            "                        videoOffsetUs = ((s.optJSONObject(\"video\")?.optDouble(\"offset_s\", 0.0) ?: 0.0) * 1_000_000).roundToLong(),\n"
            "                        videoDurationUs = ((s.optJSONObject(\"video\")?.optDouble(\"duration_s\", 0.0) ?: 0.0) * 1_000_000).roundToLong(),\n",
        ),
    ],
)

patch(
    f"{kt}/PlanComposition.kt",
    [
        (
            "                val item = if (src.videoUri != null) mediaItem(src.videoUri, seg, src.videoOffsetMs) else mediaItem(src.uri, seg)\n"
            "                EditedMediaItem.Builder(item)\n"
            "                    .setRemoveAudio(true)\n"
            "                    .apply { if (src.videoUri == null) setDurationUs(src.durationUs) }",
            "                val item = if (src.videoUri != null) aiMediaItem(src.videoUri, seg, src.videoOffsetUs) else mediaItem(src.uri, seg)\n"
            "                EditedMediaItem.Builder(item)\n"
            "                    .setRemoveAudio(true)\n"
            "                    .setDurationUs(if (src.videoUri != null && src.videoDurationUs > 0) src.videoDurationUs else src.durationUs)",
        ),
        (
            "    private fun mediaItem(uri: String, seg: PlanSegment, offsetMs: Long = 0): MediaItem =\n"
            "        MediaItem.Builder()\n"
            "            .setUri(Uris.parse(uri))\n"
            "            .setClippingConfiguration(\n"
            "                MediaItem.ClippingConfiguration.Builder()\n"
            "                    .setStartPositionMs((seg.srcStartMs - offsetMs).coerceAtLeast(0))\n"
            "                    .setEndPositionMs((seg.srcEndMs - offsetMs).coerceAtLeast(1))\n",
            "    /**\n"
            "     * The AI picture of [seg]: the same moments as the original clip, moved by [offsetUs]. The\n"
            "     * window is moved a further [AI_TOLERANCE_US] earlier so frame times that differ from the\n"
            "     * original's by rounding (whole microseconds, the 90 kHz MP4 clock) still fall on the same side\n"
            "     * of a cut: a cut exactly on a frame shows that frame in both. Frame gaps are 16 ms or more, so\n"
            "     * no other frame moves across.\n"
            "     */\n"
            "    private fun aiMediaItem(uri: String, seg: PlanSegment, offsetUs: Long): MediaItem =\n"
            "        MediaItem.Builder()\n"
            "            .setUri(Uris.parse(uri))\n"
            "            .setClippingConfiguration(\n"
            "                MediaItem.ClippingConfiguration.Builder()\n"
            "                    .setStartPositionUs((seg.srcStartMs * 1000 - offsetUs - AI_TOLERANCE_US).coerceAtLeast(0))\n"
            "                    .setEndPositionUs((seg.srcEndMs * 1000 - offsetUs - AI_TOLERANCE_US).coerceAtLeast(1000))\n"
            "                    .build(),\n"
            "            )\n"
            "            .build()\n\n"
            "    private const val AI_TOLERANCE_US = 20L\n\n"
            "    private fun mediaItem(uri: String, seg: PlanSegment): MediaItem =\n"
            "        MediaItem.Builder()\n"
            "            .setUri(Uris.parse(uri))\n"
            "            .setClippingConfiguration(\n"
            "                MediaItem.ClippingConfiguration.Builder()\n"
            "                    .setStartPositionMs(seg.srcStartMs)\n"
            "                    .setEndPositionMs(seg.srcEndMs)\n",
        ),
    ],
)

patch(
    "mobile/lib/features/editor/render_plan.dart",
    [
        (
            "    this.videoUri,\n    this.videoOffsetS = 0,\n  });\n",
            "    this.videoUri,\n    this.videoOffsetS = 0,\n    this.videoDurationS = 0,\n  });\n",
        ),
        (
            "  final String? videoUri;\n  final double videoOffsetS;\n",
            "  final String? videoUri;\n  final double videoOffsetS;\n\n  /// Length of the [videoUri] file.\n  final double videoDurationS;\n",
        ),
        (
            "          if (c.videoUri != null) 'video': {'uri': c.videoUri, 'offset_s': _r(c.videoOffsetS)},\n",
            "          // Microseconds: the AI picture must pick the same frame as the original at every cut.\n"
            "          if (c.videoUri != null)\n"
            "            'video': {'uri': c.videoUri, 'offset_s': _us(c.videoOffsetS), 'duration_s': _us(c.videoDurationS)},\n",
        ),
        (
            "double _r(double v) => (v * 1000).roundToDouble() / 1000;\n",
            "double _r(double v) => (v * 1000).roundToDouble() / 1000;\ndouble _us(double v) => (v * 1e6).roundToDouble() / 1e6;\n",
        ),
    ],
)

patch(
    "mobile/lib/features/enhance/enhance_models.dart",
    [
        ("    this.width = 0,\n    this.height = 0,\n  });\n", "    this.width = 0,\n    this.height = 0,\n    this.durationS = 0,\n  });\n"),
        (
            "    height: (j['height'] as num?)?.toInt() ?? 0,\n  );\n",
            "    height: (j['height'] as num?)?.toInt() ?? 0,\n    durationS: (j['duration_s'] as num?)?.toDouble() ?? 0,\n  );\n",
        ),
        (
            "  final int width;\n  final int height;\n\n  bool get ready",
            "  final int width;\n  final int height;\n\n  /// Length of the picture file (measured on the phone after the download).\n  final double durationS;\n\n  bool get ready",
        ),
        ("    width: width,\n    height: height,\n  );\n\n  Map<String, dynamic> toJson()", "    width: width,\n    height: height,\n    durationS: durationS,\n  );\n\n  Map<String, dynamic> toJson()"),
        ("    'width': width,\n    'height': height,\n  };", "    'width': width,\n    'height': height,\n    'duration_s': durationS,\n  };"),
    ],
)

patch(
    "mobile/lib/features/enhance/enhance_controller.dart",
    [
        (
            "        offsetS: cut.startMs / 1000,\n        endS: (cut.startMs + cut.durationMs) / 1000,\n",
            "        offsetS: cut.startUs / 1e6,\n        endS: cut.startUs / 1e6 + cut.durationMs / 1000,\n",
        ),
        (
            "      final size = await File(path).length();\n"
            "      if (job.resultBytes != null && size != job.resultBytes) {\n"
            "        await _deleteFile(path);\n"
            "        throw const FileSystemException('The download was incomplete.');\n"
            "      }\n",
            "      final size = await File(path).length();\n"
            "      if (job.resultBytes != null && size != job.resultBytes) {\n"
            "        await _deleteFile(path);\n"
            "        throw const FileSystemException('The download was incomplete.');\n"
            "      }\n"
            "      // A file the phone can't read is never put in the edit.\n"
            "      final ClipInfo info;\n"
            "      try {\n"
            "        info = await ref.read(mediaEngineProvider).probe(path);\n"
            "      } on Object {\n"
            "        await _deleteFile(path);\n"
            "        throw const FileSystemException('The sharpened video could not be read.');\n"
            "      }\n",
        ),
        (
            "          jobId: job.id,\n          width: c.width,\n          height: c.height,\n        ),\n      );\n      unawaited(_dropServerJob(api, job.id));",
            "          jobId: job.id,\n          width: c.width,\n          height: c.height,\n          durationS: info.durationMs / 1000,\n        ),\n      );\n      unawaited(_dropServerJob(api, job.id));",
        ),
        (
            "import 'package:flutter_riverpod/flutter_riverpod.dart';\n",
            "import 'package:flutter_riverpod/flutter_riverpod.dart';\nimport 'package:media_engine/media_engine.dart' show ClipInfo;\n",
        ),
    ],
)

patch(
    "mobile/lib/features/edit/edit_controller.dart",
    [
        (
            "            videoUri: ai[c.id]?.path,\n            videoOffsetS: ai[c.id]?.offsetS ?? 0,\n",
            "            videoUri: ai[c.id]?.path,\n            videoOffsetS: ai[c.id]?.offsetS ?? 0,\n"
            "            videoDurationS: ai[c.id] == null ? 0 : _aiDuration(ai[c.id]!),\n",
        ),
        (
            "  RenderPlan _planWith(EditSettings s, List<EditItem> items, Map<String, EnhancedClip> ai) {\n",
            "  /// The AI picture's length; older records (before it was measured) use the part it covers.\n"
            "  static double _aiDuration(EnhancedClip c) => c.durationS > 0 ? c.durationS : c.endS - c.offsetS + 0.1;\n\n"
            "  RenderPlan _planWith(EditSettings s, List<EditItem> items, Map<String, EnhancedClip> ai) {\n",
        ),
    ],
)
