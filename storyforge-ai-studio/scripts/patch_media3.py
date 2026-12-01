"""Wire the UI: images sheet, music/volume sliders, editor, search provider, backend limit."""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
M = "mobile/lib/features/edit"


def rd(rel):
    return (ROOT / rel).read_text(encoding="utf-8").replace("\r\n", "\n")


def wr(rel, s):
    (ROOT / rel).write_text(s, encoding="utf-8", newline="\n")
    print("ok", rel)


def sub(rel, old, new):
    s = rd(rel)
    if new in s:
        print("already", rel)
        return
    if s.count(old) != 1:
        raise SystemExit(f"{rel}: {s.count(old)} matches for {old[:90]!r}")
    wr(rel, s.replace(old, new))


# ---------------------------------------------------------------- search: a bigger grid for browsing
IL = f"{M}/image_library.dart"
s = rd(IL)
if "imageBrowseProvider" not in s:
    s = s.replace("final imageSearchProvider = Provider<ImageSearch>((ref) {", "final _imageSearchRunner = Provider<Future<List<ImageCandidate>> Function(String, int)>((ref) {", 1)
    s = s.replace("  return (query) async {\n    final base = ref.read(apiBaseUrlProvider);", "  return (query, limit) async {\n    final base = ref.read(apiBaseUrlProvider);", 1)
    s = s.replace("queryParameters: {'q': query, 'limit': 3},", "queryParameters: {'q': query, 'limit': limit},", 1)
    marker = "final imageDownloadProvider"
    s = s.replace(
        marker,
        "/// Three pictures for an AI image moment.\nfinal imageSearchProvider = Provider<ImageSearch>((ref) {\n  final run = ref.watch(_imageSearchRunner);\n  return (query) => run(query, 3);\n});\n\n"
        "/// A grid of pictures to browse when the user adds one by hand.\nfinal imageBrowseProvider = Provider<ImageSearch>((ref) {\n  final run = ref.watch(_imageSearchRunner);\n  return (query) => run(query, 24);\n});\n\n" + marker,
        1,
    )
    wr(IL, s)

# backend: more results per search
sub("backend/app/api/v1/images.py", "limit: Annotated[int, Query(ge=1, le=10)] = 3,", "limit: Annotated[int, Query(ge=1, le=30)] = 3,")
sub("backend/app/services/image_search.py", '"page_size": 20}', '"page_size": 30}')

# ---------------------------------------------------------------- sheets: images always open; sliders in Music
SH = f"{M}/sheets.dart"
sub(SH, "import 'images_sheet.dart';\n", "import 'images_sheet.dart';\nimport 'media_options_sheet.dart' show AddedMediaSection;\n")
sub(SH, "  required void Function(EditItem item) onSeek,\n}) =>", "  required void Function(EditItem item) onSeek,\n  double Function()? positionS,\n  void Function(double outputSeconds)? onSeekTime,\n}) =>")
sub(
    SH,
    "          'images' when st.ofKind('image').isNotEmpty =>\n            ImagesSheet(st: st, ctl: ctl, scroll: scroll, onSeek: onSeek, projectId: projectId),",
    "          'images' => ImagesSheet(\n            st: st,\n            ctl: ctl,\n            scroll: scroll,\n            onSeek: onSeek,\n            projectId: projectId,\n            positionS: positionS ?? () => 0,\n            onSeekTime: onSeekTime,\n          ),",
)
s = rd(SH)
a = s.index("        if (name != null)\n          ListTile(\n            title: const Text('Music volume'),")
b = s.index("      ],\n    );\n  }\n}\n\nclass _ComingSheet")
s = (
    s[:a]
    + """        const Divider(),
        _VolumeTile(
          key: const Key('video-volume'),
          icon: Icons.videocam_outlined,
          title: 'Video sound',
          subtitle: 'The sound of your clips and your voice',
          value: s.voiceVolume,
          max: 2,
          onChanged: (v) => ctl.update((s) => s.copyWith(voiceVolume: v), coalesce: 'voiceVolume'),
        ),
        if (name != null)
          _VolumeTile(
            key: const Key('music-volume'),
            icon: Icons.music_note_outlined,
            title: 'Music volume',
            subtitle: 'Quieter while you talk',
            value: s.musicVolume.clamp(0.0, 1.0).toDouble(),
            max: 1,
            onChanged: (v) => ctl.update((s) => s.copyWith(musicVolume: v), coalesce: 'musicVolume'),
          ),
"""
    + s[b:]
)
s = s.replace(
    "class _ComingSheet",
    """/// A simple volume slider: 0% is silent, 100% is as recorded (the video sound goes up to 200%).
class _VolumeTile extends StatelessWidget {
  const _VolumeTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.max,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final double value;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.sm, SfSpace.lg, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: SfColors.textSecondary),
              const SizedBox(width: SfSpace.sm),
              Expanded(child: Text(title, style: t.bodyLarge)),
              Text('${(value * 100).round()}%', style: t.bodyLarge),
            ],
          ),
          Slider(value: value.clamp(0.0, max).toDouble(), max: max, onChanged: onChanged),
          Text(subtitle, style: t.bodySmall),
        ],
      ),
    );
  }
}

class _ComingSheet""",
    1,
)
wr(SH, s)
sub(SH, "          subtitle: name == null ? 'Quiet background music that dips while you talk' : name,", "          subtitle: name == null ? 'Background music that dips while you talk. Set the volumes below.' : name,")

# ---------------------------------------------------------------- images sheet: the add section
IS = f"{M}/images_sheet.dart"
sub(IS, "import 'image_library.dart';\n", "import 'image_library.dart';\nimport 'media_options_sheet.dart';\n")
sub(IS, "    required this.projectId,\n  });\n\n  final EditorState st;", "    required this.projectId,\n    this.positionS = _zero,\n    this.onSeekTime,\n  });\n\n  static double _zero() => 0;\n\n  /// The playhead (output seconds): added media appears there.\n  final double Function() positionS;\n  final void Function(double outputSeconds)? onSeekTime;\n  final EditorState st;")
sub(
    IS,
    "        for (final m in moments)\n          _MomentCard(",
    "        AddedMediaSection(projectId: widget.projectId, positionS: widget.positionS, onSeek: widget.onSeekTime),\n        if (moments.isEmpty)\n          Padding(\n            padding: const EdgeInsets.all(SfSpace.lg),\n            child: Text(\n              st.analysed\n                  ? 'The AI found no moment that needs a picture. Add your own above.'\n                  : 'Picture suggestions appear when the analysis is done.',\n              style: t.bodyMedium,\n            ),\n          ),\n        for (final m in moments)\n          _MomentCard(",
)

# ---------------------------------------------------------------- editor passes the playhead
ES = f"{M}/editor_v2_screen.dart"
sub(
    ES,
    "                onSeek: (item) => _seekToItem(ref.read(editorProvider(widget.projectId)), item),\n              ),",
    "                onSeek: (item) => _seekToItem(ref.read(editorProvider(widget.projectId)), item),\n                positionS: () => _position,\n                onSeekTime: _seek,\n              ),",
)
sub(ES, "      ('images', Icons.image_outlined, 'Images', s.images && st.ofKind('image').isNotEmpty),", "      ('images', Icons.image_outlined, 'Images', (s.images && st.ofKind('image').isNotEmpty) || s.userMedia.isNotEmpty),")
