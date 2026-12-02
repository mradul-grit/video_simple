"""Enhancement settings in the Dart edit model and render plan (idempotent, exact matches)."""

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
    "features/edit/edit_settings.dart",
    [
        (
            "enum SubtitleStyle {",
            """/// On-phone picture enhancement (cleaner and sharper), live in the preview and the export.
enum EnhanceLevel {
  off('Off'),
  natural('Natural'),
  strong('Strong');

  const EnhanceLevel(this.label);
  final String label;
}

/// Export size. [auto] keeps the format's own size (1080x1920, or the clip's size for "Video");
/// the others set the short side.
enum OutputQuality {
  auto('Standard', 0),
  p1080('1080p', 1080),
  p1440('2K', 1440),
  p2160('4K', 2160);

  const OutputQuality(this.label, this.shortSide);
  final String label;
  final int shortSide;
}

enum SubtitleStyle {""",
        ),
        (
            "    this.userMedia = const [],\n  });",
            "    this.userMedia = const [],\n"
            "    this.enhance = EnhanceLevel.off,\n"
            "    this.outputQuality = OutputQuality.auto,\n"
            "    this.aiEnhance = true,\n"
            "  });",
        ),
        (
            "      userMedia: [for (final m in (j['user_media'] as List? ?? const [])) UserMedia.fromJson((m as Map).cast())],\n",
            "      userMedia: [for (final m in (j['user_media'] as List? ?? const [])) UserMedia.fromJson((m as Map).cast())],\n"
            "      enhance: pick(EnhanceLevel.values, j['enhance'], d.enhance),\n"
            "      outputQuality: pick(OutputQuality.values, j['output_quality'], d.outputQuality),\n"
            "      aiEnhance: j['ai_enhance'] as bool? ?? d.aiEnhance,\n",
        ),
        (
            "  /// Pictures, GIFs and videos the user added over the edit.\n  final List<UserMedia> userMedia;\n",
            "  /// Pictures, GIFs and videos the user added over the edit.\n  final List<UserMedia> userMedia;\n\n"
            "  /// On-phone enhancement of the clips' pictures.\n  final EnhanceLevel enhance;\n\n"
            "  /// Export size (capped by what the phone's encoder can do).\n  final OutputQuality outputQuality;\n\n"
            "  /// Use the AI-sharpened pictures of clips that have one (false shows the originals).\n"
            "  final bool aiEnhance;\n",
        ),
        (
            "    double? voiceVolume,\n    List<UserMedia>? userMedia,\n  }) => EditSettings(\n",
            "    double? voiceVolume,\n    List<UserMedia>? userMedia,\n    EnhanceLevel? enhance,\n"
            "    OutputQuality? outputQuality,\n    bool? aiEnhance,\n  }) => EditSettings(\n"
            "    enhance: enhance ?? this.enhance,\n"
            "    outputQuality: outputQuality ?? this.outputQuality,\n"
            "    aiEnhance: aiEnhance ?? this.aiEnhance,\n",
        ),
        (
            "    'user_media': [for (final m in userMedia) m.toJson()],\n",
            "    'user_media': [for (final m in userMedia) m.toJson()],\n"
            "    'enhance': enhance.name,\n"
            "    'output_quality': outputQuality.name,\n"
            "    'ai_enhance': aiEnhance,\n",
        ),
    ],
)

patch(
    "features/editor/render_plan.dart",
    [
        (
            "    this.stats,\n    this.isImage = false,\n  });\n\n  final String id;\n  final String uri;\n",
            "    this.stats,\n    this.isImage = false,\n    this.videoUri,\n    this.videoOffsetS = 0,\n  });\n\n"
            "  final String id;\n  final String uri;\n\n"
            "  /// The AI-sharpened picture of this clip (video only; the sound stays [uri]'s). It starts at\n"
            "  /// [videoOffsetS] in the clip.\n"
            "  final String? videoUri;\n"
            "  final double videoOffsetS;\n",
        ),
        (
            "    this.voiceVolume = 1.0,\n  });\n\n  final int width;",
            "    this.voiceVolume = 1.0,\n    this.enhance = 'off',\n  });\n\n"
            "  /// On-phone enhancement: off | natural | strong.\n  final String enhance;\n\n  final int width;",
        ),
        (
            "          if (c.isImage) 'is_image': true,\n",
            "          if (c.isImage) 'is_image': true,\n"
            "          if (c.videoUri != null) 'video': {'uri': c.videoUri, 'offset_s': _r(c.videoOffsetS)},\n",
        ),
        (
            "    'light': light ? {'preset': st.lightPreset, 'strength': st.lightStrength} : null,\n",
            "    'light': light ? {'preset': st.lightPreset, 'strength': st.lightStrength} : null,\n"
            "    'enhance': st.enhance == 'off' ? null : {'level': st.enhance},\n",
        ),
    ],
)
