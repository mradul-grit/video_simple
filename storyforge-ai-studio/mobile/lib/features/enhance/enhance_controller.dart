import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/files.dart';
import '../projects/clip_importer.dart';
import 'enhance_models.dart';

/// AI pictures of one project's clips, kept in projects/<id>/enhance (index.json + one MP4 per
/// clip). The originals are never touched: a clip with a ready picture shows it in the preview,
/// the timeline and the export, and switching AI off shows the original again.
class EnhanceController extends Notifier<ProjectEnhancements> {
  EnhanceController(this.projectId);

  final String projectId;
  final _lock = KeyedLock();

  @override
  ProjectEnhancements build() {
    unawaited(_load());
    return const ProjectEnhancements();
  }

  Future<Directory> dir() async =>
      Directory('${(await ref.read(projectsDirProvider)()).path}/$projectId/enhance').create(recursive: true);

  Future<File> _indexFile() async => File('${(await dir()).path}/index.json');

  Future<void> _load() async {
    try {
      final f = await _indexFile();
      if (!await f.exists()) return;
      final j = (jsonDecode(await f.readAsString()) as Map).cast<String, dynamic>();
      final clips = <String, EnhancedClip>{};
      for (final v in (j['clips'] as Map? ?? const {}).values) {
        final c = EnhancedClip.fromJson((v as Map).cast());
        // A picture whose file is gone (storage cleared) is forgotten; the original shows.
        if (c.status == 'ready' && (c.path == null || !await File(c.path!).exists())) continue;
        clips[c.clipId] = c;
      }
      if (ref.mounted) state = ProjectEnhancements({...clips, ...state.clips});
      await onLoaded(clips);
    } on Object {
      // Damaged index: start empty, the originals still play.
    }
  }

  /// Hook for resuming unfinished jobs after a restart (see the cloud flow).
  Future<void> onLoaded(Map<String, EnhancedClip> clips) async {}

  /// Sets one clip's state and saves the index.
  Future<void> put(EnhancedClip c) async {
    if (!ref.mounted) return;
    state = ProjectEnhancements({...state.clips, c.clipId: c});
    await _save();
  }

  Future<void> forget(String clipId) async {
    final old = state.clips[clipId];
    if (!ref.mounted) return;
    state = ProjectEnhancements({...state.clips}..remove(clipId));
    await _save();
    final p = old?.path;
    if (p != null) {
      try {
        await File(p).delete();
      } on FileSystemException {
        // Already gone.
      }
    }
  }

  Future<void> _save() => _lock.run('index', () async {
    await writeAtomic(
      await _indexFile(),
      jsonEncode({
        'clips': {for (final e in state.clips.entries) e.key: e.value.toJson()},
      }),
    );
  });
}

final enhanceProvider = NotifierProvider.family<EnhanceController, ProjectEnhancements, String>(EnhanceController.new);
