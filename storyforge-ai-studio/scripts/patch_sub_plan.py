"""Subtitle look in the render plan, and per-line extras (key words, emoji, speaker, second line)."""
from pathlib import Path

lib = Path(__file__).resolve().parents[1] / "mobile/lib"


def patch(rel, pairs):
    p = lib / rel
    s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
    for old, new in pairs:
        if new in s:
            continue
        if old not in s:
            raise SystemExit(f"{rel}: missing {old[:70]!r}")
        s = s.replace(old, new, 1)
    p.write_text(s, encoding="utf-8")
    print("ok", rel)


patch(
    "features/editor/render_plan.dart",
    [
        ("    this.enhance = 'off',\n", "    this.enhance = 'off',\n    this.subtitleLook,\n"),
        (
            "  final String enhance;\n",
            "  final String enhance;\n\n"
            "  /// How subtitles are drawn (SubtitleLook.toJson); null = by style name only (older plans).\n"
            "  final Map<String, Object?>? subtitleLook;\n",
        ),
        (
            "    'enhance': st.enhance == 'off' ? null : {'level': st.enhance},\n",
            "    'enhance': st.enhance == 'off' ? null : {'level': st.enhance},\n"
            "    'subtitle_look': st.subtitleLook,\n",
        ),
    ],
)

patch(
    "features/edit/edit_controller.dart",
    [
        ("import 'edit_settings.dart';\n", "import 'edit_settings.dart';\nimport 'subtitle_extras.dart';\nimport 'subtitle_look.dart';\n"),
        (
            "    final subtitleStyle = {'style': s.subtitleStyle.name, 'x': s.subtitleX, 'y': s.subtitleY, 'scale': s.subtitleScale};\n",
            "    final subtitleStyle = {'style': s.subtitleStyle.name, 'x': s.subtitleX, 'y': s.subtitleY, 'scale': s.subtitleScale};\n"
            "    final look = resolveLook(s);\n"
            "    // Speakers get colours in the order their names first appear in the clip list.\n"
            "    final speakerColor = <String, int>{};\n"
            "    for (final c in _clips) {\n"
            "      final n = s.subtitleSpeakers[c.id]?.trim();\n"
            "      if (n != null && n.isNotEmpty) {\n"
            "        speakerColor.putIfAbsent(n, () => speakerPalette[speakerColor.length % speakerPalette.length]);\n"
            "      }\n"
            "    }\n",
        ),
        (
            "            'subtitle' => {...i.payload, 'text': s.subtitleEdits[i.id] ?? i.payload['text'], ...subtitleStyle},\n",
            "            'subtitle' => _subtitlePayload(i, s, look, subtitleStyle, speakerColor),\n",
        ),
        ("        enhance: s.enhance.name,\n", "        enhance: s.enhance.name,\n        subtitleLook: look.toJson(),\n"),
        (
            "  // ---- Changes ----\n",
            "  /// Translated second lines by subtitle id (Bilingual style), for the chosen language.\n"
            "  Map<String, String> _second = const {};\n\n"
            "  /// One subtitle line for the plan: its text and place, plus what the style needs.\n"
            "  Map<String, Object?> _subtitlePayload(\n"
            "    EditItem i,\n"
            "    EditSettings s,\n"
            "    SubtitleLook look,\n"
            "    Map<String, Object?> place,\n"
            "    Map<String, int> speakerColor,\n"
            "  ) {\n"
            "    final text = (s.subtitleEdits[i.id] ?? i.payload['text'] ?? '') as String;\n"
            "    final words = text.split(RegExp(r'\\s+')).where((w) => w.isNotEmpty).toList();\n"
            "    final speaker = look.speaker ? s.subtitleSpeakers[i.clipId]?.trim() : null;\n"
            "    final emoji = look.emoji ? emojiFor(words) : null;\n"
            "    final second = look.bilingual ? _second[i.id] : null;\n"
            "    return {\n"
            "      ...i.payload,\n"
            "      'text': text,\n"
            "      ...place,\n"
            "      if (look.highlightMode == SubtitleHighlight.keywords) 'keys': keywordIndices(words),\n"
            "      'emoji': ?emoji,\n"
            "      if (speaker != null && speaker.isNotEmpty) 'speaker': speaker,\n"
            "      if (speaker != null && speakerColor[speaker] != null) 'speaker_color': speakerColor[speaker],\n"
            "      'second': ?second,\n"
            "    };\n"
            "  }\n\n"
            "  // ---- Changes ----\n",
        ),
    ],
)
