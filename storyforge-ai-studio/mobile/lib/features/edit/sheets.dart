import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../dub/dub_api.dart';
import '../dub/dub_section.dart';
import '../enhance/ai_enhance_sheet.dart';
import '../enhance/enhance_models.dart';
import '../projects/clip_importer.dart';
import '../style/style_analyzer.dart'
    show
        kMaxDuckDepthDb,
        kMaxPunchInStrength,
        kMaxWordsPerChunk,
        kMinDuckDepthDb,
        kMinPunchInStrength,
        kMinWordsPerChunk;
import 'edit_controller.dart';
import 'edit_settings.dart';
import 'images_sheet.dart';
import 'subtitle_look.dart';
import 'subtitle_style_picker.dart';
import 'style_switches.dart';
import 'subtitle_translation.dart';
import 'suggestions.dart';

/// Opens the sheet for one editor category.
Future<void> showCategorySheet(
  BuildContext context, {
  required String projectId,
  required String category,
  required void Function(EditItem item) onSeek,
  double Function()? positionS,
  void Function(double outputSeconds)? onSeekTime,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder:
      (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.55,
        minChildSize: 0.3,
        maxChildSize: 0.92,
        builder:
            (context, scroll) => Consumer(
              builder: (context, ref, _) {
                final st = ref.watch(editorProvider(projectId));
                final ctl = ref.read(editorProvider(projectId).notifier);
                return switch (category) {
                  'cuts' => _CutsSheet(st: st, ctl: ctl, scroll: scroll, onSeek: onSeek),
                  'subtitles' => _SubtitlesSheet(st: st, ctl: ctl, scroll: scroll, onSeek: onSeek),
                  'voice' => _VoiceSheet(st: st, ctl: ctl, scroll: scroll, projectId: projectId),
                  'look' => _LookSheet(st: st, ctl: ctl, scroll: scroll, onSeekTime: onSeekTime),
                  'music' => _MusicSheet(st: st, ctl: ctl, scroll: scroll, projectId: projectId),
                  'captions' when st.ofKind('caption').isNotEmpty => _CaptionsSheet(
                    st: st,
                    ctl: ctl,
                    scroll: scroll,
                    onSeek: onSeek,
                  ),
                  'images' => ImagesSheet(
                    st: st,
                    ctl: ctl,
                    scroll: scroll,
                    onSeek: onSeek,
                    projectId: projectId,
                    positionS: positionS ?? () => 0,
                    onSeekTime: onSeekTime,
                  ),
                  _ => _ComingSheet(category: category, scroll: scroll),
                };
              },
            ),
      ),
);

String _t(double s) {
  final m = s ~/ 60, sec = (s % 60).floor();
  return '$m:${sec.toString().padLeft(2, '0')}';
}

class _Header extends StatelessWidget {
  const _Header({required this.title, required this.subtitle, this.value, this.onChanged});

  final String title;
  final String subtitle;
  final bool? value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(SfSpace.lg, 0, SfSpace.md, SfSpace.sm),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.titleLarge),
                const SizedBox(height: 2),
                Text(subtitle, style: t.bodyMedium),
              ],
            ),
          ),
          if (value != null) Switch(value: value!, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({
    required this.item,
    required this.on,
    required this.enabled,
    required this.onToggle,
    required this.onTap,
  });

  final EditItem item;
  final bool on;
  final bool enabled;
  final VoidCallback onToggle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final low = item.kind.startsWith('cut.') && item.confidence < 0.8;
    return ListTile(
      dense: true,
      onTap: onTap,
      leading: SizedBox(
        width: 44,
        child: Text(_t(item.start), style: t.bodySmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
      ),
      title: Text(item.label, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle:
          item.kind.startsWith('cut.')
              ? Text(
                '${item.length.toStringAsFixed(1)} s${low ? ' \u00b7 there is some sound here' : ''}',
                style: t.bodySmall,
              )
              : null,
      trailing: Switch(value: on, onChanged: enabled ? (_) => onToggle() : null),
    );
  }
}

// ---------------------------------------------------------------- Cuts

class _CutsSheet extends StatelessWidget {
  const _CutsSheet({required this.st, required this.ctl, required this.scroll, required this.onSeek});

  final EditorState st;
  final EditorController ctl;
  final ScrollController scroll;
  final void Function(EditItem) onSeek;

  @override
  Widget build(BuildContext context) {
    final s = st.settings;
    final cuts = st.items.where((i) => i.kind.startsWith('cut.')).toList()..sort((a, b) => a.start.compareTo(b.start));
    final onCount = cuts.where(st.isOn).length;
    return ListView(
      controller: scroll,
      children: [
        _Header(
          title: 'Cuts',
          subtitle:
              st.analysed
                  ? '$onCount cuts \u00b7 ${st.cutSeconds.toStringAsFixed(1)} s removed'
                  : 'Cuts appear when the analysis is done',
          value: s.cuts,
          onChanged: (v) => ctl.update((s) => s.copyWith(cuts: v)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          child: SegmentedButton<Pace>(
            segments: [for (final p in Pace.values) ButtonSegment(value: p, label: Text(p.label))],
            selected: {s.pace},
            onSelectionChanged: s.cuts ? (v) => ctl.update((s) => s.copyWith(pace: v.first)) : null,
          ),
        ),
        const SizedBox(height: SfSpace.sm),
        SwitchListTile(
          title: const Text('Silences and pauses'),
          value: s.cutSilence,
          onChanged: s.cuts ? (v) => ctl.update((s) => s.copyWith(cutSilence: v)) : null,
        ),
        SwitchListTile(
          title: const Text('Filler words (um, uh)'),
          value: s.cutFillers,
          onChanged: s.cuts ? (v) => ctl.update((s) => s.copyWith(cutFillers: v)) : null,
        ),
        if (st.ofKind('cut.retake').isNotEmpty)
          SwitchListTile(
            title: Text('Repeated takes (${st.ofKind('cut.retake').length})'),
            subtitle: const Text('Keeps your best take when you said something twice'),
            value: s.cutRetakes,
            onChanged: s.cuts ? (v) => ctl.update((s) => s.copyWith(cutRetakes: v)) : null,
          ),
        if (st.ofKind('cut.offtopic').isNotEmpty)
          SwitchListTile(
            title: Text('Off-topic asides (${st.ofKind('cut.offtopic').length})'),
            value: s.cutOfftopic,
            onChanged: s.cuts ? (v) => ctl.update((s) => s.copyWith(cutOfftopic: v)) : null,
          ),
        HookMoveSwitch(st: st, ctl: ctl),
        const Divider(),
        for (final c in cuts)
          _ItemTile(
            item: c,
            on: st.isOn(c),
            enabled: s.cuts,
            onToggle: () => ctl.toggleItem(c),
            onTap: () => onSeek(c),
          ),
        const SizedBox(height: SfSpace.lg),
      ],
    );
  }
}

// ---------------------------------------------------------------- Subtitles

class _SubtitlesSheet extends StatelessWidget {
  const _SubtitlesSheet({required this.st, required this.ctl, required this.scroll, required this.onSeek});

  final EditorState st;
  final EditorController ctl;
  final ScrollController scroll;
  final void Function(EditItem) onSeek;

  Future<void> _edit(BuildContext context, EditItem item) async {
    final c = TextEditingController(text: st.settings.subtitleEdits[item.id] ?? item.label);
    final text = await showDialog<String>(
      context: context,
      builder:
          (d) => AlertDialog(
            title: const Text('Edit subtitle'),
            content: TextField(controller: c, autofocus: true, maxLength: 60),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d, item.label), child: const Text('Reset')),
              TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Save')),
            ],
          ),
    );
    if (text == null) return;
    ctl.update((s) {
      final edits = {...s.subtitleEdits};
      if (text.isEmpty || text == item.label) {
        edits.remove(item.id);
      } else {
        edits[item.id] = text;
      }
      return s.copyWith(subtitleEdits: edits);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = st.settings;
    final chunks = st.ofKind('subtitle').toList();
    return ListView(
      controller: scroll,
      children: [
        _Header(
          title: 'Subtitles',
          subtitle:
              st.analysed
                  ? '${chunks.length} lines, word by word. Pause, then drag them on the video to move, pinch to resize.'
                  : 'Subtitles appear when the analysis is done',
          value: s.subtitles,
          onChanged: (v) => ctl.update((s) => s.copyWith(subtitles: v)),
        ),
        Padding(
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
        if (presetLook(s.subtitleStyle).bilingual) _SecondLanguage(st: st, ctl: ctl),
        ListTile(
          title: const Text('Size'),
          subtitle: Slider(
            value: s.subtitleScale,
            min: 0.6,
            max: 1.8,
            divisions: 12,
            onChanged: (v) => ctl.update((s) => s.copyWith(subtitleScale: v), coalesce: 'subtitleScale'),
          ),
        ),
        _LabelledSlider(
          key: const Key('subtitle-words'),
          title: 'Words at a time',
          valueLabel: '${s.subtitleWordsPerChunk}',
          value: s.subtitleWordsPerChunk.clamp(kMinWordsPerChunk, kMaxWordsPerChunk).toDouble(),
          min: kMinWordsPerChunk.toDouble(),
          max: kMaxWordsPerChunk.toDouble(),
          divisions: kMaxWordsPerChunk - kMinWordsPerChunk,
          onChanged: (v) => ctl.update((s) => s.copyWith(subtitleWordsPerChunk: v.round()), coalesce: 'subtitleWords'),
        ),
        if (s.appliedStyle?.onDimensions.contains('subtitle_look') ?? false)
          SwitchListTile(
            key: const Key('subtitle-uppercase'),
            title: const Text('Capital letters'),
            subtitle: const Text('Shows Latin letters in capitals'),
            value: s.subtitleUppercase,
            onChanged: (v) => ctl.update((s) => s.copyWith(subtitleUppercase: v), coalesce: 'subtitleUppercase'),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          child: SegmentedButton<double>(
            segments: const [
              ButtonSegment(value: 0.22, label: Text('Top')),
              ButtonSegment(value: 0.5, label: Text('Middle')),
              ButtonSegment(value: 0.72, label: Text('Bottom')),
            ],
            selected: {
              const [0.22, 0.5, 0.72].reduce((a, b) => (a - s.subtitleY).abs() < (b - s.subtitleY).abs() ? a : b),
            },
            // A preset position also re-centres subtitles that were dragged sideways.
            onSelectionChanged: (v) => ctl.update((s) => s.copyWith(subtitleY: v.first, subtitleX: 0.5)),
          ),
        ),
        const Divider(),
        for (final c in chunks)
          ListTile(
            dense: true,
            onTap: () => onSeek(c),
            leading: SizedBox(width: 44, child: Text(_t(c.start), style: Theme.of(context).textTheme.bodySmall)),
            title: Text(s.subtitleEdits[c.id] ?? c.label),
            trailing: IconButton(icon: const Icon(Icons.edit_outlined, size: 20), onPressed: () => _edit(context, c)),
          ),
        const SizedBox(height: SfSpace.lg),
      ],
    );
  }
}

// ---------------------------------------------------------------- Captions

class _CaptionsSheet extends StatelessWidget {
  const _CaptionsSheet({required this.st, required this.ctl, required this.scroll, required this.onSeek});

  final EditorState st;
  final EditorController ctl;
  final ScrollController scroll;
  final void Function(EditItem) onSeek;

  Future<void> _edit(BuildContext context, EditItem item) async {
    final c = TextEditingController(text: st.settings.subtitleEdits[item.id] ?? item.label);
    final text = await showDialog<String>(
      context: context,
      builder:
          (d) => AlertDialog(
            title: const Text('Edit caption'),
            content: TextField(controller: c, autofocus: true, maxLength: 48),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d, item.label), child: const Text('Reset')),
              TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Save')),
            ],
          ),
    );
    if (text == null) return;
    ctl.update((s) {
      final edits = {...s.subtitleEdits};
      if (text.isEmpty || text == item.label) {
        edits.remove(item.id);
      } else {
        edits[item.id] = text;
      }
      return s.copyWith(subtitleEdits: edits);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = st.settings;
    final caps = st.ofKind('caption').toList()..sort((a, b) => a.start.compareTo(b.start));
    final t = Theme.of(context).textTheme;
    return ListView(
      controller: scroll,
      children: [
        _Header(
          title: 'Captions',
          subtitle: '${caps.length} headlines for your main points',
          value: s.captions,
          onChanged: (v) => ctl.update((s) => s.copyWith(captions: v)),
        ),
        for (final c in caps)
          ListTile(
            dense: true,
            onTap: () => onSeek(c),
            leading: SizedBox(width: 44, child: Text(_t(c.start), style: t.bodySmall)),
            title: Text(s.subtitleEdits[c.id] ?? c.label),
            subtitle: c.payload['hook'] == true ? const Text('Opening hook') : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(icon: const Icon(Icons.edit_outlined, size: 20), onPressed: () => _edit(context, c)),
                Switch(value: st.isOn(c), onChanged: s.captions ? (_) => ctl.toggleItem(c) : null),
              ],
            ),
          ),
        const SizedBox(height: SfSpace.lg),
      ],
    );
  }
}

