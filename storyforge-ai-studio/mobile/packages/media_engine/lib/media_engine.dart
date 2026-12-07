/// Native media engine: probing, audio extraction, thumbnails, live preview and export
/// (Android: Media3).
library;

import 'dart:async';

import 'src/messages.g.dart';

export 'src/messages.g.dart'
    show
        BatteryState,
        ClipInfo,
        DeviceProfile,
        FaceInfo,
        StyleMeasurement,
        TransitionMeasurement,
        VideoCutResult;

/// What the live preview is doing. [positionMs] and [durationMs] are on the output timeline.
class PreviewState {
  const PreviewState({
    required this.positionMs,
    required this.durationMs,
    required this.playing,
    required this.ended,
  });

  final int positionMs;
  final int durationMs;
  final bool playing;
  final bool ended;
}

/// Thin Dart facade over the Pigeon host API. Progress for long tasks is
/// delivered through the `onProgress` callback of each call.
class MediaEngine {
  MediaEngine({MediaEngineHostApi? api}) : _api = api ?? MediaEngineHostApi() {
    _Router.ensure();
  }

  final MediaEngineHostApi _api;
  static int _next = 0;

  Future<ClipInfo> probe(String uri) => _api.probe(uri);

  Future<int> freeBytes(String path) => _api.freeBytes(path);

  /// RAM, encoder limits (2K/4K) and network of this phone.
  Future<DeviceProfile> deviceProfile() => _api.deviceProfile();

  /// Battery charge (0 to 100, or -1 if unknown) and whether the phone is charging.
  Future<BatteryState> batteryState() => _api.batteryState();

  /// Lossless, sound-free copy of the video track between [startMs] and [endMs] (starts on the key frame before).
  Future<VideoCutResult> cutVideoTrack(
    String uri, {
    required int startMs,
    required int endMs,
    required String outPath,
  }) => _api.cutVideoTrack(uri, startMs, endMs, outPath);

  Future<String> copyToApp(String uri, String outPath) =>
      _api.copyToApp(uri, outPath);

  /// Copies a gallery photo to [outPath] (upright JPEG, longest side [maxSize]) and describes it
  /// as a clip: isImage true, shown for 3 s by default.
  Future<ClipInfo> importPhoto(
    String uri,
    String outPath, {
    int maxSize = 2560,
  }) => _api.importPhoto(uri, outPath, maxSize);

  Future<bool> takePersistablePermission(String uri) =>
      _api.takePersistablePermission(uri);

  /// A fresh id for a cancellable task.
  static String newTaskId() =>
      'task_${DateTime.now().microsecondsSinceEpoch}_${_next++}';

  /// 48 kHz mono AAC in an MP4 container, for cloud analysis. Pass [taskId] to be
  /// able to [cancel] it; a cancelled call throws a PlatformException with code CANCELLED.
  Future<String> extractAudio(
    String uri,
    String outPath, {
    String? taskId,
    void Function(double)? onProgress,
  }) => _withProgress(
    taskId ?? newTaskId(),
    (id) => _api.extractAudio(uri, outPath, id),
    onProgress,
  );

  Future<List<String>> thumbnails(
    String uri, {
    required String outDir,
    int count = 1,
    int maxSize = 320,
  }) => _api.thumbnails(uri, count, maxSize, outDir);

  Future<void> cancel(String taskId) => _api.cancel(taskId);

  /// Median face position over [samples] frames (fractions of the displayed frame).
  Future<FaceInfo> detectFace(String uri, {int samples = 8}) =>
      _api.detectFace(uri, samples);

