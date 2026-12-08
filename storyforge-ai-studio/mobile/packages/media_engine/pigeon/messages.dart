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

/// What this phone can do (for choosing how to enhance and how big to export).
class DeviceProfile {
  DeviceProfile({
    required this.ramMb,
    required this.lowRam,
    required this.sdk,
    required this.model,
    required this.encodes2k,
    required this.encodes4k,
    required this.network,
  });
  int ramMb;
  /// Android's own low-RAM flag (Go edition phones).
  bool lowRam;
  int sdk;
  String model;
  /// A hardware H.264 encoder takes 1440x2560 / 2160x3840 at 30 fps.
  bool encodes2k;
  bool encodes4k;
  /// "wifi" (unmetered), "cellular" (metered) or "none".
  String network;
}

/// The phone's battery right now (see [MediaEngineHostApi.batteryState]).
class BatteryState {
  BatteryState({required this.percent, required this.charging});
  /// 0 to 100, or -1 when the phone does not say.
  int percent;
  bool charging;
}

/// A lossless copy of a clip's video track (see [MediaEngineHostApi.cutVideoTrack]).
class VideoCutResult {
  VideoCutResult({
    required this.path,
    required this.startMs,
    required this.startUs,
    required this.durationMs,
    required this.frames,
    required this.bytes,
  });
  String path;
  /// Where the copy really starts in the clip (the key frame at or before the asked start).
  int startMs;
  /// The same, exact to the microsecond: the AI picture is placed with it, so cuts that fall on
  /// a frame time pick the same frame as the original.
  int startUs;
  int durationMs;
  int frames;
  int bytes;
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

/// One Shot_Boundary found in a reference video (see [MediaEngineHostApi.analyzeReference]).
class TransitionMeasurement {
  TransitionMeasurement({
    required this.boundaryTimeS,
    required this.kind,
    this.durationS,
  });

  double boundaryTimeS;

  /// hard_cut | cross_dissolve | fade_colour | zoom | slide_push | flash | other
  String kind;

  /// Null for a hard cut; seconds for a measured transition.
  double? durationS;
}

/// Numbers and categories measured on a reference video, on the phone. Nothing here holds the
/// video's pictures, sound or recognised text.
class StyleMeasurement {
  StyleMeasurement({
    required this.durationS,
    required this.shapeClass,
    required this.shotCount,
    required this.avgShotLengthS,
    required this.framingClass,
    required this.hasSubtitles,
    required this.hasHeadline,
    required this.hasKeyPointText,
    required this.pictureRatePerMin,
    required this.hasMusic,
    required this.brightness,
    required this.contrast,
    required this.saturation,
    required this.warmth,
    required this.notMatchedKinds,
    required this.noFaceFound,
    required this.noSpeechFound,
    required this.noAudioTrack,
    required this.tooFewShotBoundaries,
    required this.transitions,
    this.medianKeptPauseS,
    this.punchInRate,
    this.punchInStrength,
    this.faceX,
    this.faceY,
    this.subtitleWordsPerChunk,
    this.subtitleUppercase,
    this.subtitleBox,
    this.subtitleHasOutline,
    this.subtitleHighlightMode,
    this.subtitleEffect,
    this.subtitleHasGradient,
    this.subtitleHas3dDepth,
    this.subtitleHasSpeakerName,
    this.subtitleHasEmoji,
    this.subtitleTwoLanguageLines,
    this.subtitleFontClass,
    this.subtitleTextColor,
    this.subtitleHighlightColor,
    this.subtitleBackColor,
    this.subtitleCentreX,
    this.subtitleCentreY,
    this.subtitleTextHeightFrac,
    this.subtitleScript,
    this.headlineDurationS,
    this.medianPictureOnScreenS,
    this.pictureLayout,
    this.musicLevelDb,
    this.musicDuckClass,
    this.musicDuckDepthDb,
  });

  double durationS;

  /// vertical | portrait | square | landscape | other
  String shapeClass;
  int shotCount;
  double avgShotLengthS;

  /// Null: Not_Measured (no speech).
  double? medianKeptPauseS;

  /// Null: no speaker found.
  double? punchInRate;
  double? punchInStrength;

