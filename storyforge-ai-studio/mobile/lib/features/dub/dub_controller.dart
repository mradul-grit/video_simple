import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/db/db_providers.dart';
import '../analysis/analysis_runner.dart';
import '../projects/clip_importer.dart';
import '../../core/files.dart';
import 'dub_api.dart';

/// One translated sentence of a clip, in clip seconds.
@immutable
class DubSegment {
  const DubSegment(this.start, this.end, this.text, this.source);

  factory DubSegment.fromJson(Map<String, dynamic> j) => DubSegment(
    (j['start'] as num).toDouble(),
    (j['end'] as num).toDouble(),
    j['text'] as String? ?? '',
    j['source'] as String? ?? '',
  );

  final double start;
  final double end;
  final String text;
  final String source;

  Map<String, dynamic> toJson() => {'start': start, 'end': end, 'text': text, 'source': source};
}

/// A project's dub into one language.
@immutable
class LanguageDub {
  const LanguageDub({
    required this.language,
    required this.status,
    this.jobId,
    this.progress = 0,
    this.message,
    this.error,
    this.retryable = false,
    this.isDemo = false,
    this.files = const {},
    this.segments = const {},
  });

  final String language;

  /// running | ready | failed
  final String status;
  final String? jobId;
  final double progress;
  final String? message;
  final String? error;
  final bool retryable;
  final bool isDemo;

  /// Clip id -> the clip-length dub track on this phone.
  final Map<String, String> files;
  final Map<String, List<DubSegment>> segments;

  bool get ready => status == 'ready';
  bool get running => status == 'running';

  LanguageDub copyWith({String? status, double? progress, String? message, String? error, bool? retryable}) =>
      LanguageDub(
        language: language,
        status: status ?? this.status,
        jobId: jobId,
        progress: progress ?? this.progress,
        message: message ?? this.message,
        error: error,
        retryable: retryable ?? this.retryable,
        isDemo: isDemo,
        files: files,
        segments: segments,
      );
}

@immutable
class ProjectDubs {
  const ProjectDubs([this.languages = const {}]);

  final Map<String, LanguageDub> languages;

  LanguageDub? operator [](String language) => languages[language];
}

/// Dubs of one project. Kept in `<project>/dub/`: `index.json` (job per language) and, per
/// language, a track per clip plus the translated sentences. A dub still running when the app
/// closed is picked up again when the editor opens.
class DubController extends Notifier<ProjectDubs> {
  DubController(this.projectId);

  final String projectId;
  final _polling = <String>{};
  final _lock = KeyedLock();

  @override
  ProjectDubs build() {
    unawaited(_load());
    return const ProjectDubs();
  }

  Future<Directory> _dir([String? language]) async {
    final base = '${(await ref.read(projectsDirProvider)()).path}/$projectId/dub';
    return Directory(language == null ? base : '$base/$language').create(recursive: true);
  }

  Future<Map<String, dynamic>> _index() async {
    final f = File('${(await _dir()).path}/index.json');
    if (!f.existsSync()) return {};
    try {
      return (jsonDecode(await f.readAsString()) as Map).cast<String, dynamic>();
    } on Object {
      return {};
    }
  }

  /// Changes one language's entry. Read-modify-write runs one at a time (two dubs finishing
  /// together must not erase each other) and the file is replaced atomically.
  Future<void> _update(void Function(Map<String, dynamic> index) change) => _lock.run('index', () async {
    final index = await _index();
    change(index);
    await writeAtomic(File('${(await _dir()).path}/index.json'), jsonEncode(index));
  });

  void _put(LanguageDub d) {
    if (!ref.mounted) return;
    state = ProjectDubs({...state.languages, d.language: d});
  }

  Future<void> _load() async {
    final index = await _index();
    for (final e in index.entries) {
      final lang = e.key, entry = (e.value as Map).cast<String, dynamic>();
      final jobId = entry['job_id'] as String?;
      if (entry['status'] == 'ready') {
        final d = await _readReady(lang, jobId, entry['is_demo'] == true);
        if (d != null) _put(d);
      } else if (jobId != null && entry['status'] == 'running') {
        _put(LanguageDub(language: lang, status: 'running', jobId: jobId, message: 'Dubbing'));
        unawaited(_poll(lang, jobId));
      } else if (entry['status'] == 'failed') {
        _put(
          LanguageDub(
            language: lang,
            status: 'failed',
            jobId: jobId,
            error: entry['error'] as String?,
            retryable: entry['retryable'] == true,
          ),
        ); // fmt: skip
      }
    }
  }

  Future<LanguageDub?> _readReady(String lang, String? jobId, bool isDemo) async {
    final dir = await _dir(lang);
    final segFile = File('${dir.path}/segments.json');
    if (!segFile.existsSync()) return null;
    final raw = (jsonDecode(await segFile.readAsString()) as Map).cast<String, dynamic>();
    final files = <String, String>{};
    final segments = <String, List<DubSegment>>{};
    for (final e in raw.entries) {
      final f = File('${dir.path}/${e.key}.m4a');
      if (!f.existsSync()) return null; // incomplete: dub again
      files[e.key] = f.path;
      segments[e.key] = [for (final s in e.value as List) DubSegment.fromJson((s as Map).cast())];
    }
    return LanguageDub(
      language: lang,
      status: 'ready',
      jobId: jobId,
      progress: 1,
      isDemo: isDemo,
      files: files,
      segments: segments,
    ); // fmt: skip
  }

