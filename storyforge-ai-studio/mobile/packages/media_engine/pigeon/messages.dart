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

  /// A still photo (see [MediaEngineHostApi.importPhoto]); [durationMs] is how long it shows.
  bool? isImage;
}

/// Median face position in a clip, as fractions of the displayed frame.
class FaceInfo {
  FaceInfo({
    required this.found,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.samples,
    required this.hits,
  });

  bool found;
  double x;
  double y;
  double w;
  double h;
  int samples;
  int hits;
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

  /// Copies a gallery photo to [outPath] as an upright JPEG, longest side at most [maxSize] px,
  /// so the engine never decodes a huge original. Returns its facts with isImage = true and a
  /// default on-screen time of 3 s.
  @async
  ClipInfo importPhoto(String uri, String outPath, int maxSize);

  /// Free bytes on the volume that holds [path].
  int freeBytes(String path);

  /// Copies the video or file behind a content:// URI into app storage at [outPath] (for picks
  /// whose access ends with the picker). Fails with NO_SPACE when the phone has no room.
  @async
  String copyToApp(String uri, String outPath);

  /// Cancels a running task. No-op if it already finished.
  void cancel(String taskId);

  /// Finds the speaker's face on [samples] frames spread over the clip (on device).
  @async
  FaceInfo detectFace(String uri, int samples);

  // ---- Preview: one live preview at a time, drawn into a Flutter texture. ----

  /// Creates the preview and returns the texture id for `Texture(textureId: ...)`.
  /// [width] x [height] is the render size of the preview (smaller than the export).
  @async
  int createPreview(int width, int height);

  /// Sets the render plan (manifest v2 JSON). With [keepPosition] the playhead stays put
  /// (clamped to the new duration), otherwise it goes to the start.
  @async
  void setPlan(String planJson, bool keepPosition);

  void play();
  void pause();

  /// [outputMs] is on the output timeline (after cuts).
  void seekTo(int outputMs);
  void disposePreview();

  // ---- Export ----

  /// Renders the plan to an MP4 at [outPath] (H.264 High + AAC) and returns the path.
  /// Keeps running in the background through a foreground service. Progress arrives
  /// through [MediaEngineFlutterApi.onProgress] with [taskId]; [cancel] stops it.
  @async
  String exportPlan(String planJson, String outPath, String taskId);

  // ---- Leaving the app ----

  /// Copies the MP4 at [path] into the gallery (Movies/StoryForge). Returns its content:// URI.
  @async
  String saveToGallery(String path, String displayName);

  /// Opens the system share sheet for a gallery URI.
  void shareVideo(String uri, String title);

  /// True when Instagram is installed and accepts "Share to Reels".
  bool canShareToReels();

  /// Opens Instagram's Reels composer with the video. [appId] is the Meta app id.
  void shareToReels(String uri, String appId);
}

@FlutterApi()
abstract class MediaEngineFlutterApi {
  /// [progress] is 0..1.
  void onProgress(String taskId, double progress);

  /// Preview position/state, about 10 times a second while playing and on every change.
  void onPreviewState(int positionMs, int durationMs, bool playing, bool ended);

  void onPreviewError(String message);
}
