import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_engine/media_engine.dart' show ClipInfo;

import '../../core/api_client.dart';
import '../../core/db/app_database.dart';
import '../../core/files.dart';
import '../projects/clip_importer.dart';
import 'enhance_api.dart';
import 'enhance_models.dart';

/// AI pictures of one project's clips, kept in `projects/<id>/enhance` (index.json + one MP4 per
/// clip). The originals are never touched: a clip with a ready picture shows it in the preview,
/// the timeline and the export, and switching AI off shows the original again.
///
/// The cloud flow per clip: a lossless, sound-free copy of the part the edit uses -> upload ->
/// sharpened on a GPU -> downloaded -> the server copy is deleted. Jobs keep running when the
/// editor closes, resume polling after a restart, and can be cancelled at any point.
class EnhanceController extends Notifier<ProjectEnhancements> {
  EnhanceController(this.projectId);

  final String projectId;
  final _lock = KeyedLock();
  final _cancels = <String, CancelToken>{};
  final _polling = <String>{};

  /// Seconds between status checks while the GPU works (tests shorten it).
  static Duration pollEvery = const Duration(seconds: 3);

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
      if (!ref.mounted) return;
      state = ProjectEnhancements({...clips, ...state.clips});
      await _resume(clips);
    } on Object {
      // Damaged index: start empty, the originals still play.
    }
  }

  /// After a restart: jobs on the server are followed again; an upload cut short is not.
  Future<void> _resume(Map<String, EnhancedClip> clips) async {
    for (final c in clips.values) {
      if (c.status == 'preparing' || c.status == 'uploading') {
        await put(c.copyWith(status: 'failed', message: 'Interrupted. Try again.', retryable: true));
      } else if (c.busy && c.jobId != null) {
        unawaited(_poll(c.clipId));
      }
    }
  }

  /// Sets one clip's state; [save] writes the index (progress ticks skip it).
  Future<void> put(EnhancedClip c, {bool save = true}) async {
    if (!ref.mounted) return;
    state = ProjectEnhancements({...state.clips, c.clipId: c});
    if (save) await _save();
  }

  Future<void> forget(String clipId) async {
    final old = state.clips[clipId];
    if (!ref.mounted) return;
    state = ProjectEnhancements({...state.clips}..remove(clipId));
    await _save();
    await _deleteFile(old?.path);
  }

  Future<void> _save() {
    // Read the state now: by the time the lock is free the provider may be gone.
    final json = jsonEncode({
      'clips': {for (final e in state.clips.entries) e.key: e.value.toJson()},
    });
    return _lock.run('index', () async => writeAtomic(await _indexFile(), json));
  }

  static Future<void> _deleteFile(String? path) async {
    if (path == null) return;
    try {
      await File(path).delete();
    } on FileSystemException {
      // Already gone.
    }
  }

  /// Sharpens the part [usedStartS]..[usedEndS] of [clip] into an [outW]x[outH] picture.
  Future<void> start({
    required ClipRow clip,
    required double usedStartS,
    required double usedEndS,
    required int outW,
    required int outH,
    required String strength,
  }) async {
    if (state[clip.id]?.busy ?? false) return;
    final api = ref.read(enhanceApiProvider);
    final engine = ref.read(mediaEngineProvider);
    final d = await dir();
    await _deleteFile(state[clip.id]?.path); // the new picture replaces the old one
    final cancel = CancelToken();
    _cancels[clip.id] = cancel;
    await put(EnhancedClip(clipId: clip.id, status: 'preparing', progress: 0.01, message: 'Preparing'));
    final cutPath = '${d.path}/upload_${clip.id}.mp4';
    String? jobId;
    try {
      // Half a second either side, so a small trim later still falls inside the sharpened part.
      final startMs = math.max(0, ((usedStartS - 0.5) * 1000).floor());
      final endMs = math.min(clip.durationMs, ((usedEndS + 0.5) * 1000).ceil());
      final cut = await engine.cutVideoTrack(clip.uri, startMs: startMs, endMs: endMs, outPath: cutPath);
      if (cancel.isCancelled) return;
      final job = await api.create(
        projectId: projectId,
        clipId: clip.id,
        durationS: cut.durationMs / 1000 + 0.1,
        videoBytes: cut.bytes,
        outW: outW,
        outH: outH,
        strength: strength,
      );
      jobId = job.id;
      var c = EnhancedClip(
        clipId: clip.id,
        status: 'uploading',
        progress: 0.03,
        message: 'Uploading',
        jobId: job.id,
        offsetS: cut.startUs / 1e6,
        endS: cut.startUs / 1e6 + cut.durationMs / 1000,
        width: outW,
        height: outH,
      );
      await put(c);
      await api.upload(
        job.uploadUrl!,
        cut.path,
        cancel: cancel,
        onProgress:
            (p) => put(c.copyWith(progress: 0.03 + 0.3 * p, message: 'Uploading ${(p * 100).round()}%'), save: false),
      );
      if (cancel.isCancelled) return;
      await api.start(job.id);
      c = c.copyWith(status: 'queued', progress: 0.35, message: 'Waiting for a GPU');
      await put(c);
    } on Object catch (e) {
      if (cancel.isCancelled || (e is DioException && CancelToken.isCancel(e))) {
        if (jobId != null) unawaited(_dropServerJob(api, jobId));
        await forget(clip.id);
        return;
      }
      if (jobId != null) unawaited(_dropServerJob(api, jobId));
      await put(
        EnhancedClip(
          clipId: clip.id,
          status: 'failed',
          message: _message(e),
          retryable: e is! ApiException || e.isConnection,
        ),
      );
      return;
    } finally {
      _cancels.remove(clip.id);
      await _deleteFile(cutPath);
    }
    unawaited(_poll(clip.id));
  }

  /// Follows the job until it ends; on success downloads the picture and frees the server copy.
  Future<void> _poll(String clipId) async {
    if (!_polling.add(clipId)) return;
    final api = ref.read(enhanceApiProvider);
    var misses = 0;
    try {
      while (ref.mounted) {
        final c = state[clipId];
        final id = c?.jobId;
        if (c == null || id == null || !c.busy) return;
        await Future<void>.delayed(misses == 0 ? pollEvery : pollEvery * math.min(10, 1 << misses));
        if (!ref.mounted || state[clipId]?.jobId != id) return;
        EnhanceJob job;
        try {
          job = await api.get(id);
          misses = 0;
        } on ApiException catch (e) {
          if (e.statusCode == 404) {
            await put(
              c.copyWith(status: 'failed', message: 'The server no longer has this job. Try again.', retryable: true),
            );
            return;
          }
          misses++; // offline or the server restarting: keep the job, check again later
          if (misses > 12) {
            await put(c.copyWith(status: 'failed', message: e.message, retryable: true));
            return;
          }
          continue;
        }
        switch (job.status) {
          case 'queued' || 'uploaded':
            await put(c.copyWith(status: 'queued', message: job.message ?? 'Waiting for a GPU'), save: false);
          case 'running':
            await put(
              c.copyWith(
                status: 'running',
                progress: 0.35 + 0.55 * job.progress / 100,
                message: job.message ?? 'Sharpening',
              ),
              save: false,
            );
          case 'completed':
            await _finish(c, job, api);
            return;
          default: // failed | cancelled | expired
            await put(
              c.copyWith(
                status: 'failed',
                message: job.message ?? 'Sharpening failed. Try again.',
                retryable: job.retryable,
              ),
            );
            return;
        }
      }
    } finally {
      _polling.remove(clipId);
    }
  }

  Future<void> _finish(EnhancedClip c, EnhanceJob job, EnhanceApi api) async {
    final d = await dir();
    final path = '${d.path}/clip_${c.clipId}_${job.id}.mp4';
    final cancel = CancelToken();
    _cancels[c.clipId] = cancel;
    try {
      await put(c.copyWith(status: 'downloading', progress: 0.9, message: 'Downloading'));
      await api.download(
        job.resultUrl!,
        path,
        cancel: cancel,
        onProgress: (p) => put(c.copyWith(status: 'downloading', progress: 0.9 + 0.1 * p), save: false),
      );
      final size = await File(path).length();
      if (job.resultBytes != null && size != job.resultBytes) {
        await _deleteFile(path);
        throw const FileSystemException('The download was incomplete.');
      }
      // A file the phone can't read is never put in the edit.
      final ClipInfo info;
      try {
        info = await ref.read(mediaEngineProvider).probe(path);
      } on Object {
        await _deleteFile(path);
        throw const FileSystemException('The sharpened video could not be read.');
      }
      await put(
        EnhancedClip(
          clipId: c.clipId,
          status: 'ready',
          progress: 1,
          message: job.isDemo ? 'Demo (not AI)' : 'Sharpened',
          path: path,
          offsetS: c.offsetS,
          endS: c.endS,
          jobId: job.id,
          width: c.width,
          height: c.height,
          durationS: info.durationMs / 1000,
        ),
      );
      unawaited(_dropServerJob(api, job.id)); // the phone has it: the server copy goes now
    } on Object catch (e) {
      if (cancel.isCancelled) return;
      await put(c.copyWith(status: 'failed', message: 'Download failed: ${_message(e)}', retryable: true));
    } finally {
      _cancels.remove(c.clipId);
    }
  }

  /// Stops the clip's job wherever it is and removes what it left on the server and the phone.
  Future<void> cancel(String clipId) async {
    _cancels.remove(clipId)?.cancel();
    final id = state[clipId]?.jobId;
    await forget(clipId);
    if (id != null) await _dropServerJob(ref.read(enhanceApiProvider), id);
  }

  /// Back to the original picture for this clip (the AI picture is deleted).
  Future<void> remove(String clipId) => cancel(clipId);

  static Future<void> _dropServerJob(EnhanceApi api, String id) async {
    try {
      await api.cancel(id);
      await api.delete(id);
    } on Object {
      // Offline: the server deletes it within a day anyway.
    }
  }

  static String _message(Object e) => switch (e) {
    ApiException(:final message) => message,
    FileSystemException(:final message) => message,
    PlatformException(:final message?) => message,
    _ when '$e'.contains('NO_SPACE') => 'Not enough free space on the phone.',
    _ => "Couldn't sharpen this clip. Try again.",
  };
}

final enhanceProvider = NotifierProvider.family<EnhanceController, ProjectEnhancements, String>(EnhanceController.new);