  /// Dubs every analysed video of the project into [language] with [voiceId].
  Future<void> start(String language, String voiceId) async {
    if (state[language]?.running ?? false) return;
    final repo = ref.read(localProjectsRepoProvider);
    final store = ref.read(analysisStoreProvider);
    final jobIds = <String>[];
    for (final c in await repo.clips(projectId)) {
      if (c.isImage) continue;
      final id = await store.doneJobId(projectId, c.id);
      if (id == null) {
        _put(
          LanguageDub(
            language: language,
            status: 'failed',
            error: 'Wait until every video is analysed, then dub.',
            retryable: true,
          ),
        ); // fmt: skip
        return;
      }
      jobIds.add(id);
    }
    if (jobIds.isEmpty) {
      _put(LanguageDub(language: language, status: 'failed', error: 'There is no speech to dub.'));
      return;
    }
    _put(LanguageDub(language: language, status: 'running', message: 'Starting'));
    try {
      final job = await ref
          .read(dubApiProvider)
          .createDub(projectId: projectId, voiceId: voiceId, language: language, clipJobIds: jobIds); // fmt: skip
      await _update((i) => i[language] = {'job_id': job.id, 'status': 'running'});
      _put(LanguageDub(language: language, status: 'running', jobId: job.id, message: 'Queued'));
      unawaited(_poll(language, job.id));
    } on ApiException catch (e) {
      _put(LanguageDub(language: language, status: 'failed', error: e.message, retryable: e.isConnection));
    }
  }

  Future<void> _poll(String language, String jobId) async {
    if (!_polling.add(jobId)) return;
    final api = ref.read(dubApiProvider);
    try {
      var failures = 0;
      var polls = 0;
      final started = DateTime.now();
      while (ref.mounted) {
        if (DateTime.now().difference(started) > const Duration(minutes: 90)) {
          await _fail(language, jobId, 'Dubbing is taking too long. Try again.', retryable: true);
          return;
        }
        DubJob job;
        try {
          job = await api.dub(jobId);
          failures = 0;
        } on ApiException catch (e) {
          if (++failures > 30 || e.statusCode == 404) {
            await _fail(language, jobId, e.message, retryable: true);
            return;
          }
          await Future<void>.delayed(const Duration(seconds: 5));
          continue;
        }
        if (!job.done) {
          _put(
            LanguageDub(
              language: language,
              status: 'running',
              jobId: jobId,
              progress: job.progress / 100,
              message: job.message ?? 'Dubbing',
            ),
          ); // fmt: skip
          polls++;
          await Future<void>.delayed(Duration(seconds: (3 + polls ~/ 10).clamp(3, 10)));
          continue;
        }
        if (job.status != 'completed') {
          await _fail(
            language,
            jobId,
            job.message ?? 'Dubbing stopped.',
            retryable: job.retryable || job.status == 'cancelled',
          );
          return;
        }
        await _finish(language, job);
        return;
      }
    } finally {
      _polling.remove(jobId);
    }
  }

  Future<void> _finish(String language, DubJob job) async {
    _put(LanguageDub(language: language, status: 'running', jobId: job.id, progress: 0.98, message: 'Downloading'));
    final dir = await _dir(language);
    final api = ref.read(dubApiProvider);
    try {
      final segs = <String, dynamic>{};
      for (final e in job.clips.entries) {
        final url = e.value.audioUrl;
        if (url == null) throw ApiException('A dubbed track has expired. Dub again.');
        await api.download(url, '${dir.path}/${e.key}.m4a');
        segs[e.key] = e.value.segments;
      }
      await writeAtomic(File('${dir.path}/segments.json'), jsonEncode(segs));
      await _update((i) => i[language] = {'job_id': job.id, 'status': 'ready', 'is_demo': job.isDemo});
      final d = await _readReady(language, job.id, job.isDemo);
      if (d != null) _put(d);
    } on ApiException catch (e) {
      await _fail(language, job.id, e.message, retryable: true);
    } on Object {
      // Disk full or a damaged file: say so instead of staying at \"Downloading\".
      await _fail(
        language,
        job.id,
        'The dub could not be saved on this phone. Free some space and try again.',
        retryable: true,
      );
    }
  }

  Future<void> _fail(String language, String jobId, String error, {required bool retryable}) async {
    await _update((i) => i[language] = {'job_id': jobId, 'status': 'failed', 'error': error, 'retryable': retryable});
    _put(LanguageDub(language: language, status: 'failed', jobId: jobId, error: error, retryable: retryable));
  }

  Future<void> cancel(String language) async {
    final jobId = state[language]?.jobId;
    if (jobId != null) {
      try {
        await ref.read(dubApiProvider).cancelDub(jobId);
      } on ApiException {
        // Offline: the dub is forgotten here; the server's copy expires on its own.
      }
    }
    await remove(language);
  }

  /// Deletes the dub from this phone.
  Future<void> remove(String language) async {
    final dir = await _dir(language);
    await deleteTree(dir);
    await _update((i) => i.remove(language));
    if (ref.mounted) state = ProjectDubs({...state.languages}..remove(language));
  }
}

final dubProvider = NotifierProvider.family<DubController, ProjectDubs, String>(DubController.new);
