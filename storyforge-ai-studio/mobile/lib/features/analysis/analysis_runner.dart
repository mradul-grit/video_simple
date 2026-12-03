import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../core/db/db_providers.dart';
import '../projects/clip_importer.dart';
import 'clip_jobs_api.dart';
import 'clip_result.dart';

/// Where one clip is in the analysis pipeline.
enum ClipPhase {
  waiting('Waiting'),
  extracting('Reading audio'),
  uploading('Uploading audio'),
  analysing('Analysing'),
  downloading('Getting clean voice'),
  done('Ready'),
  failed('Failed');

  const ClipPhase(this.label);
  final String label;
}

@immutable
class ClipAnalysisState {
  const ClipAnalysisState({
    this.phase = ClipPhase.waiting,
    this.progress = 0,
    this.detail,
    this.error,
    this.retryable = true,
  });

  final ClipPhase phase;

  /// 0..1 within the phase.
  final double progress;
  final String? detail;
  final String? error;
  final bool retryable;

  ClipAnalysisState copyWith({ClipPhase? phase, double? progress, String? detail, String? error, bool? retryable}) =>
      ClipAnalysisState(
        phase: phase ?? this.phase,
        progress: progress ?? this.progress,
        detail: detail ?? this.detail,
        error: error,
        retryable: retryable ?? this.retryable,
      );

  /// Rough share of the whole clip pipeline, for one combined progress bar.
  double get overall => switch (phase) {
    ClipPhase.waiting => 0,
    ClipPhase.extracting => 0.10 * progress,
    ClipPhase.uploading => 0.10 + 0.10 * progress,
    ClipPhase.analysing => 0.20 + 0.70 * progress,
    ClipPhase.downloading => 0.90 + 0.10 * progress,
    ClipPhase.done || ClipPhase.failed => 1,
  };
}

enum AiPhase {
  idle,
  running,
  done,
  failed,

  /// Older analyses without a server job to build on: re-analyse the clip to get AI suggestions.
  unavailable,
}

@immutable
class ProjectAnalysisState {
  const ProjectAnalysisState({this.clips = const {}, this.running = false, this.ai = AiPhase.idle, this.aiError});

  final Map<String, ClipAnalysisState> clips;
  final bool running;

  /// The editorial AI pass (retakes, captions, images) that runs once every clip is done.
  final AiPhase ai;
  final String? aiError;

  ProjectAnalysisState copyWith({Map<String, ClipAnalysisState>? clips, bool? running, AiPhase? ai, String? aiError}) =>
      ProjectAnalysisState(
        clips: clips ?? this.clips,
        running: running ?? this.running,
        ai: ai ?? this.ai,
        aiError: aiError,
      );

  bool get allDone => clips.isNotEmpty && clips.values.every((c) => c.phase == ClipPhase.done);
  bool get anyFailed => clips.values.any((c) => c.phase == ClipPhase.failed);
  double get overall => clips.isEmpty ? 0 : clips.values.fold<double>(0, (a, c) => a + c.overall) / clips.length;
}

/// Files kept per clip in the project folder.
class ClipFiles {
  ClipFiles(this.dir, this.clipId);

  final String dir;
  final String clipId;

  String get audio => '$dir/audio/$clipId.m4a';
  String get clean => '$dir/voice/${clipId}_clean.m4a';
  String get studio => '$dir/voice/${clipId}_studio.m4a';
}

/// Stored analysis for one project, read back by the editor.
class ProjectAnalysis {
  const ProjectAnalysis({required this.results, required this.cleanVoice, required this.studioVoice, this.ai});

  /// Clip id -> result. Clips not analysed yet are missing.
  final Map<String, ClipResult> results;
  final Map<String, String> cleanVoice;
  final Map<String, String> studioVoice;

  /// Project AI suggestions (retakes, off-topic, captions, hook, images, music mood), or null.
  final ProjectAi? ai;
}

/// The editorial AI pass for a project, in clip seconds per clip.
class ProjectAi {
  const ProjectAi({required this.cuts, required this.captions, required this.images, this.hook, this.musicMood});

  factory ProjectAi.fromJson(Map<String, dynamic> j) {
    List<Map<String, dynamic>> list(String k) => [for (final x in (j[k] as List? ?? const [])) (x as Map).cast()];
    return ProjectAi(
      cuts: list('cuts'),
      captions: list('captions'),
      images: list('images'),
      hook: (j['hook'] as Map?)?.cast(),
      musicMood: j['music_mood'] as String?,
    );
  }

