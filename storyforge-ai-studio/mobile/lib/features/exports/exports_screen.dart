import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../app/theme.dart';
import '../../core/db/app_database.dart';
import '../../shared/widgets.dart';
import '../projects/clip_list.dart';
import 'local_exports.dart';

/// Videos exported on this phone.
class ExportsScreen extends ConsumerWidget {
  const ExportsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exports = ref.watch(localExportsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Exports')),
      body: SafeArea(
        child: switch (exports) {
          AsyncError(:final error) when !exports.isLoading => ErrorView(
            error: error,
            onRetry: () => ref.invalidate(localExportsProvider),
          ),
          AsyncData(:final value) when value.isEmpty => const MessageView(
            icon: Icons.movie_filter_outlined,
            title: 'No exports yet',
            message: 'Open a project and tap \u201cPreview and export\u201d.',
          ),
          AsyncData(:final value) => ListView.separated(
            padding: const EdgeInsets.all(SfSpace.lg),
            itemCount: value.length,
            separatorBuilder: (_, _) => const SizedBox(height: SfSpace.sm),
            itemBuilder: (context, i) => _ExportTile(export: value[i]),
          ),
          _ => const LoadingView(label: 'Loading exports'),
        },
      ),
    );
  }
}

String formatSize(int bytes) =>
    bytes >= 1 << 20 ? '${(bytes / (1 << 20)).toStringAsFixed(1)} MB' : '${(bytes / 1024).round()} KB';

class _ExportTile extends ConsumerWidget {
  const _ExportTile({required this.export});

  final ExportRow export;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final e = export;
    final d = e.createdAt;
    final missing = !File(e.path).existsSync();
    final thumb = e.thumbnailPath == null ? null : File(e.thumbnailPath!);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(SfSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(SfRadius.sm),
              onTap:
                  missing
                      ? null
                      : () => Navigator.of(
                        context,
                        rootNavigator: true,
                      ).push(MaterialPageRoute<void>(builder: (_) => ExportPlayerScreen(export: e))),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(SfRadius.sm),
                    child: SizedBox(
                      width: 44,
                      height: 78,
                      child:
                          thumb != null && thumb.existsSync()
                              ? Image.file(thumb, fit: BoxFit.cover, cacheWidth: 132)
                              : const ColoredBox(
                                color: SfColors.surfaceRaised,
                                child: Icon(Icons.play_arrow_rounded, color: SfColors.textSecondary),
                              ),
                    ),
                  ),
                  const SizedBox(width: SfSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(e.title, style: t.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 2),
                        Text(
                          missing
                              ? 'File removed from this phone'
                              : '${formatClipDuration(e.durationMs)} \u00b7 ${formatSize(e.sizeBytes)} \u00b7 '
                                  '${d.day}/${d.month} ${d.hour}:${d.minute.toString().padLeft(2, '0')}',
                          style: t.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (_) => ref.read(localExportsRepoProvider).delete(e),
                    itemBuilder: (_) => const [PopupMenuItem(value: 'delete', child: Text('Remove from app'))],
                  ),
                ],
              ),
            ),
            if (!missing) ...[const SizedBox(height: SfSpace.sm), ExportActions(export: e)],
          ],
        ),
      ),
    );
  }
}

/// Plays an export from local storage.
class ExportPlayerScreen extends StatefulWidget {
  const ExportPlayerScreen({super.key, required this.export});

  final ExportRow export;

  @override
  State<ExportPlayerScreen> createState() => _ExportPlayerScreenState();
}

class _ExportPlayerScreenState extends State<ExportPlayerScreen> {
  late final VideoPlayerController _c = VideoPlayerController.file(File(widget.export.path));
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(
      _c
          .initialize()
          .then((_) {
            if (mounted) setState(() {});
            return _c.play();
          })
          .catchError((Object e) {
            if (mounted) setState(() => _error = e);
          }),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, title: Text(widget.export.title)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child:
                    _error != null
                        ? ErrorView(error: _error!)
                        : !_c.value.isInitialized
                        ? const LoadingView(label: 'Loading export')
                        : GestureDetector(
                          onTap: () => setState(() => _c.value.isPlaying ? _c.pause() : _c.play()),
                          child: AspectRatio(aspectRatio: _c.value.aspectRatio, child: VideoPlayer(_c)),
                        ),
              ),
            ),
            Padding(padding: const EdgeInsets.all(SfSpace.md), child: ExportActions(export: widget.export)),
          ],
        ),
      ),
    );
  }
}
