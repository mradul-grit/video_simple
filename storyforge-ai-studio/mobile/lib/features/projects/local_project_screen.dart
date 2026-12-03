import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/db/app_database.dart';
import '../../core/db/db_providers.dart';
import '../../shared/widgets.dart';
import 'clip_importer.dart';
import 'clip_list.dart';

/// A local project: its clips in joining order. Reorder, add or remove clips here.
class LocalProjectScreen extends ConsumerWidget {
  const LocalProjectScreen({super.key, required this.projectId});

  final String projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final project = ref.watch(localProjectProvider(projectId));
    final clips = ref.watch(localClipsProvider(projectId));
    final repo = ref.read(localProjectsRepoProvider);
    final t = Theme.of(context).textTheme;

    Future<void> addVideos(List<ClipRow> current) async {
      final room = maxClipsPerProject - current.length;
      if (room <= 0) {
        showSnack(context, 'A project holds up to $maxClipsPerProject clips.');
        return;
      }
      try {
        final picked = await ref.read(clipPickerProvider)();
        if (picked.isEmpty) return;
        final result = await ref
            .read(clipImporterProvider)
            .import(projectId: projectId, picked: picked, existingUris: {for (final c in current) c.uri}, room: room);
        if (result.clips.isNotEmpty) await repo.addClips(projectId, result.clips);
        if (context.mounted) {
          final notes = [
            if (result.failed.isNotEmpty) "Couldn't read: ${result.failed.join(', ')}.",
            if (result.skippedDuplicates > 0) '${result.skippedDuplicates} already in this project.',
            if (result.overLimit > 0) '${result.overLimit} left out (limit $maxClipsPerProject).',
          ];
          if (notes.isNotEmpty) showSnack(context, notes.join(' '));
        }
      } catch (e) {
        if (context.mounted) showSnack(context, "Couldn't add them. $e");
      }
    }

    Future<void> delete() async {
      final ok = await showDialog<bool>(
        context: context,
        builder:
            (c) => AlertDialog(
              title: const Text('Delete this project?'),
              content: const Text(
                'The project and its edits are removed from this phone. Your original videos are not touched.',
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
              ],
            ),
      );
      if (ok != true) return;
      await repo.delete(projectId);
      await ref.read(clipImporterProvider).deleteProjectFiles(projectId);
      // Back past the editor to the project list.
      if (context.mounted) context.go('/');
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(project.value?.title ?? 'Project', maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) => v == 'delete' ? delete() : null,
            itemBuilder: (_) => const [PopupMenuItem(value: 'delete', child: Text('Delete project'))],
          ),
        ],
      ),
      body: SafeArea(
        child: switch (clips) {
          AsyncError(:final error) when !clips.isLoading => ErrorView(
            error: error,
            onRetry: () => ref.invalidate(localClipsProvider(projectId)),
          ),
          AsyncData(:final value) => ListView(
            padding: const EdgeInsets.all(SfSpace.lg),
            children: [
              SectionHeader(
                'Videos and photos, in order',
                trailing: Text(formatClipDuration(value.fold<int>(0, (a, c) => a + c.durationMs)), style: t.bodyMedium),
              ),
              if (value.isEmpty)
                const MessageView(
                  icon: Icons.video_library_outlined,
                  title: 'No clips',
                  message: 'Add videos or photos from your gallery.',
                )
              else
                ClipList(
                  clips: [
                    for (final c in value)
                      ClipItem(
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
                      ),
                  ],
                  onReorder: (ids) => repo.reorder(projectId, ids),
                  onRemove: value.length > 1 ? (id) => repo.removeClip(projectId, id) : null,
                  onPhotoDuration: (id, ms) => repo.setPhotoDuration(projectId, id, ms),
                ),
              const SizedBox(height: SfSpace.sm),
              OutlinedButton.icon(
                onPressed: () => addVideos(value),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add videos or photos'),
              ),
              const SizedBox(height: SfSpace.lg),
              const SizedBox(height: SfSpace.sm),
              Text(
                'Drag to change the order. Everything is joined in this order, and changes update the editor straight away.',
                style: t.bodySmall,
              ),
            ],
          ),
          _ => const LoadingView(label: 'Loading clips'),
        },
      ),
    );
  }
}