  final List<Map<String, dynamic>> cuts;
  final List<Map<String, dynamic>> captions;
  final List<Map<String, dynamic>> images;
  final Map<String, dynamic>? hook;
  final String? musicMood;
}

const _kindResult = 'clip_result_v1';
const _kindJob = 'clip_job';
const _kindFace = 'face_v1';
const _kindDoneJob = 'clip_job_done';
const _kindProjectAi = 'project_ai_v1';

class AnalysisStore {
  AnalysisStore(this.db);

  final AppDatabase db;

  Future<void> _put(String projectId, String clipId, String kind, Map<String, dynamic> json, {Object? provenance}) =>
      db.transaction(() async {
        await (db.delete(db.analysisResults)
          ..where((r) => r.projectId.equals(projectId) & r.clipId.equals(clipId) & r.kind.equals(kind))).go();
        await db
            .into(db.analysisResults)
            .insert(
              AnalysisResultsCompanion.insert(
                id: const Uuid().v4(),
                projectId: projectId,
                clipId: Value(clipId),
                kind: kind,
                json: jsonEncode(json),
                provenance: Value(provenance == null ? null : jsonEncode(provenance)),
                createdAt: DateTime.now(),
              ),
            );
      });

  Future<Map<String, dynamic>?> _get(String projectId, String clipId, String kind) async {
    final row =
        await (db.select(db.analysisResults)
              ..where((r) => r.projectId.equals(projectId) & r.clipId.equals(clipId) & r.kind.equals(kind))
              ..orderBy([(r) => OrderingTerm.desc(r.createdAt)])
              ..limit(1))
            .getSingleOrNull();
    return row == null ? null : (jsonDecode(row.json) as Map).cast<String, dynamic>();
  }

  Future<void> saveJob(String projectId, String clipId, String jobId) =>
      _put(projectId, clipId, _kindJob, {'job_id': jobId});

  Future<String?> jobId(String projectId, String clipId) async =>
      (await _get(projectId, clipId, _kindJob))?['job_id'] as String?;

  Future<void> clearJob(String projectId, String clipId) =>
      (db.delete(db.analysisResults)
        ..where((r) => r.projectId.equals(projectId) & r.clipId.equals(clipId) & r.kind.equals(_kindJob))).go();

  Future<void> saveResult(String projectId, String clipId, Map<String, dynamic> result) =>
      _put(projectId, clipId, _kindResult, result, provenance: result['provenance']);

  Future<ClipResult?> result(String projectId, String clipId) async {
    final j = await _get(projectId, clipId, _kindResult);
    return j == null ? null : ClipResult.fromJson(j);
  }

  Future<void> saveFace(String projectId, String clipId, Map<String, dynamic> face) =>
      _put(projectId, clipId, _kindFace, face);

  /// Stored face position, or null when not detected yet. `found: false` means no face.
  Future<Map<String, dynamic>?> face(String projectId, String clipId) => _get(projectId, clipId, _kindFace);

  /// The finished server job of a clip: the project AI pass reads its transcript from there.
  Future<void> saveDoneJob(String projectId, String clipId, String jobId) =>
      _put(projectId, clipId, _kindDoneJob, {'job_id': jobId});

  Future<String?> doneJobId(String projectId, String clipId) async =>
      (await _get(projectId, clipId, _kindDoneJob))?['job_id'] as String?;

  /// Project-wide AI suggestions (no clip). [clipJobIds] records what they were made from.
  Future<void> saveProjectAi(
    String projectId,
    Map<String, dynamic> result,
    List<String> clipJobIds,
    Object? provenance,
  ) => db.transaction(() async {
    await (db.delete(db.analysisResults)
      ..where((r) => r.projectId.equals(projectId) & r.clipId.isNull() & r.kind.equals(_kindProjectAi))).go();
    await db
        .into(db.analysisResults)
        .insert(
          AnalysisResultsCompanion.insert(
            id: const Uuid().v4(),
            projectId: projectId,
            kind: _kindProjectAi,
            json: jsonEncode({...result, 'clip_job_ids': clipJobIds}),
            provenance: Value(provenance == null ? null : jsonEncode(provenance)),
            createdAt: DateTime.now(),
          ),
        );
  });

