"""Subtitles sheet: style dropdown with samples, live preview, colours, speaker names."""
from pathlib import Path

p = Path(__file__).resolve().parents[1] / "mobile/lib/features/edit/sheets.dart"
s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
old = """        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          child: Wrap(
            spacing: SfSpace.sm,
            runSpacing: SfSpace.sm,
            children: [
              for (final style in SubtitleStyle.values)
                ChoiceChip(
                  label: Text(style.label),
                  selected: s.subtitleStyle == style,
                  onSelected: (_) => ctl.update((s) => s.copyWith(subtitleStyle: style)),
                ),
            ],
          ),
        ),
"""
new = """        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          child: SubtitleStylePicker(
            value: s.subtitleStyle,
            onChanged: (v) => ctl.update((s) => s.copyWith(subtitleStyle: v)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.md, SfSpace.lg, SfSpace.sm),
          child: AnimatedStyleSample(look: resolveLook(s)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          child: SubtitleColorControls(settings: s, onChanged: (next) => ctl.update((_) => next)),
        ),
        if (presetLook(s.subtitleStyle).speaker) _SpeakerNames(st: st, ctl: ctl),
"""
if new not in s:
    if old not in s:
        raise SystemExit("picker block missing")
    s = s.replace(old, new, 1)
imp = "import 'images_sheet.dart';\n"
if "subtitle_style_picker.dart" not in s:
    s = s.replace(imp, imp + "import 'subtitle_look.dart';\nimport 'subtitle_style_picker.dart';\n", 1)
if "class _SpeakerNames" not in s:
    s = s.rstrip("\n") + '''

/// Speaker-Based style: who speaks in each clip. Each name gets its own colour.
class _SpeakerNames extends StatelessWidget {
  const _SpeakerNames({required this.st, required this.ctl});

  final EditorState st;
  final EditorController ctl;

  @override
  Widget build(BuildContext context) {
    final clips = [
      for (final c in st.clips)
        if (!c.isImage) c,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.sm, SfSpace.lg, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Who speaks in each clip', style: Theme.of(context).textTheme.titleSmall),
          for (final (i, c) in clips.indexed)
            Padding(
              padding: const EdgeInsets.only(top: SfSpace.sm),
              child: TextFormField(
                key: Key('speaker-${c.id}'),
                initialValue: st.settings.subtitleSpeakers[c.id] ?? '',
                maxLength: 24,
                decoration: InputDecoration(
                  labelText: c.displayName ?? 'Clip ${i + 1}',
                  hintText: 'Name, for example Priya',
                  border: const OutlineInputBorder(),
                  counterText: '',
                ),
                onChanged: (v) => ctl.update((s) {
                  final next = {...s.subtitleSpeakers};
                  if (v.trim().isEmpty) {
                    next.remove(c.id);
                  } else {
                    next[c.id] = v.trim();
                  }
                  return s.copyWith(subtitleSpeakers: next);
                }, coalesce: 'speaker-${c.id}'),
              ),
            ),
        ],
      ),
    );
  }
}
'''
p.write_text(s, encoding="utf-8")
print("ok")