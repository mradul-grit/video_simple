import 'dart:io';

import 'package:drift/drift.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/config.dart';
import '../../core/db/app_database.dart';
import '../../core/db/db_providers.dart';
import '../../shared/widgets.dart';
import '../projects/clip_importer.dart';

/// Instagram's "Sharing to Reels" only takes 3-60 s videos.
const reelsMinMs = 3000;
const reelsMaxMs = 60000;

class LocalExportsRepo {
  LocalExportsRepo(this.db);

  final AppDatabase db;

  Stream<List<ExportRow>> watchAll() =>
      (db.select(db.exports)..orderBy([(e) => OrderingTerm.desc(e.createdAt)])).watch();

  Future<ExportRow?> byId(String id) => (db.select(db.exports)..where((e) => e.id.equals(id))).getSingleOrNull();

  Future<ExportRow> add({
    required String? projectId,
    required String title,
    required String path,
    required int durationMs,
    required int width,
    required int height,
    String? thumbnailPath,
  }) async {
    final id = const Uuid().v4();
    await db
        .into(db.exports)
        .insert(
          ExportsCompanion.insert(
            id: id,
            projectId: Value(projectId),
            title: title,
            path: path,
            durationMs: durationMs,
            sizeBytes: await File(path).length(),
            width: width,
            height: height,
            thumbnailPath: Value(thumbnailPath),
            createdAt: DateTime.now(),
          ),
        );
    return (await byId(id))!;
  }

  Future<void> setGalleryUri(String id, String uri) =>
      (db.update(db.exports)..where((e) => e.id.equals(id))).write(ExportsCompanion(galleryUri: Value(uri)));

  /// Removes the app's copy. A copy already saved to the gallery stays there.
  Future<void> delete(ExportRow e) async {
    await (db.delete(db.exports)..where((x) => x.id.equals(e.id))).go();
    for (final p in [e.path, e.thumbnailPath]) {
      if (p != null && File(p).existsSync()) await File(p).delete();
    }
  }
}

final localExportsRepoProvider = Provider<LocalExportsRepo>((ref) => LocalExportsRepo(ref.watch(databaseProvider)));

final localExportsProvider = StreamProvider.autoDispose<List<ExportRow>>(
  (ref) => ref.watch(localExportsRepoProvider).watchAll(),
);

final canShareToReelsProvider = FutureProvider<bool>((ref) async {
  if (AppConfig.metaAppId.isEmpty) return false;
  try {
    return await ref.watch(mediaEngineProvider).canShareToReels();
  } catch (_) {
    return false;
  }
});

String _safeName(String title) {
  final cleaned = title.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim().replaceAll(RegExp(r'\s+'), '_');
  return cleaned.isEmpty ? 'StoryForge' : cleaned;
}

/// Saves the export to the gallery once and returns its gallery URI.
Future<String> ensureInGallery(WidgetRef ref, ExportRow e) async {
  if (e.galleryUri != null) return e.galleryUri!;
  final stamp = e.createdAt.millisecondsSinceEpoch ~/ 1000;
  final uri = await ref.read(mediaEngineProvider).saveToGallery(e.path, displayName: '${_safeName(e.title)}_$stamp');
  await ref.read(localExportsRepoProvider).setGalleryUri(e.id, uri);
  return uri;
}

String _message(Object e) => e is PlatformException ? (e.message ?? e.code) : '$e';

/// Save / Share / Share to Reels for one export.
class ExportActions extends ConsumerStatefulWidget {
  const ExportActions({super.key, required this.export});

  final ExportRow export;

  @override
  ConsumerState<ExportActions> createState() => _ExportActionsState();
}

class _ExportActionsState extends ConsumerState<ExportActions> {
  String? _busy;
  String? _galleryUri;

  ExportRow get _e => widget.export;

  Future<void> _run(String what, Future<void> Function(String uri) action) async {
    if (_busy != null) return;
    setState(() => _busy = what);
    try {
      final uri = _galleryUri ?? await ensureInGallery(ref, _e);
      if (mounted) setState(() => _galleryUri = uri);
      await action(uri);
    } catch (e) {
      if (mounted) showSnack(context, _message(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final saved = (_galleryUri ?? _e.galleryUri) != null;
    final reels = ref.watch(canShareToReelsProvider).value ?? false;
    final reelsLength = _e.durationMs >= reelsMinMs && _e.durationMs <= reelsMaxMs;
    final engine = ref.read(mediaEngineProvider);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton.tonalIcon(
          onPressed:
              saved || _busy != null
                  ? null
                  : () => _run('save', (_) async {
                    if (mounted) showSnack(context, 'Saved to Gallery \u203a Movies \u203a StoryForge');
                  }),
          icon: Icon(saved ? Icons.check_rounded : Icons.download_rounded),
          label: Text(saved ? 'In gallery' : (_busy == 'save' ? 'Saving\u2026' : 'Save to gallery')),
        ),
        FilledButton.tonalIcon(
          onPressed:
              _busy != null ? null : () => _run('share', (uri) => engine.shareVideo(uri, title: 'Share your video')),
          icon: const Icon(Icons.share_rounded),
          label: Text(_busy == 'share' ? 'Opening\u2026' : 'Share'),
        ),
        if (reels)
          FilledButton.tonalIcon(
            onPressed:
                _busy != null || !reelsLength
                    ? null
                    : () => _run('reels', (uri) => engine.shareToReels(uri, appId: AppConfig.metaAppId)),
            icon: const Icon(Icons.movie_creation_outlined),
            label: Text(reelsLength ? 'Share to Reels' : 'Reels: 3\u201360 s only'),
          ),
      ],
    );
  }
}