  Future<Map<String, dynamic>?> projectAi(String projectId) async {
    final row =
        await (db.select(db.analysisResults)
              ..where((r) => r.projectId.equals(projectId) & r.clipId.isNull() & r.kind.equals(_kindProjectAi))
              ..limit(1))
            .getSingleOrNull();
    return row == null ? null : (jsonDecode(row.json) as Map).cast<String, dynamic>();
  }

  /// Fires when a clip result or the project AI result is stored.
  Stream<String> watchResultCount(String projectId) =>
      (db.select(db.analysisResults)..where(
        (r) => r.projectId.equals(projectId) & r.kind.isIn([_kindResult, _kindProjectAi]),
      )).watch().map((rows) => (rows.map((r) => r.id).toList()..sort()).join(',')).distinct();
}

final analysisStoreProvider = Provider<AnalysisStore>((ref) => AnalysisStore(ref.watch(databaseProvider)));

/// Runs the audio analysis of every clip of a project and keeps its progress.
///
/// Per clip: extract audio on the phone -> upload (a few MB) -> server cleans the voice,
/// transcribes and finds pauses -> download the cleaned voice -> store the result locally.
/// Interrupted runs resume: a started server job is polled again instead of starting over.
class ProjectAnalysisController extends Notifier<ProjectAnalysisState> {
  ProjectAnalysisController(this.projectId);

  final String projectId;
  bool _disposed = false;

  @override
  ProjectAnalysisState build() {
    ref.onDispose(() => _disposed = true);
    return const ProjectAnalysisState();
  }

  void _set(String clipId, ClipAnalysisState s) {
    if (_disposed) return;
    state = state.copyWith(clips: {...state.clips, clipId: s}, aiError: state.aiError);
  }

  void _setAi(AiPhase phase, [String? error]) {
    if (_disposed) return;
    state = state.copyWith(ai: phase, aiError: error);
  }

  ClipAnalysisState _of(String clipId) => state.clips[clipId] ?? const ClipAnalysisState();

  /// Analyses every clip that has no stored result yet. Safe to call repeatedly.
  Future<void> run({Set<String>? only}) async {
    if (state.running) return;
    state = state.copyWith(running: true, aiError: state.aiError);
    try {
      final repo = ref.read(localProjectsRepoProvider);
      final project = await repo.project(projectId);
      // Photos have no voice: nothing to analyse.
      final clips = [
        for (final c in await repo.clips(projectId))
          if (!c.isImage) c,
      ];
      if (project == null) return;
      final dir = '${(await ref.read(projectsDirProvider)()).path}/$projectId';
      final store = ref.read(analysisStoreProvider);

      // Already analysed clips are ready at once.
      final todo = <ClipRow>[];
      for (final c in clips) {
        final f = ClipFiles(dir, c.id);
        final done = await store.result(projectId, c.id) != null && File(f.clean).existsSync();
        if (done) {
          _set(c.id, const ClipAnalysisState(phase: ClipPhase.done, progress: 1));
        } else if (only == null || only.contains(c.id)) {
          _set(c.id, const ClipAnalysisState());
          todo.add(c);
        } else {
          _set(c.id, _of(c.id));
        }
      }

      // Send each clip's audio as soon as it is ready; the server works through them in order.
      final polls = <Future<void>>[];
      for (final c in todo) {
        final started = await _send(c, project.language, ClipFiles(dir, c.id));
        if (started != null) polls.add(_finish(c.id, started, ClipFiles(dir, c.id)));
      }
      await Future.wait(polls);
      if (!_disposed && clips.isNotEmpty && clips.every((c) => _of(c.id).phase == ClipPhase.done)) {
        await _runAi(clips);
      }
    } finally {
      if (!_disposed) state = state.copyWith(running: false, aiError: state.aiError);
    }
  }