// ---------------------------------------------------------------- Voice

class _VoiceSheet extends StatelessWidget {
  const _VoiceSheet({required this.st, required this.ctl, required this.scroll, required this.projectId});

  final EditorState st;
  final EditorController ctl;
  final ScrollController scroll;
  final String projectId;

  @override
  Widget build(BuildContext context) {
    final s = st.settings;
    final ready = st.cleanVoice.length;
    final t = Theme.of(context).textTheme;
    return ListView(
      controller: scroll,
      children: [
        _Header(
          title: 'Voice clarity',
          subtitle:
              ready == st.clips.length
                  ? 'Background noise removed and level evened out'
                  : 'Clean voice ready for $ready of ${st.clips.length} clips',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          child: SegmentedButton<VoiceMode>(
            segments: [for (final v in VoiceMode.values) ButtonSegment(value: v, label: Text(v.label))],
            selected: {s.voice},
            onSelectionChanged: (v) => ctl.update((s) => s.copyWith(voice: v.first)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(SfSpace.lg),
          child: Text(switch (s.voice) {
            VoiceMode.off => 'Your recording as it is.',
            VoiceMode.clean => 'Removes hum and room noise, and sets a steady, loud-enough level for phones.',
            VoiceMode.studio => 'Clean, plus warmth, clarity and gentle compression, like a podcast voice.',
          }, style: t.bodyMedium),
        ),
        const Divider(),
        DubSection(projectId: projectId, st: st, ctl: ctl),
      ],
    );
  }
}

// ---------------------------------------------------------------- Look (light, zoom, framing)

class _LookSheet extends ConsumerWidget {
  const _LookSheet({required this.st, required this.ctl, required this.scroll, this.onSeekTime});

  final EditorState st;
  final EditorController ctl;
  final ScrollController scroll;
  final void Function(double outputSeconds)? onSeekTime;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = st.settings;
    final maxShort = maxShortSide(ref.watch(deviceProfileProvider).value);
    return ListView(
      controller: scroll,
      children: [
        const _Header(title: 'Look', subtitle: 'Picture, light, zoom and framing'),
        ListTile(
          title: const Text('Enhance picture'),
          subtitle: const Text('Less grain, more detail. Done on your phone, free, in the preview too.'),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          child: Wrap(
            spacing: SfSpace.sm,
            children: [
              for (final e in EnhanceLevel.values)
                ChoiceChip(
                  key: Key('enhance-${e.name}'),
                  label: Text(e.label),
                  selected: s.enhance == e,
                  onSelected: (_) => ctl.update((s) => s.copyWith(enhance: e)),
                ),
            ],
          ),
        ),
        AiEnhanceTile(projectId: ctl.projectId, st: st, ctl: ctl),
        ListTile(
          title: const Text('Export size'),
          subtitle: Text(
            maxShort < 2160
                ? 'This phone exports up to ${maxShort == 1440 ? '2K' : '1080p'}.'
                : 'Bigger files; worth it for clips that are sharp (or AI-sharpened).',
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          child: Wrap(
            spacing: SfSpace.sm,
            children: [
              for (final q in OutputQuality.values)
                ChoiceChip(
                  key: Key('quality-${q.name}'),
                  label: Text(q.label),
                  selected: s.outputQuality == q,
                  onSelected: q.shortSide > maxShort ? null : (_) => ctl.update((s) => s.copyWith(outputQuality: q)),
                ),
            ],
          ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SfSpace.lg),
          child: Wrap(
            spacing: SfSpace.sm,
            runSpacing: SfSpace.sm,
            children: [
              for (final l in [LightPreset.off, LightPreset.auto, LightPreset.ring, LightPreset.softLeft])
                ChoiceChip(
                  label: Text(l.label),
                  selected: s.light == l || (l == LightPreset.softLeft && s.light == LightPreset.softRight),
                  onSelected: (_) => ctl.update((s) => s.copyWith(light: l)),
                ),
            ],
          ),
        ),
        if (s.light != LightPreset.off)
          ListTile(
            title: const Text('Strength'),
            subtitle: Slider(
              value: s.lightStrength,
              onChanged: (v) => ctl.update((s) => s.copyWith(lightStrength: v), coalesce: 'lightStrength'),
            ),
          ),
        if (s.light == LightPreset.softLeft || s.light == LightPreset.softRight)
          SwitchListTile(
            title: const Text('Light from the right'),
            value: s.light == LightPreset.softRight,
            onChanged: (v) => ctl.update((s) => s.copyWith(light: v ? LightPreset.softRight : LightPreset.softLeft)),
          ),
        const Divider(),
        SwitchListTile(
          title: const Text('Auto zoom'),
          subtitle: const Text('A slight punch-in after each cut, so jump cuts look intended'),
          value: s.autoZoom,
          onChanged: (v) => ctl.update((s) => s.copyWith(autoZoom: v)),
        ),
        if (s.autoZoom)
          _LabelledSlider(
            key: const Key('punch-in-strength'),
            title: 'Zoom strength',
            valueLabel: '${s.punchInStrength.toStringAsFixed(2)}x',
            value: s.punchInStrength.clamp(kMinPunchInStrength, kMaxPunchInStrength).toDouble(),
            min: kMinPunchInStrength,
            max: kMaxPunchInStrength,
            divisions: 7,
            onChanged:
                (v) => ctl.update(
                  (s) => s.copyWith(punchInStrength: double.parse(v.toStringAsFixed(2))),
                  coalesce: 'punchInStrength',
                ),
          ),
        if (s.appliedStyle?.onDimensions.contains('colour_look') ?? false)
          _LabelledSlider(
            key: const Key('colour-adjust-strength'),
            title: 'Colour match strength',
            valueLabel: '${(s.colourAdjustStrength * 100).round()}%',
            value: s.colourAdjustStrength.clamp(0.0, 1.0).toDouble(),
            min: 0,
            max: 1,
            onChanged: (v) => ctl.update((s) => s.copyWith(colourAdjustStrength: v), coalesce: 'colourAdjustStrength'),
          ),
        if (s.appliedStyle?.structure.transitions.isNotEmpty ?? false)
          SwitchListTile(
            key: const Key('transitions-on'),
            title: const Text('Transitions between shots'),
            subtitle: const Text('Off gives hard cuts'),
            value: s.transitionsOn,
            onChanged: (v) => ctl.update((s) => s.copyWith(transitionsOn: v), coalesce: 'transitionsOn'),
          ),
        TransitionControls(st: st, ctl: ctl, onSeekTime: onSeekTime),
        SwitchListTile(
          title: const Text('Fill the frame'),
          subtitle: const Text('Crop landscape clips to vertical around you'),
          value: s.reframe,
          onChanged: (v) => ctl.update((s) => s.copyWith(reframe: v)),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- Music

/// Lets the user choose a music track from the phone, copies it into the project and switches
/// music on. Used by the music sheet and the style summary.
Future<void> pickMusicTrack(WidgetRef ref, EditorController ctl, String projectId) async {
  final picked = await FilePicker.pickFile(type: FileType.audio);
  final path = picked?.path;
  if (path == null) return;
  final dir = Directory('${(await ref.read(projectsDirProvider)()).path}/$projectId/music')
    ..createSync(recursive: true);
  final name = path.split(RegExp(r'[\\/]')).last;
  final copy = await File(path).copy('${dir.path}/$name');
  ctl.update((s) => s.copyWith(musicTrack: copy.path, music: true));
}

class _MusicSheet extends ConsumerWidget {
  const _MusicSheet({required this.st, required this.ctl, required this.scroll, required this.projectId});

  final EditorState st;
  final EditorController ctl;
  final ScrollController scroll;
  final String projectId;

  Future<void> _pick(WidgetRef ref) => pickMusicTrack(ref, ctl, projectId);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = st.settings;
    final name = s.musicTrack?.split(RegExp(r'[\\/]')).last;
    return ListView(
      controller: scroll,
      children: [
        _Header(
          title: 'Music',
          subtitle: name ?? 'Background music that dips while you talk. Set the volumes below.',
          value: name == null ? null : s.music,
          onChanged: (v) => ctl.update((s) => s.copyWith(music: v)),
        ),
        ListTile(
          leading: const Icon(Icons.library_music_outlined),
          title: Text(name == null ? 'Choose a track from this phone' : 'Choose another track'),
          subtitle: const Text('Use music you have the rights to publish'),
          onTap: () => _pick(ref),
        ),
        const Divider(),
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
        if (name != null)
          _LabelledSlider(
            key: const Key('music-duck-depth'),
            title: 'Dip under speech',
            valueLabel: '${s.musicDuckDepthDb.round()} dB',
            value: s.musicDuckDepthDb.clamp(kMinDuckDepthDb, kMaxDuckDepthDb).toDouble(),
            min: kMinDuckDepthDb,
            max: kMaxDuckDepthDb,
            divisions: (kMaxDuckDepthDb - kMinDuckDepthDb).round(),
            onChanged:
                (v) => ctl.update((s) => s.copyWith(musicDuckDepthDb: v.roundToDouble()), coalesce: 'musicDuckDepth'),
          ),
      ],
    );
  }
}

/// A simple volume slider: 0% is silent, 100% is as recorded (the video sound goes up to 200%).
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

/// A titled slider with its value shown on the right, for the settings a reference style changes.
class _LabelledSlider extends StatelessWidget {
  const _LabelledSlider({
    super.key,
    required this.title,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
  });

  final String title;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.sm, SfSpace.lg, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [Expanded(child: Text(title, style: t.bodyLarge)), Text(valueLabel, style: t.bodyLarge)]),
          Slider(value: value, min: min, max: max, divisions: divisions, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _ComingSheet extends StatelessWidget {
  const _ComingSheet({required this.category, required this.scroll});

  final String category;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final (title, text) = switch (category) {
      'captions' => (
        'Captions',
        'Short headlines for each main point and an opening hook, written from what you say. '
            'They need the AI writing service, which is not switched on for this server yet.',
      ),
      _ => (
        'Images',
        'Pictures at the moments where they help, full screen with a slow zoom or as a card above you. '
            'The AI suggests the moments once your clips are analysed; they appear here then.',
      ),
    };
    return ListView(
      controller: scroll,
      children: [
        _Header(title: title, subtitle: 'Not available yet'),
        Padding(padding: const EdgeInsets.all(SfSpace.lg), child: Text(text)),
      ],
    );
  }
}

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
                onChanged:
                    (v) => ctl.update((s) {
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

/// Bilingual style: the language of the translated second line, and how the translation is going.
class _SecondLanguage extends ConsumerWidget {
  const _SecondLanguage({required this.st, required this.ctl});

  final EditorState st;
  final EditorController ctl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lang = st.settings.subtitleSecondLanguage;
    final tr = ref.watch(subtitleTranslationProvider(ctl.projectId));
    final error = lang == null ? null : tr.errors[lang];
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(SfSpace.lg, SfSpace.md, SfSpace.lg, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButtonFormField<String>(
            key: const Key('subtitle-second-language'),
            initialValue: lang,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Second line language', border: OutlineInputBorder()),
            hint: const Text('Pick a language'),
            items: [for (final (code, name) in dubLanguages) DropdownMenuItem(value: code, child: Text(name))],
            onChanged: (v) => ctl.update((s) => s.withSecondLanguage(v)),
          ),
          const SizedBox(height: SfSpace.sm),
          if (lang == null)
            Text('The subtitles get a translated line under them.', style: t.bodySmall)
          else if (tr.loading.contains(lang)) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: SfSpace.xs),
            Text('Translating into ${dubLanguageName(lang)}...', style: t.bodySmall),
          ] else if (error != null)
            Row(
              children: [
                Expanded(child: Text(error, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error))),
                TextButton(onPressed: ctl.retrySecondLines, child: const Text('Try again')),
              ],
            )
          else
            Text('Translated once with AI, then kept with this project.', style: t.bodySmall),
        ],
      ),
    );
  }
}