  /// Measures a reference video on the phone. Pass [taskId] to be able to [cancel] it. Throws a
  /// PlatformException with code REF_UNREADABLE, REF_NO_VIDEO_TRACK, REF_OUT_OF_MEMORY,
  /// REF_TEMP_LIMIT, REF_TOO_WARM, REF_FAILED or CANCELLED. [onStage] gets the stage name in plain
  /// words and the fraction (0..1) within that stage, at least once a second.
  Future<StyleMeasurement> analyzeReference(
    String uri, {
    String? taskId,
    void Function(double)? onProgress,
    void Function(String stage, double progress)? onStage,
  }) async {
    final id = taskId ?? newTaskId();
    if (onStage != null) _Router.stageListeners[id] = onStage;
    try {
      return await _withProgress(
        id,
        (id) => _api.analyzeReference(uri, id),
        onProgress,
      );
    } finally {
      _Router.stageListeners.remove(id);
    }
  }

  // ---- Preview ----

  /// Position and play state of the live preview.
  Stream<PreviewState> get previewState => _Router.state.stream;

  /// Errors from the live preview (decoder failures and the like).
  Stream<String> get previewErrors => _Router.errors.stream;

  /// Creates the live preview and returns the texture id for `Texture(textureId: id)`.
  Future<int> createPreview({int width = 540, int height = 960}) =>
      _api.createPreview(width, height);

  /// Sets the render plan (manifest v2 JSON). [keepPosition] keeps the playhead where it is.
  Future<void> setPlan(String planJson, {bool keepPosition = true}) =>
      _api.setPlan(planJson, keepPosition);

  Future<void> play() => _api.play();
  Future<void> pause() => _api.pause();
  Future<void> seekTo(int outputMs) => _api.seekTo(outputMs);
  Future<void> disposePreview() => _api.disposePreview();

  // ---- Export ----

  /// Renders the plan to an H.264/AAC MP4 on the phone. Runs on in the background if the user
  /// leaves the app. Returns [outPath].
  Future<String> exportPlan(
    String planJson,
    String outPath, {
    String? taskId,
    void Function(double)? onProgress,
  }) => _withProgress(
    taskId ?? newTaskId(),
    (id) => _api.exportPlan(planJson, outPath, id),
    onProgress,
  );

  // ---- Leaving the app ----

  /// Copies an exported MP4 into the gallery (Movies/StoryForge). Returns its content:// URI.
  Future<String> saveToGallery(String path, {required String displayName}) =>
      _api.saveToGallery(path, displayName);

  /// System share sheet for a gallery URI.
  Future<void> shareVideo(String uri, {String title = 'Share video'}) =>
      _api.shareVideo(uri, title);

  Future<bool> canShareToReels() => _api.canShareToReels();

  /// Opens Instagram's Reels composer. Needs a Meta app id; videos must be 3-60 s.
  Future<void> shareToReels(String uri, {required String appId}) =>
      _api.shareToReels(uri, appId);

  Future<T> _withProgress<T>(
    String id,
    Future<T> Function(String id) run,
    void Function(double)? onProgress,
  ) async {
    if (onProgress != null) _Router.listeners[id] = onProgress;
    try {
      return await run(id);
    } finally {
      _Router.listeners.remove(id);
    }
  }
}

class _Router implements MediaEngineFlutterApi {
  static final listeners = <String, void Function(double)>{};
  static final stageListeners = <String, void Function(String, double)>{};
  static final state = StreamController<PreviewState>.broadcast();
  static final errors = StreamController<String>.broadcast();
  static bool _set = false;

  static void ensure() {
    if (_set) return;
    _set = true;
    MediaEngineFlutterApi.setUp(_Router());
  }

  @override
  void onProgress(String taskId, double progress) =>
      listeners[taskId]?.call(progress);

  @override
  void onReferenceProgress(String taskId, String stage, double progress) =>
      stageListeners[taskId]?.call(stage, progress);

  @override
  void onPreviewState(
    int positionMs,
    int durationMs,
    bool playing,
    bool ended,
  ) => state.add(
    PreviewState(
      positionMs: positionMs,
      durationMs: durationMs,
      playing: playing,
      ended: ended,
    ),
  );

  @override
  void onPreviewError(String message) => errors.add(message);
}