  /// The editorial pass over all clips: retakes, off-topic runs, captions, hook, images.
  /// Runs again only when the set of clip analyses changed.
  Future<void> _runAi(List<ClipRow> clips) async {
    if (clips.isEmpty) return _setAi(AiPhase.unavailable); // only photos: nothing was said
    final store = ref.read(analysisStoreProvider);
    final ids = <String>[];
    for (final c in clips) {
      final id = await store.doneJobId(projectId, c.id);
      if (id == null) {
        _setAi(AiPhase.unavailable);
        return;
      }
      ids.add(id);
    }
    final saved = await store.projectAi(projectId);
    if (saved != null && listEquals((saved['clip_job_ids'] as List?)?.cast<String>(), ids)) {
      _setAi(AiPhase.done);
      return;
    }
    final api = ref.read(clipJobsApiProvider);
    _setAi(AiPhase.running);
    try {
      var job = await api.createProjectAi(projectId: projectId, clipJobIds: ids);
      final started = DateTime.now();
      while (!job.isDone && !_disposed) {
        if (DateTime.now().difference(started) > const Duration(minutes: 30)) {
          _setAi(AiPhase.failed, 'AI editing took too long.');
          return;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
        job = await api.getProjectAi(job.id);
      }
      if (job.status == 'completed' && job.result != null) {
        await store.saveProjectAi(projectId, job.result!, ids, job.provenance);
        _setAi(AiPhase.done);
      } else {
        _setAi(AiPhase.failed, job.message ?? 'AI editing failed.');
      }
    } catch (e) {
      _setAi(AiPhase.failed, _describe(e));
    }
  }

  Future<void> retryAi() async {
    if (state.running) return;
    state = state.copyWith(running: true);
    try {
      final clips = [
        for (final c in await ref.read(localProjectsRepoProvider).clips(projectId))
          if (!c.isImage) c,
      ];
      await _runAi(clips);
    } finally {
      if (!_disposed) state = state.copyWith(running: false, aiError: state.aiError);
    }
  }

  Future<void> retry(String clipId) async {
    await ref.read(analysisStoreProvider).clearJob(projectId, clipId);
    await run(only: {clipId});
  }

  /// Extract and upload one clip, or resume its existing server job. Returns the job id.
  Future<String?> _send(ClipRow clip, String language, ClipFiles files) async {
    final api = ref.read(clipJobsApiProvider);
    final store = ref.read(analysisStoreProvider);
    var queued = false;
    try {
      final existing = await store.jobId(projectId, clip.id);
      if (existing != null) {
        final job = await api.get(existing);
        if (!job.isDone || job.status == 'completed') {
          _set(clip.id, const ClipAnalysisState(phase: ClipPhase.analysing));
          return existing;
        }
        await store.clearJob(projectId, clip.id); // failed or expired: start over
      }
      if (!clip.hasAudio) {
        _set(
          clip.id,
          const ClipAnalysisState(phase: ClipPhase.failed, error: 'This clip has no sound.', retryable: false),
        );
        return null;
      }

      _set(clip.id, const ClipAnalysisState(phase: ClipPhase.extracting));
      final engine = ref.read(mediaEngineProvider);
      if (!File(files.audio).existsSync()) {
        await engine.extractAudio(
          clip.uri,
          files.audio,
          onProgress: (p) => _set(clip.id, _of(clip.id).copyWith(progress: p)),
        );
      }

      _set(clip.id, const ClipAnalysisState(phase: ClipPhase.uploading));
      final job = await api.create(
        projectId: projectId,
        clipId: clip.id,
        durationS: clip.durationMs / 1000,
        audioBytes: await File(files.audio).length(),
        language: language,
      );
      await store.saveJob(projectId, clip.id, job.id);
      await api.upload(
        job.uploadUrl!,
        files.audio,
        onProgress: (p) => _set(clip.id, _of(clip.id).copyWith(progress: p)),
      );
      await api.start(job.id);
      queued = true;
      _set(clip.id, const ClipAnalysisState(phase: ClipPhase.analysing));
      return job.id;
    } catch (e) {
      // A job that never started must not be resumed (and polled for ever) next time.
      if (!queued) await store.clearJob(projectId, clip.id).catchError((Object _) {});
      _set(clip.id, ClipAnalysisState(phase: ClipPhase.failed, error: _describe(e)));
      return null;
    }
  }

  /// Poll until the server is done, then download the cleaned voice and store the result.
  Future<void> _finish(String clipId, String jobId, ClipFiles files) async {
    final api = ref.read(clipJobsApiProvider);
    final store = ref.read(analysisStoreProvider);
    var misses = 0;
    var polls = 0;
    final started = DateTime.now();
    while (!_disposed) {
      if (DateTime.now().difference(started) > const Duration(minutes: 25)) {
        // The server never finished: stop polling and offer Retry (a new job replaces this one).
        await store.clearJob(projectId, clipId);
        _set(
          clipId,
          const ClipAnalysisState(
            phase: ClipPhase.failed,
            error: 'The server is taking too long. Try again.',
            retryable: true,
          ),
        );
        return;
      }
      ClipJob job;
      try {
        job = await api.get(jobId);
        misses = 0;
      } catch (e) {
        // Dropped connection: keep trying for a while before giving up.
        if (++misses > 20) {
          _set(clipId, ClipAnalysisState(phase: ClipPhase.failed, error: _describe(e)));
          return;
        }
        await Future<void>.delayed(const Duration(seconds: 3));
        continue;
      }
      if (job.status == 'completed') {
        try {
          _set(clipId, const ClipAnalysisState(phase: ClipPhase.downloading));
          await Directory(File(files.clean).parent.path).create(recursive: true);
          if (job.cleanAudioUrl != null) await api.download(job.cleanAudioUrl!, files.clean);
          _set(clipId, const ClipAnalysisState(phase: ClipPhase.downloading, progress: 0.5));
          if (job.studioAudioUrl != null) await api.download(job.studioAudioUrl!, files.studio);
          await store.saveResult(projectId, clipId, job.result!);
          await store.saveDoneJob(projectId, clipId, jobId);
          await store.clearJob(projectId, clipId);
          // The extracted audio was only needed for the upload.
          final audio = File(files.audio);
          if (audio.existsSync()) await audio.delete();
          _set(clipId, const ClipAnalysisState(phase: ClipPhase.done, progress: 1));
        } catch (e) {
          _set(clipId, ClipAnalysisState(phase: ClipPhase.failed, error: _describe(e)));
        }
        return;
      }
      if (job.isDone) {
        _set(
          clipId,
          ClipAnalysisState(
            phase: ClipPhase.failed,
            error: job.message ?? 'Analysis ${job.status}.',
            retryable: job.retryable || job.status == 'cancelled' || job.status == 'expired',
          ),
        );
        return;
      }
      _set(
        clipId,
        ClipAnalysisState(phase: ClipPhase.analysing, progress: job.progress / 100, detail: _stageLabel(job.stage)),
      );
      // Poll fast at first, then ease off: a queue of waiting users must not become a request flood.
      polls++;
      await Future<void>.delayed(Duration(milliseconds: (1500 + polls * 150).clamp(1500, 6000)));
    }
  }
}

String? _stageLabel(String? stage) => switch (stage) {
  'queued' => 'Waiting for the server',
  'checking' => 'Checking audio',
  'cleaning_voice' => 'Cleaning your voice',
  'transcribing' => 'Writing the transcript',
  'finding_pauses' => 'Finding pauses',
  _ => null,
};

String _describe(Object e) {
  if (e is PlatformException) return e.message ?? e.code;
  final s = e.toString();
  return s.startsWith('Exception: ') ? s.substring(11) : s;
}

final projectAnalysisProvider = NotifierProvider.family<ProjectAnalysisController, ProjectAnalysisState, String>(
  ProjectAnalysisController.new,
);

/// Everything stored for a project, rebuilt whenever a clip finishes.
final projectAnalysisDataProvider = StreamProvider.autoDispose.family<ProjectAnalysis, String>((ref, projectId) async* {
  final store = ref.watch(analysisStoreProvider);
  final repo = ref.watch(localProjectsRepoProvider);
  final dir = '${(await ref.watch(projectsDirProvider)()).path}/$projectId';
  await for (final _ in store.watchResultCount(projectId)) {
    final results = <String, ClipResult>{};
    final clean = <String, String>{};
    final studio = <String, String>{};
    for (final c in await repo.clips(projectId)) {
      final r = await store.result(projectId, c.id);
      if (r == null) continue;
      results[c.id] = r;
      final f = ClipFiles(dir, c.id);
      if (File(f.clean).existsSync()) clean[c.id] = f.clean;
      if (File(f.studio).existsSync()) studio[c.id] = f.studio;
    }
    final ai = await store.projectAi(projectId);
    yield ProjectAnalysis(
      results: results,
      cleanVoice: clean,
      studioVoice: studio,
      ai: ai == null ? null : ProjectAi.fromJson(ai),
    );
  }
});
