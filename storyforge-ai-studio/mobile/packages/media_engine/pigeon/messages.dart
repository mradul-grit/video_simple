import 'package:pigeon/pigeon.dart';

// Interface between Dart and the native media engine.
// After editing, regenerate with:  dart run pigeon --input pigeon/messages.dart

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'media_engine',
    dartOut: 'lib/src/messages.g.dart',
    kotlinOut: 'android/src/main/kotlin/dev/storyforge/media_engine/Messages.g.kt',
    kotlinOptions: KotlinOptions(package: 'dev.storyforge.media_engine'),
    swiftOut: 'ios/media_engine/Sources/media_engine/Messages.g.swift',
  ),
)
/// Facts about one source clip.
class ClipInfo {
  ClipInfo({
    required this.uri,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.rotation,
    required this.fps,
    required this.hasAudio,
    required this.isHdr,
  });

  String uri;
  int durationMs;

  /// Encoded size, before rotation.
  int width;
  int height;

  /// Degrees clockwise the frames must be rotated for display (0, 90, 180, 270).
  int rotation;
  double fps;
  bool hasAudio;
  bool isHdr;

  /// Recording time in milliseconds since the epoch, when known.
  int? createdAtMs;
  String? displayName;
  int? sizeBytes;
}

@HostApi()
abstract class MediaEngineHostApi {
  /// Reads clip facts. Accepts content:// URIs and absolute file paths.
  @async
  ClipInfo probe(String uri);

  /// Keeps read access to a picker URI across app restarts. False when the URI
  /// does not support persistable permission (the app then needs a re-pick later).
  bool takePersistablePermission(String uri);

  /// Writes the clip's audio as 48 kHz mono AAC (~96 kbps) in an MP4 container to
  /// [outPath]. Progress arrives through [MediaEngineFlutterApi.onProgress] with [taskId].
  @async
  String extractAudio(String uri, String outPath, String taskId);

  /// Writes [count] evenly spaced JPEG thumbnails, longest side [maxSize] px, into
  /// [outDir]. Returns their paths in time order.
  @async
  List<String> thumbnails(String uri, int count, int maxSize, String outDir);

  /// Cancels a running task. No-op if it already finished.
  void cancel(String taskId);
}

@FlutterApi()
abstract class MediaEngineFlutterApi {
  /// [progress] is 0..1.
  void onProgress(String taskId, double progress);
}
