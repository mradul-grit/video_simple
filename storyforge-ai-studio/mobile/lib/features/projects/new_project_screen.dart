import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../app/theme.dart';
import '../../core/db/db_providers.dart';
import '../../core/db/local_projects.dart';
import '../../shared/widgets.dart';
import 'clip_importer.dart';
import 'clip_list.dart';
import 'output_format.dart';

/// Language hint passed to transcription. Accuracy claims need an evaluation set first.
const projectLanguages = <(String, String, String?)>[
  ('auto', 'Detect automatically', null),
  ('en-IN', 'English (India)', null),
  ('hi', 'Hindi', null),
  ('hi-en', 'Hinglish (Hindi + English)', 'Mixed-language accuracy has not been evaluated yet. Review the transcript.'),
];

String defaultTitle(DateTime now) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return 'Video ${now.day} ${months[now.month - 1]}';
}

class NewProjectScreen extends ConsumerStatefulWidget {
  const NewProjectScreen({super.key});

  @override
  ConsumerState<NewProjectScreen> createState() => _NewProjectScreenState();
}

class _NewProjectScreenState extends ConsumerState<NewProjectScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController(text: defaultTitle(DateTime.now()));
  final _projectId = const Uuid().v4();
  final _clips = <ClipDraft>[];
  String _language = 'auto';
  String _preset = 'reels';
  bool _busy = false;
  String? _importing;
  bool _created = false;

  // Kept from initState: `ref` must not be used in dispose.
  late final ClipImporter _importer = ref.read(clipImporterProvider);

  @override
  void initState() {
    super.initState();
    _importer; // resolve now, while the element is mounted
  }

  @override
  void dispose() {
    _title.dispose();
    // Thumbnails made for a project that was never created are not needed.
    if (!_created) unawaited(_importer.deleteProjectFiles(_projectId).catchError((Object _) {}));
    super.dispose();
  }

  Future<void> _addVideos() async {
    final room = maxClipsPerProject - _clips.length;
    if (room <= 0) {
      showSnack(context, 'A project holds up to $maxClipsPerProject clips.');
      return;
    }
    try {
      final picked = await ref.read(clipPickerProvider)();
      if (picked.isEmpty || !mounted) return;
      final result = await ref
          .read(clipImporterProvider)
          .import(
            projectId: _projectId,
            picked: picked,
            existingUris: {for (final c in _clips) c.uri},
            room: room,
            onProgress: (done, total) {
              if (mounted) setState(() => _importing = done < total ? 'Reading ${done + 1} of $total\u2026' : null);
            },
          );
      if (!mounted) return;
      setState(() {
        _importing = null;
        // Recording order first; the user can drag to change it.
        final merged = [..._clips, ...result.clips];
        _clips
          ..clear()
          ..addAll(_clips.isEmpty ? sortByRecordingTime(merged) : merged);
      });
      final notes = [
        if (result.failed.isNotEmpty) "Couldn't read: ${result.failed.join(', ')}.",
        if (result.skippedDuplicates > 0) '${result.skippedDuplicates} already added.',
        if (result.overLimit > 0) '${result.overLimit} left out (limit $maxClipsPerProject).',
      ];
      if (notes.isNotEmpty) showSnack(context, notes.join(' '));
    } catch (e) {
      if (mounted) {
        setState(() => _importing = null);
        showSnack(context, "Couldn't open the video picker. $e");
      }
    }
  }

  Future<void> _create() async {
    if (!_form.currentState!.validate()) return;
    if (_clips.isEmpty) {
      showSnack(context, 'Add at least one video or photo.');
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(localProjectsRepoProvider)
          .create(id: _projectId, title: _title.text.trim(), language: _language, preset: _preset, clips: _clips);
      _created = true;
      if (mounted) context.pushReplacement('/p/$_projectId');
    } catch (e) {
      if (mounted) showSnack(context, "Couldn't create the project. $e");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _reorder(List<String> ids) => setState(() {
    final byId = {for (final c in _clips) c.id: c};
    _clips
      ..clear()
      ..addAll([for (final id in ids) byId[id]!]);
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final note = projectLanguages.firstWhere((l) => l.$1 == _language).$3;
    final total = _clips.fold<int>(0, (a, c) => a + c.durationMs);
    return Scaffold(
      appBar: AppBar(title: const Text('New video')),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(SfSpace.lg),
            children: [
              SectionHeader(
                'Your clips',
                trailing: _clips.isEmpty ? null : Text(formatClipDuration(total), style: t.bodyMedium),
              ),
              if (_clips.isNotEmpty) ...[
                ClipList(
                  clips: [for (final c in _clips) _item(c)],
                  onReorder: _reorder,
                  onRemove: (id) => setState(() => _clips.removeWhere((c) => c.id == id)),
                  onPhotoDuration:
                      (id, ms) => setState(() {
                        final i = _clips.indexWhere((c) => c.id == id);
                        if (i >= 0) _clips[i] = _clips[i].withDuration(ms);
                      }),
                ),
                Text('Ordered by recording time. Drag to change the order.', style: t.bodySmall),
                const SizedBox(height: SfSpace.sm),
              ],
              OutlinedButton.icon(
                onPressed: _importing == null ? _addVideos : null,
                icon: const Icon(Icons.video_library_outlined),
                label: Text(_importing ?? (_clips.isEmpty ? 'Choose videos or photos' : 'Add more videos or photos')),
              ),
              const SectionHeader('Title'),
              TextFormField(
                controller: _title,
                maxLength: 500,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(counterText: ''),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Give your video a title' : null,
              ),
              const SectionHeader('Spoken language'),
              DropdownButtonFormField<String>(
                initialValue: _language,
                isExpanded: true,
                items: [
                  for (final l in projectLanguages)
                    DropdownMenuItem(value: l.$1, child: Text(l.$2, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _language = v!),
              ),
              if (note != null) ...[
                const SizedBox(height: SfSpace.sm),
                Row(
                  children: [
                    const Icon(Icons.info_outline_rounded, size: 18, color: SfColors.warning),
                    const SizedBox(width: SfSpace.sm),
                    Expanded(child: Text(note, style: t.bodyMedium)),
                  ],
                ),
              ],
              const SectionHeader('Made for'),
              Wrap(
                spacing: SfSpace.sm,
                runSpacing: SfSpace.sm,
                children: [
                  for (final p in outputPresets)
                    ChoiceChip(
                      label: Text(p.$2),
                      selected: _preset == p.$1,
                      onSelected: (_) => setState(() => _preset = p.$1),
                    ),
                ],
              ),
              const SizedBox(height: SfSpace.sm),
              Text(presetDescription(_preset), style: t.bodyMedium),
              const SizedBox(height: SfSpace.xl),
              PrimaryButton(label: 'Create project', onPressed: _importing == null ? _create : () {}, busy: _busy),
            ],
          ),
        ),
      ),
    );
  }
}

ClipItem _item(ClipDraft c) => ClipItem(
  id: c.id,
  name: c.displayName ?? (c.isImage ? 'Photo' : 'Video'),
  durationMs: c.durationMs,
  width: c.width,
  height: c.height,
  rotation: c.rotation,
  hasAudio: c.hasAudio,
  isHdr: c.isHdr,
  recordedAtMs: c.recordedAtMs,
  thumbnailPath: c.thumbnailPath,
  needsRepick: !c.accessPersisted && c.uri.startsWith('content://'),
  isImage: c.isImage,
);
