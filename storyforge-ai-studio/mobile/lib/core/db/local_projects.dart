import 'package:drift/drift.dart';

import 'app_database.dart';

/// A clip that is ready to be stored (probed, thumbnail made).
class ClipDraft {
  const ClipDraft({
    required this.id,
    required this.uri,
    required this.durationMs,
    required this.width,
    required this.height,
    this.rotation = 0,
    this.fps = 30,
    this.hasAudio = true,
    this.isHdr = false,
    this.recordedAtMs,
    this.sizeBytes,
    this.displayName,
    this.thumbnailPath,
    this.accessPersisted = false,
    this.isImage = false,
  });

  final String id;
  final String uri;
  final int durationMs;
  final int width;
  final int height;
  final int rotation;
  final double fps;
  final bool hasAudio;
  final bool isHdr;
  final int? recordedAtMs;
  final int? sizeBytes;
  final String? displayName;
  final String? thumbnailPath;
  final bool accessPersisted;

  /// A photo shown for [durationMs].
  final bool isImage;

  ClipDraft withDuration(int ms) => ClipDraft(
    id: id,
    uri: uri,
    durationMs: ms,
    width: width,
    height: height,
    rotation: rotation,
    fps: fps,
    hasAudio: hasAudio,
    isHdr: isHdr,
    recordedAtMs: recordedAtMs,
    sizeBytes: sizeBytes,
    displayName: displayName,
    thumbnailPath: thumbnailPath,
    accessPersisted: accessPersisted,
    isImage: isImage,
  );
}

/// Orders clips by recording time. Clips without a known time keep their pick order and go last,
/// so a missing date never reshuffles the known ones.
List<ClipDraft> sortByRecordingTime(List<ClipDraft> clips) {
  final indexed = [for (var i = 0; i < clips.length; i++) (i: i, clip: clips[i])];
  indexed.sort((a, b) {
    final ta = a.clip.recordedAtMs, tb = b.clip.recordedAtMs;
    if (ta != null && tb != null) {
      final c = ta.compareTo(tb);
      return c != 0 ? c : a.i.compareTo(b.i);
    }
    if (ta != null) return -1;
    if (tb != null) return 1;
    return a.i.compareTo(b.i);
  });
  return [for (final e in indexed) e.clip];
}

class ProjectSummary {
  const ProjectSummary({
    required this.project,
    required this.clipCount,
    required this.totalMs,
    required this.thumbnailPath,
  });

  final ProjectRow project;
  final int clipCount;
  final int totalMs;
  final String? thumbnailPath;
}

class LocalProjects {
  LocalProjects(this.db);

  final AppDatabase db;

  Stream<List<ProjectSummary>> watchSummaries() {
    return db
        .customSelect(
          '''
SELECT p.id, p.title, p.language, p.output_preset, p.created_at, p.updated_at,
  (SELECT COUNT(*) FROM clips c WHERE c.project_id = p.id) AS clip_count,
  (SELECT COALESCE(SUM(c.duration_ms), 0) FROM clips c WHERE c.project_id = p.id) AS total_ms,
  (SELECT c.thumbnail_path FROM clips c WHERE c.project_id = p.id ORDER BY c.position LIMIT 1) AS thumb
FROM projects p ORDER BY p.updated_at DESC''',
          readsFrom: {db.projects, db.clips},
        )
        .watch()
        .map(
          (rows) => [
            for (final r in rows)
              ProjectSummary(
                project: db.projects.map(r.data),
                clipCount: r.read<int>('clip_count'),
                totalMs: r.read<int>('total_ms'),
                thumbnailPath: r.readNullable<String>('thumb'),
              ),
          ],
        );
  }

  Stream<ProjectRow?> watchProject(String id) =>
      (db.select(db.projects)..where((p) => p.id.equals(id))).watchSingleOrNull();

  Future<ProjectRow?> project(String id) => (db.select(db.projects)..where((p) => p.id.equals(id))).getSingleOrNull();

  Stream<List<ClipRow>> watchClips(String projectId) =>
      (db.select(db.clips)
            ..where((c) => c.projectId.equals(projectId))
            ..orderBy([(c) => OrderingTerm.asc(c.position)]))
          .watch();

  Future<List<ClipRow>> clips(String projectId) =>
      (db.select(db.clips)
            ..where((c) => c.projectId.equals(projectId))
            ..orderBy([(c) => OrderingTerm.asc(c.position)]))
          .get();

