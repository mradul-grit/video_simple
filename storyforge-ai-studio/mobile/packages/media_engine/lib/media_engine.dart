/// Native media engine: probing, audio extraction and thumbnails (Android: Media3).
library;

import 'dart:async';

import 'src/messages.g.dart';

export 'src/messages.g.dart' show ClipInfo;

/// Thin Dart facade over the Pigeon host API. Progress for long tasks is
/// delivered through the `onProgress` callback of each call.
class MediaEngine {
  MediaEngine({MediaEngineHostApi? api}) : _api = api ?? MediaEngineHostApi() {
    _ProgressRouter.ensure();
  }

  final MediaEngineHostApi _api;
  static int _next = 0;

  Future<ClipInfo> probe(String uri) => _api.probe(uri);

  Future<bool> takePersistablePermission(String uri) => _api.takePersistablePermission(uri);

  /// A fresh id for a cancellable task.
  static String newTaskId() => 'task_${DateTime.now().microsecondsSinceEpoch}_${_next++}';

  /// 48 kHz mono AAC in an MP4 container, for cloud analysis. Pass [taskId] to be
  /// able to [cancel] it; a cancelled call throws a PlatformException with code CANCELLED.
  Future<String> extractAudio(String uri, String outPath, {String? taskId, void Function(double)? onProgress}) =>
      _withProgress(taskId ?? newTaskId(), (id) => _api.extractAudio(uri, outPath, id), onProgress);

  Future<List<String>> thumbnails(String uri, {required String outDir, int count = 1, int maxSize = 320}) =>
      _api.thumbnails(uri, count, maxSize, outDir);

  Future<void> cancel(String taskId) => _api.cancel(taskId);

  Future<T> _withProgress<T>(String id, Future<T> Function(String id) run, void Function(double)? onProgress) async {
    if (onProgress != null) _ProgressRouter.listeners[id] = onProgress;
    try {
      return await run(id);
    } finally {
      _ProgressRouter.listeners.remove(id);
    }
  }
}

class _ProgressRouter implements MediaEngineFlutterApi {
  static final listeners = <String, void Function(double)>{};
  static bool _set = false;

  static void ensure() {
    if (_set) return;
    _set = true;
    MediaEngineFlutterApi.setUp(_ProgressRouter());
  }

  @override
  void onProgress(String taskId, double progress) => listeners[taskId]?.call(progress);
}
