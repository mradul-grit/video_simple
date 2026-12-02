"""Editor controller: export size, enhance level and AI pictures in the render plan."""

from pathlib import Path

lib = Path(__file__).resolve().parents[1] / "mobile/lib"


def patch(rel: str, pairs: list[tuple[str, str]]) -> None:
    p = lib / rel
    s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
    for old, new in pairs:
        if new in s:
            continue
        if old not in s:
            raise SystemExit(f"{rel}: missing {old[:80]!r}")
        s = s.replace(old, new, 1)
    p.write_text(s, encoding="utf-8")
    print("ok", rel)


patch(
    "features/projects/output_format.dart",
    [
        (
            "FrameSize outputSize(String preset,",
            """/// [base] scaled so its short side is [shortSide] (same shape, even numbers). 0 keeps [base].
/// [maxShort] is what the phone's encoder can do.
FrameSize scaledOutput(FrameSize base, int shortSide, {int maxShort = 2160}) {
  if (shortSide <= 0) return base;
  final short = math.min(base.width, base.height);
  if (short <= 0) return base;
  final k = math.min(shortSide, maxShort) / short;
  int even(double v) => math.max(2, (v / 2).round() * 2);
  return (width: even(base.width * k), height: even(base.height * k));
}

FrameSize outputSize(String preset,""",
        ),
    ],
)

patch(
    "features/edit/edit_controller.dart",
    [
        (
            "import '../dub/dub_controller.dart';\n",
            "import '../dub/dub_controller.dart';\nimport '../enhance/enhance_controller.dart';\nimport '../enhance/enhance_models.dart';\n",
        ),
        (
            "  ProjectDubs _dubs = const ProjectDubs();\n",
            "  ProjectDubs _dubs = const ProjectDubs();\n"
            "  ProjectEnhancements _ai = const ProjectEnhancements();\n"
            "  int _maxShort = 1080;\n",
        ),
        (
            "    ref.listen(imageLibraryProvider(projectId), (_, next) {\n      _images = next;\n      _rebuild();\n    });\n",
            "    ref.listen(imageLibraryProvider(projectId), (_, next) {\n      _images = next;\n      _rebuild();\n    });\n"
            "    ref.listen(enhanceProvider(projectId), (_, next) {\n      _ai = next;\n      _rebuild();\n    });\n"
            "    ref.listen(deviceProfileProvider, (_, next) {\n"
            "      final m = maxShortSide(next.value);\n"
            "      if (m != _maxShort) {\n        _maxShort = m;\n        _rebuild();\n      }\n"
            "    }, fireImmediately: true);\n",
        ),
        (
            "  RenderPlan _plan(EditSettings s, List<EditItem> items) {\n",
            "  /// The plan, with AI pictures for the clips whose picture covers every part the edit uses.\n"
            "  RenderPlan _plan(EditSettings s, List<EditItem> items) {\n"
            "    final base = _planWith(s, items, const {});\n"
            "    if (!s.aiEnhance || !_ai.clips.values.any((c) => c.ready)) return base;\n"
            "    final used = usedRanges(base);\n"
            "    final ai = <String, EnhancedClip>{\n"
            "      for (final c in _ai.clips.values)\n"
            "        if (used[c.clipId] case final r? when c.covers(r.start, r.end)) c.clipId: c,\n"
            "    };\n"
            "    return ai.isEmpty ? base : _planWith(s, items, ai);\n"
            "  }\n\n"
            "  RenderPlan _planWith(EditSettings s, List<EditItem> items, Map<String, EnhancedClip> ai) {\n",
        ),
        (
            "    final size = outputSize(_preset, [",
            "    final formatSize = outputSize(_preset, [",
        ),
        (
            "    ]);\n    final suggestions = [",
            "    ]);\n"
            "    final size = scaledOutput(formatSize, s.outputQuality.shortSide, maxShort: _maxShort);\n"
            "    final suggestions = [",
        ),
        (
            "            stats: _stats[c.id],\n            isImage: c.isImage,\n",
            "            stats: _stats[c.id],\n            isImage: c.isImage,\n"
            "            videoUri: ai[c.id]?.path,\n"
            "            videoOffsetS: ai[c.id]?.offsetS ?? 0,\n",
        ),
        (
            "        lightPreset: s.light.planName,\n",
            "        lightPreset: s.light.planName,\n        enhance: s.enhance.name,\n",
        ),
    ],
)

patch(
    "features/editor/render_plan.dart",
    [
        (
            "/// Whether a suggestion is part of the edit right now.",
            """/// The part of each clip the edit uses (first and last source second of its segments).
Map<String, ({double start, double end})> usedRanges(RenderPlan plan) {
  final out = <String, ({double start, double end})>{};
  for (final v in (plan.json['video'] as List? ?? const [])) {
    final m = (v as Map).cast<String, dynamic>();
    final id = m['clip_id'] as String;
    final a = (m['src_start'] as num).toDouble(), b = (m['src_end'] as num).toDouble();
    final r = out[id];
    out[id] = r == null ? (start: a, end: b) : (start: math.min(r.start, a), end: math.max(r.end, b));
  }
  return out;
}

/// Whether a suggestion is part of the edit right now.""",
        ),
    ],
)
