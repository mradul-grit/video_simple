"""EditSettings: 15 more subtitle styles, colour overrides, speaker names, second language."""
from pathlib import Path

p = Path(__file__).resolve().parents[1] / "mobile/lib/features/edit/edit_settings.dart"
s = p.read_text(encoding="utf-8").replace("\r\n", "\n")


def sub(old: str, new: str) -> None:
    global s
    if new in s:
        return
    if old not in s:
        raise SystemExit(f"missing: {old[:70]!r}")
    s = s.replace(old, new, 1)


sub(
    "enum SubtitleStyle {\n  boldWhite('Bold white'),\n  highlight('Yellow highlight'),\n  boxed('Boxed'),\n  minimal('Minimal');\n\n  const SubtitleStyle(this.label);\n  final String label;\n}\n",
    """/// Subtitle styles. The first four keep their names, so saved projects load unchanged; the
/// default stays [highlight]. How each looks: presetLook() in subtitle_look.dart.
enum SubtitleStyle {
  boldWhite('Bold white', 'White, no highlight'),
  highlight('Yellow highlight', 'The spoken word turns yellow'),
  boxed('Boxed', 'White on a dark box'),
  minimal('Minimal', 'Light and quiet'),
  hormozi('Hormozi', 'Heavy caps, 3 words, green pop'),
  minimalClean('Minimal Clean', 'Small text on a soft bar'),
  karaoke('Karaoke Word-by-Word', 'Fills in as you speak'),
  mrBeast('MrBeast', 'Big outlined caps, 2 words'),
  cinematic('Cinematic', 'Thin spaced caps'),
  kinetic('Kinetic Typography', 'One big word at a time'),
  keywordHighlight('Keyword Highlight', 'Key words stay coloured'),
  bubbleBox('Bubble Box', 'Dark text in a white bubble'),
  typewriter('Typewriter', 'Letters type out'),
  speakerBased('Speaker-Based', 'A colour and name per speaker'),
  bounce('Bounce Captions', 'Words bounce in'),
  emoji('Emoji-Enhanced', 'An emoji for key words'),
  gradient('Gradient', 'Warm colour fade'),
  threeD('3D Captions', 'Extruded 3D letters'),
  bilingual('Bilingual', 'A translated second line');

  const SubtitleStyle(this.label, this.hint);
  final String label;

  /// One line saying how it looks, shown under the name in the picker.
  final String hint;
}
""",
)
sub(
    "    this.aiEnhance = true,\n",
    "    this.aiEnhance = true,\n    this.subtitleTextColor,\n    this.subtitleHighlightColor,\n    this.subtitleBoxColor,\n"
    "    this.subtitleSpeakers = const {},\n    this.subtitleSecondLanguage,\n",
)
sub(
    "      aiEnhance: j['ai_enhance'] as bool? ?? d.aiEnhance,\n",
    "      aiEnhance: j['ai_enhance'] as bool? ?? d.aiEnhance,\n"
    "      subtitleTextColor: (j['subtitle_text_color'] as num?)?.toInt(),\n"
    "      subtitleHighlightColor: (j['subtitle_highlight_color'] as num?)?.toInt(),\n"
    "      subtitleBoxColor: (j['subtitle_box_color'] as num?)?.toInt(),\n"
    "      subtitleSpeakers: ((j['subtitle_speakers'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, v as String)),\n"
    "      subtitleSecondLanguage: j['subtitle_second_language'] as String?,\n",
)
sub(
    "  final bool aiEnhance;\n",
    "  final bool aiEnhance;\n\n"
    "  /// The user's subtitle colours (ARGB); null = the style's own colour.\n"
    "  final int? subtitleTextColor;\n  final int? subtitleHighlightColor;\n\n"
    "  /// Outline, box or 3D colour, whichever the style has.\n  final int? subtitleBoxColor;\n\n"
    "  /// Speaker name per clip id, for the Speaker-Based style.\n  final Map<String, String> subtitleSpeakers;\n\n"
    "  /// Language code of the translated second line (Bilingual style); null = not chosen.\n"
    "  final String? subtitleSecondLanguage;\n",
)
sub(
    "  EditSettings withDub(String? language) => EditSettings.fromJson({...toJson(), 'dub_language': language});\n",
    "  EditSettings withDub(String? language) => EditSettings.fromJson({...toJson(), 'dub_language': language});\n\n"
    "  /// Sets or clears (null) the subtitle colours; [reset] clears all three.\n"
    "  EditSettings withSubtitleColors({int? text, int? highlight, int? box, bool reset = false}) => EditSettings.fromJson({\n"
    "    ...toJson(),\n"
    "    'subtitle_text_color': reset ? null : (text ?? subtitleTextColor),\n"
    "    'subtitle_highlight_color': reset ? null : (highlight ?? subtitleHighlightColor),\n"
    "    'subtitle_box_color': reset ? null : (box ?? subtitleBoxColor),\n"
    "  });\n\n"
    "  /// [language] null removes the second line.\n"
    "  EditSettings withSecondLanguage(String? language) =>\n"
    "      EditSettings.fromJson({...toJson(), 'subtitle_second_language': language});\n",
)
sub("    bool? aiEnhance,\n", "    bool? aiEnhance,\n    Map<String, String>? subtitleSpeakers,\n")
sub(
    "    aiEnhance: aiEnhance ?? this.aiEnhance,\n",
    "    aiEnhance: aiEnhance ?? this.aiEnhance,\n"
    "    subtitleTextColor: subtitleTextColor,\n    subtitleHighlightColor: subtitleHighlightColor,\n"
    "    subtitleBoxColor: subtitleBoxColor,\n    subtitleSpeakers: subtitleSpeakers ?? this.subtitleSpeakers,\n"
    "    subtitleSecondLanguage: subtitleSecondLanguage,\n",
)
sub(
    "    'ai_enhance': aiEnhance,\n",
    "    'ai_enhance': aiEnhance,\n"
    "    'subtitle_text_color': subtitleTextColor,\n    'subtitle_highlight_color': subtitleHighlightColor,\n"
    "    'subtitle_box_color': subtitleBoxColor,\n    'subtitle_speakers': subtitleSpeakers,\n"
    "    'subtitle_second_language': subtitleSecondLanguage,\n",
)
p.write_text(s, encoding="utf-8")
print("ok")