  /// Creates a project with its clips in the given order.
  Future<void> create({
    required String id,
    required String title,
    required String language,
    required String preset,
    required List<ClipDraft> clips,
    DateTime? now,
  }) {
    final t = now ?? DateTime.now();
    return db.transaction(() async {
      await db
          .into(db.projects)
          .insert(
            ProjectsCompanion.insert(
              id: id,
              title: title,
              language: Value(language),
              outputPreset: Value(preset),
              createdAt: t,
              updatedAt: t,
            ),
          );
      await _insertClips(id, clips, startAt: 0);
    });
  }

  Future<void> addClips(String projectId, List<ClipDraft> clips) => db.transaction(() async {
    final start = (await this.clips(projectId)).length;
    await _insertClips(projectId, clips, startAt: start);
    await _touch(projectId);
  });

  /// [orderedClipIds] must contain exactly the project's clips.
  Future<void> reorder(String projectId, List<String> orderedClipIds) => db.transaction(() async {
    final current = (await clips(projectId)).map((c) => c.id).toSet();
    if (current.length != orderedClipIds.length || !current.containsAll(orderedClipIds)) {
      throw ArgumentError('reorder must list every clip of the project exactly once');
    }
    for (var i = 0; i < orderedClipIds.length; i++) {
      await (db.update(db.clips)
        ..where((c) => c.id.equals(orderedClipIds[i]))).write(ClipsCompanion(position: Value(i)));
    }
    await _touch(projectId);
  });

  Future<void> removeClip(String projectId, String clipId) => db.transaction(() async {
    await (db.delete(db.clips)..where((c) => c.id.equals(clipId))).go();
    final rest = await clips(projectId);
    for (var i = 0; i < rest.length; i++) {
      if (rest[i].position != i) {
        await (db.update(db.clips)..where((c) => c.id.equals(rest[i].id))).write(ClipsCompanion(position: Value(i)));
      }
    }
    await _touch(projectId);
  });

  /// How long a photo stays on screen.
  Future<void> setPhotoDuration(String projectId, String clipId, int durationMs) async {
    await (db.update(
      db.clips,
    )..where((c) => c.id.equals(clipId) & c.isImage.equals(true))).write(ClipsCompanion(durationMs: Value(durationMs)));
    await _touch(projectId);
  }

  Future<void> rename(String projectId, String title) async {
    await (db.update(db.projects)..where((p) => p.id.equals(projectId))).write(ProjectsCompanion(title: Value(title)));
    await _touch(projectId);
  }

  /// The project's output preset (format). A style may change it and removing the style restores it.
  Future<void> setOutputPreset(String projectId, String preset) async {
    await (db.update(db.projects)
      ..where((p) => p.id.equals(projectId))).write(ProjectsCompanion(outputPreset: Value(preset)));
    await _touch(projectId);
  }

  /// Removes the project, its clips, results and suggestions (cascade) and its editor snapshot.
  Future<void> delete(String projectId) => db.transaction(() async {
    await (db.delete(db.editDocs)
      ..where((d) => d.projectId.equals(projectId) | d.projectId.equals('v2:$projectId'))).go();
    await (db.delete(db.projects)..where((p) => p.id.equals(projectId))).go();
  });

  Future<void> _insertClips(String projectId, List<ClipDraft> clips, {required int startAt}) async {
    for (var i = 0; i < clips.length; i++) {
      final c = clips[i];
      await db
          .into(db.clips)
          .insert(
            ClipsCompanion.insert(
              id: c.id,
              projectId: projectId,
              position: startAt + i,
              uri: c.uri,
              displayName: Value(c.displayName),
              durationMs: c.durationMs,
              width: c.width,
              height: c.height,
              rotation: Value(c.rotation),
              fps: Value(c.fps),
              hasAudio: Value(c.hasAudio),
              isHdr: Value(c.isHdr),
              recordedAtMs: Value(c.recordedAtMs),
              sizeBytes: Value(c.sizeBytes),
              thumbnailPath: Value(c.thumbnailPath),
              accessPersisted: Value(c.accessPersisted),
              isImage: Value(c.isImage),
            ),
          );
    }
  }

  Future<void> _touch(String projectId) =>
      (db.update(db.projects)
        ..where((p) => p.id.equals(projectId))).write(ProjectsCompanion(updatedAt: Value(DateTime.now())));
}
