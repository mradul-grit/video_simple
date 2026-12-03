"""Preview subtitles drawn from SubtitleLook (mirrors SubtitleOverlay.kt)."""
from pathlib import Path

p = Path(__file__).resolve().parents[1] / "mobile/lib/features/edit/subtitle_overlay.dart"
s = p.read_text(encoding="utf-8").replace("\r\n", "\n")


def sub(old, new):
    global s
    if new in s:
        return
    if old not in s:
        raise SystemExit(f"missing: {old[:70]!r}")
    s = s.replace(old, new, 1)


sub("import 'edit_settings.dart';\n", "import 'edit_settings.dart';\nimport 'subtitle_look.dart';\n")
sub(
    "class TimedChunk {\n  const TimedChunk(this.start, this.end, this.text, this.words, {this.hook = false});\n",
    "class TimedChunk {\n  const TimedChunk(\n    this.start,\n    this.end,\n    this.text,\n    this.words, {\n    this.hook = false,\n"
    "    this.keys = const [],\n    this.emoji,\n    this.speaker,\n    this.speakerColor,\n    this.second,\n  });\n\n"
    "  /// Indexes of key words (Keyword Highlight), an emoji for the line, the speaker's name and\n"
    "  /// colour, and the translated second line, when the style uses them.\n"
    "  final List<int> keys;\n  final String? emoji;\n  final String? speaker;\n  final int? speakerColor;\n  final String? second;\n",
)
sub(
    "        words,\n        hook: p['hook'] == true,\n      ),\n",
    "        words,\n        hook: p['hook'] == true,\n"
    "        keys: [for (final k in (p['keys'] as List? ?? const [])) (k as num).toInt()],\n"
    "        emoji: p['emoji'] as String?,\n        speaker: p['speaker'] as String?,\n"
    "        speakerColor: (p['speaker_color'] as num?)?.toInt(),\n        second: p['second'] as String?,\n      ),\n",
)
sub(
    "        final fontSize = 76 * k * place.scale;\n",
    "        final look = resolveLook(settings);\n        final fontSize = 76 * k * place.scale * look.sizeScale;\n",
)
sub(
    "                      child: _Chunk(\n                        chunk: chunk,\n                        positionS: widget.positionS,\n"
    "                        style: settings.subtitleStyle,\n                        fontSize: fontSize,\n                      ),\n",
    "                      child: SubtitleLine(chunk: chunk, positionS: widget.positionS, look: look, fontSize: fontSize),\n",
)
i = s.find("class _Chunk extends StatelessWidget {")
if i >= 0:
    s = s[:i] + (Path(__file__).with_name("sub_line.dart.txt").read_text(encoding="utf-8"))
p.write_text(s, encoding="utf-8")
print("ok")