  /// fill | fit
  String framingClass;
  double? faceX;
  double? faceY;

  bool hasSubtitles;
  int? subtitleWordsPerChunk;
  bool? subtitleUppercase;

  /// none | block | bubble
  String? subtitleBox;
  bool? subtitleHasOutline;

  /// none | spoken | karaoke | keywords
  String? subtitleHighlightMode;

  /// Word-by-word reveal: none | pop | bounce | typewriter
  String? subtitleEffect;
  bool? subtitleHasGradient;
  bool? subtitleHas3dDepth;

  /// Gates the Speaker-Based preset.
  bool? subtitleHasSpeakerName;

  /// Gates the Emoji-Enhanced preset.
  bool? subtitleHasEmoji;

  /// Gates the Bilingual preset.
  bool? subtitleTwoLanguageLines;

  /// system | montserratBlack | luckiestGuy | bebasNeue | courierPrime
  String? subtitleFontClass;

  /// ARGB ints. "Back" is the outline, box or depth colour, whichever the nearest preset has.
  int? subtitleTextColor;
  int? subtitleHighlightColor;
  int? subtitleBackColor;
  double? subtitleCentreX;
  double? subtitleCentreY;
  double? subtitleTextHeightFrac;

  /// latin | devanagari | other; null when no subtitle text was found.
  String? subtitleScript;

  bool hasHeadline;
  double? headlineDurationS;
  bool hasKeyPointText;

  double pictureRatePerMin;
  double? medianPictureOnScreenS;

  /// full | card
  String? pictureLayout;

  bool hasMusic;

  /// Relative to speech, in dB.
  double? musicLevelDb;

  /// ducked | steady
  String? musicDuckClass;
  double? musicDuckDepthDb;

  /// Look_Measures over the speaker shots.
  double brightness;
  double contrast;
  double saturation;
  double warmth;

  /// transition | animated_text | camera_move | split_screen | sound_effect | moving_footage
  List<String> notMatchedKinds;

  bool noFaceFound;
  bool noSpeechFound;
  bool noAudioTrack;

  /// Fewer than 4 boundaries: the Transitions dimension is Not_Measured.
  bool tooFewShotBoundaries;

  /// One per detected Shot_Boundary (a hard cut or a transition kind).
  List<TransitionMeasurement> transitions;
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
  /// RAM, encoder limits and network of this phone.
  DeviceProfile deviceProfile();
  /// Battery charge and whether the phone is charging (for the low-battery warning before a
  /// reference analysis).
  BatteryState batteryState();
  /// Copies the video track of [uri] between [startMs] and [endMs] to an MP4 at [outPath] without
  /// re-encoding and without sound (for cloud enhancement: the sound never leaves the phone).
  @async
  VideoCutResult cutVideoTrack(String uri, int startMs, int endMs, String outPath);
  /// Copies the video or file behind a content:// URI into app storage at [outPath] (for picks
  /// whose access ends with the picker). Fails with NO_SPACE when the phone has no room.
  @async
  String copyToApp(String uri, String outPath);

  /// Cancels a running task. No-op if it already finished.
  void cancel(String taskId);

  /// Finds the speaker's face on [samples] frames spread over the clip (on device).
  @async
  FaceInfo detectFace(String uri, int samples);

  /// Measures a reference video on the phone. Progress arrives through
  /// [MediaEngineFlutterApi.onProgress] with [taskId]; [cancel] stops it. Throws
  /// FlutterError REF_UNREADABLE, REF_NO_VIDEO_TRACK, REF_OUT_OF_MEMORY, REF_TOO_WARM (the phone
  /// reached a severe heat level) or CANCELLED.
  @async
  StyleMeasurement analyzeReference(String uri, String taskId);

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

  /// Reference analysis progress with the stage name in plain words (for example "Listening to
  /// the sound"). [progress] is 0..1 within that stage. The name never holds the video's Uri or name.
  void onReferenceProgress(String taskId, String stage, double progress);

  /// Preview position/state, about 10 times a second while playing and on every change.
  void onPreviewState(int positionMs, int durationMs, bool playing, bool ended);

  void onPreviewError(String message);
}
