import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports
import 'package:media_engine/src/messages.g.dart' show MediaEngineHostApi, StyleMeasurement;
import 'package:storyforge_mobile/app/app.dart';
import 'package:storyforge_mobile/core/api_client.dart';
import 'package:storyforge_mobile/core/cloud_auth.dart';
import 'package:storyforge_mobile/core/models.dart';
import 'package:storyforge_mobile/core/providers.dart';
import 'package:storyforge_mobile/core/db/app_database.dart';
import 'package:storyforge_mobile/core/db/db_providers.dart';
import 'package:storyforge_mobile/core/device_storage.dart';
import 'package:storyforge_mobile/core/server_address.dart';
import 'package:storyforge_mobile/features/editor/autosave.dart';
import 'package:storyforge_mobile/features/projects/project_screen.dart';
import 'package:storyforge_mobile/shared/signed_video.dart';

export 'package:storyforge_mobile/core/server_address.dart' show MemoryServerAddressStore;

class MemoryTokenStore implements TokenStore {
  MemoryTokenStore([this.token]);
  String? token;
  @override
  Future<String?> read() async => token;
  @override
  Future<void> write(String t) async => token = t;
  @override
  Future<void> clear() async => token = null;
}

final _now = DateTime.utc(2026, 11, 16, 10);

Project project(String id, String title) =>
    Project(id: id, title: title, languagePreference: 'auto', outputPreset: 'reels', createdAt: _now, updatedAt: _now);

SystemInfo fakeSystemInfo({bool demo = true, String env = 'development', CloudAuthConfig? cloud}) => SystemInfo(
  cloudAuth: cloud,
  environment: env,
  maxUploadBytes: 100 * 1024 * 1024,
  maxDurationSeconds: 900,
  acceptedContentTypes: const ['video/mp4', 'video/quicktime'],
  retentionDays: 7,
  transcriptionProvider: demo ? 'mock' : 'faster_whisper',
  languageModelProvider: demo ? 'mock' : 'ollama',
  demoMode: demo,
);

const fakeCloudConfig = CloudAuthConfig(url: 'https://test.supabase.co', publishableKey: 'sb_publishable_test');

/// Email-link accounts without Supabase. [openLink] plays the user tapping the emailed link.
class FakeCloudAuth implements CloudAuth {
  FakeCloudAuth({this.token, this.email});
  final _tokens = StreamController<String?>.broadcast();
  String? token;
  @override
  String? email;
  final sentLinks = <String>[];
  CloudAuthException? sendError;
  int signOuts = 0;

  /// Accounts made with a password: email -> password.
  final passwords = <String, String>{};
  CloudAuthException? passwordError;

  void openLink(String accessToken) {
    token = accessToken;
    email = sentLinks.last;
    _tokens.add(accessToken);
  }

  void refresh(String accessToken) {
    token = accessToken;
    _tokens.add(accessToken);
  }

  @override
  Future<String?> restore() async => token;
  @override
  Future<String?> freshToken({bool force = false}) async => token;
  @override
  Future<void> sendLink(CloudAuthConfig config, String email) async {
    if (sendError != null) throw sendError!;
    sentLinks.add(email);
  }

  @override
  Future<void> signInWithPassword(CloudAuthConfig config, String email, String password, {bool create = false}) async {
    if (passwordError != null) throw passwordError!;
    if (create) {
      if (passwords.containsKey(email)) throw const CloudAuthException('There is already an account with this email.');
      passwords[email] = password;
    } else if (passwords[email] != password) {
      throw const CloudAuthException('Wrong email or password.');
    }
    token = 'pw-token-$email';
    this.email = email;
    _tokens.add(token);
  }

  @override
  Stream<String?> get tokens => _tokens.stream;
  @override
  String? get accessToken => token;
  @override
  Future<void> signOut() async {
    signOuts++;
    token = null;
    _tokens.add(null);
  }
}

/// In-memory backend with call recording. Jobs complete immediately.
class FakeApi implements StoryForgeApi {
  FakeApi({SystemInfo? info}) : info = info ?? fakeSystemInfo();

  SystemInfo info;
  String? token;
  final projects = <Project>[];
  final media = <String, List<MediaAsset>>{};
  final analysis = <String, AnalysisResult>{};
  final exports = <String, List<RenderJob>>{};
  final reviewed = <String, bool>{};
  final savedManifests = <Map<String, dynamic>>[];
  final uploads = <String>[];
  int manifestVersion = 0;
  String validationResult = 'completed';

  @override
  void setToken(String? t) => token = t;

  @override
  Future<SystemInfo> systemInfo() async => info;

  @override
  Future<String> devLogin(String email) async => 'token-for-$email';
  int accountDeletes = 0;
  final feedback = <Map<String, String?>>[];
  ApiException? feedbackError;

  @override
  Future<String> sendFeedback({
    required String category,
    required String message,
    String? appVersion,
    String? device,
    String? log,
  }) async {
    if (feedbackError != null) throw feedbackError!;
    feedback.add({'category': category, 'message': message, 'appVersion': appVersion, 'device': device, 'log': log});
    return 'fb-${feedback.length}';
  }

  ApiException? deleteAccountError;
  @override
  Future<void> deleteAccount() async {
    if (deleteAccountError != null) throw deleteAccountError!;
    accountDeletes++;
    projects.clear();
  }

  @override
  Future<List<Project>> listProjects() async => List.of(projects);

  @override
  Future<Project> createProject({required String title, required String language, required String preset}) async {
    final p = project('p${projects.length + 1}', title);
    projects.add(p);
    return p;
  }

  @override
  Future<Project> getProject(String id) async => projects.firstWhere((p) => p.id == id);

  @override
  Future<void> deleteProject(String id) async => projects.removeWhere((p) => p.id == id);

  @override
  Future<List<MediaAsset>> listMedia(String projectId) async => media[projectId] ?? [];

  @override
  Future<Uri> mediaPreviewUrl(String projectId, String mediaId) async => Uri.parse('http://test/preview');

  @override
  Future<JobStatus> uploadVideo({
    required String projectId,
    required String filePath,
    required String fileName,
    required int sizeBytes,
    required String contentType,
    required void Function(double fraction) onProgress,
    CancelToken? cancelToken,
  }) async {
    uploads.add('$fileName:$contentType');
    onProgress(0.5);
    onProgress(1);
    if (validationResult == 'completed') {
      media[projectId] = [
        MediaAsset(
          id: 'm1',
          status: 'ready',
          originalFilename: fileName,
          fileSizeBytes: sizeBytes,
          durationSeconds: 20,
          width: 1080,
          height: 1920,
          hasAudio: true,
        ),
      ];
    }
    return JobStatus(id: 'upload-job', status: 'queued', progress: 0);
  }

  @override
  Future<JobStatus> getJob(String jobId) async => JobStatus(
    id: jobId,
    status: jobId == 'upload-job' ? validationResult : 'completed',
    progress: 100,
    message: validationResult == 'completed' ? null : 'File signature does not match a supported video format.',
  );

  @override
  Future<JobStatus> startAnalysis(String projectId, {required String idempotencyKey}) async =>
      JobStatus(id: 'analysis-job', status: 'queued', progress: 0);

  final retried = <String>[];

  /// Called by retryJob; lets a test decide what the analysis looks like after a retry.
  void Function(String jobId)? onRetry;

  @override
  Future<JobStatus> retryJob(String jobId) async {
    retried.add(jobId);
    onRetry?.call(jobId);
    return JobStatus(id: jobId, status: 'queued', progress: 0);
  }

  @override
  Future<AnalysisResult> getAnalysis(String projectId) async =>
      analysis[projectId] ?? AnalysisResult(segments: [], cuts: [], captions: []);

  /// Cut bounds sent with reviews (cutId -> [start, end]).
  final cutBounds = <String, List<double>>{};

  /// Caption PATCH bodies in order (captionId, text, accepted).
  final captionEdits = <(String, String?, bool?)>[];

  /// When set, edits fail with this status (null = network error).
  int? failEditsWith;
  bool failEdits = false;

  void _maybeFail() {
    if (failEdits) throw ApiException('offline', statusCode: failEditsWith);
  }

  @override
  Future<CutProposal> reviewCut(
    String projectId,
    String cutId, {
    required bool accepted,
    double? start,
    double? end,
  }) async {
    _maybeFail();
    reviewed[cutId] = accepted;
    if (start != null && end != null) cutBounds[cutId] = [start, end];
    final a = analysis[projectId]!;
    final c = a.cuts.firstWhere((c) => c.id == cutId);
    final updated = c.copyWith(accepted: accepted, start: start, end: end);
    // Like the real server: the stored proposal changes, so a later GET returns the edit.
    analysis[projectId] = AnalysisResult(
      segments: a.segments,
      cuts: [for (final x in a.cuts) x.id == cutId ? updated : x],
      captions: a.captions,
      language: a.language,
    );
    return updated;
  }

  @override
  Future<EditorialCaption> editCaption(String projectId, String captionId, {String? text, bool? accepted}) async {
    _maybeFail();
    captionEdits.add((captionId, text, accepted));
    final a = analysis[projectId]!;
    final c = a.captions.firstWhere((c) => c.id == captionId);
    final updated = EditorialCaption(
      id: c.id,
      start: c.start,
      end: c.end,
      text: c.originalText,
      editedText: text ?? c.editedText,
      segmentIds: c.segmentIds,
      lowConfidence: c.lowConfidence,
      accepted: accepted ?? c.accepted,
    );
    analysis[projectId] = AnalysisResult(
      segments: a.segments,
      cuts: a.cuts,
      captions: [for (final x in a.captions) x.id == captionId ? updated : x],
      language: a.language,
    );
    return updated;
  }

  @override
  Future<int> latestManifestVersion(String projectId) async => manifestVersion;

  @override
  Future<int> saveManifest(String projectId, Map<String, dynamic> manifest, {required int expectedVersion}) async {
    if (expectedVersion != manifestVersion) throw ApiException('conflict', statusCode: 409);
    savedManifests.add(manifest);
    return ++manifestVersion;
  }

  @override
  Future<RenderJob> startRender(String projectId, {required int manifestVersion, required String preset}) async {
    final job = RenderJob(
      id: 'r1',
      projectId: projectId,
      preset: preset,
      status: 'completed',
      progress: 100,
      createdAt: _now,
      sizeBytes: 2048000,
      durationSeconds: 18,
    );
    exports[projectId] = [job];
    return job;
  }

  @override
  Future<RenderJob> getRender(String renderId) async =>
      exports.values.expand((e) => e).firstWhere((r) => r.id == renderId);

  @override
  Future<List<RenderJob>> listExports(String projectId) async => exports[projectId] ?? [];

  @override
  Future<Uri> exportUrl(String renderId) async => Uri.parse('http://test/export');
}

/// Pump the full app (real router, theme and screens) on top of fakes.
Future<void> pumpApp(
  WidgetTester tester, {
  required FakeApi api,
  MemoryTokenStore? tokens,
  FakeCloudAuth? cloud,
  Future<VideoPick?> Function()? picker,
  MemoryDraftStore? drafts,
  MemoryServerAddressStore? servers,
  String? serverAddress = 'http://localhost:8000',
  StoryForgeApi Function(String address)? apiFor,
  VideoControllerFactory? videoFactory,
}) async {
  // 360 dp wide (small Android phone) catches horizontal overflow; tall so lazy lists stay built.
  tester.view.physicalSize = const Size(1080, 4800);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        // [apiFor] mirrors the real app: a different server address is a different client.
        if (apiFor != null)
          apiProvider.overrideWith((ref) => apiFor(ref.watch(apiBaseUrlProvider)))
        else
          apiProvider.overrideWithValue(api),
        tokenStoreProvider.overrideWithValue(tokens ?? MemoryTokenStore('existing-token')),
        cloudAuthProvider.overrideWithValue(cloud ?? FakeCloudAuth()),
        serverAddressStoreProvider.overrideWithValue(servers ?? MemoryServerAddressStore()),
        savedServerAddressProvider.overrideWithValue(serverAddress),
        // The native player is absent in widget tests: preview only with a fake player factory.
        videoPreviewEnabledProvider.overrideWithValue(videoFactory != null),
        if (videoFactory != null) videoControllerFactoryProvider.overrideWithValue(videoFactory),
        draftStoreProvider.overrideWithValue(drafts ?? MemoryDraftStore()),
        if (picker != null) videoPickerProvider.overrideWithValue(picker),
        // No real files in widget tests: phone storage reports fixed sizes and records calls.
        deviceStorageProvider.overrideWith((ref) => FakeDeviceStorage(ref.watch(databaseProvider))),
        // Local projects live in SQLite; tests use a fresh in-memory database.
        databaseProvider.overrideWith((ref) {
          final db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
          ref.onDispose(db.close);
          return db;
        }),
      ],
      child: const StoryForgeApp(),
    ),
  );
  await tester.pumpAndSettle();
}

/// Phone storage without files: fixed sizes; [removeAllProjects] still clears the database.
class FakeDeviceStorage extends DeviceStorage {
  FakeDeviceStorage(AppDatabase db) : super(db: db, supportDir: _none, tempDir: _none);

  static Future<Directory> _none() => throw UnsupportedError('no files in widget tests');

  int cacheClears = 0;
  int removals = 0;

  @override
  Future<StorageUsage> usage() async => const StorageUsage(projects: 3000000, exports: 12000000, cache: 500000);

  @override
  Future<void> clearCache() async => cacheClears++;

  @override
  Future<void> removeAllProjects() async {
    removals++;
    await db.transaction(() async {
      await db.delete(db.clips).go();
      await db.delete(db.editDocs).go();
      await db.delete(db.exports).go();
      await db.delete(db.projects).go();
    });
  }
}

/// Native media engine without a phone. Only [analyzeReference] is answered here: it returns
/// [measurement] (or throws [referenceError]) and records the Uris it was asked about. Wrap it in
/// `MediaEngine(api: FakeMediaEngineHost())`. Other calls fail loudly, so a test that needs one
/// must override it.
class FakeMediaEngineHost extends MediaEngineHostApi {
  FakeMediaEngineHost({StyleMeasurement? measurement}) : measurement = measurement ?? fakeStyleMeasurement();

  StyleMeasurement measurement;

  /// When set, [analyzeReference] throws it (for example `PlatformException(code: 'REF_UNREADABLE')`).
  Object? referenceError;
  final List<String> analyzedUris = [];

  @override
  Future<StyleMeasurement> analyzeReference(String uri, String taskId) async {
    analyzedUris.add(uri);
    final error = referenceError;
    if (error != null) throw error;
    return measurement;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FakeMediaEngineHost: ${invocation.memberName} is not faked');
}

/// A 30 s vertical reference with every optional measure missing (nothing found yet).
StyleMeasurement fakeStyleMeasurement({
  double durationS = 30,
  String shapeClass = 'vertical',
  bool tooFewShotBoundaries = true,
}) => StyleMeasurement(
  durationS: durationS,
  shapeClass: shapeClass,
  shotCount: 0,
  avgShotLengthS: 0,
  framingClass: 'fill',
  hasSubtitles: false,
  hasHeadline: false,
  hasKeyPointText: false,
  pictureRatePerMin: 0,
  hasMusic: false,
  brightness: 0,
  contrast: 0,
  saturation: 0,
  warmth: 0,
  notMatchedKinds: const [],
  noFaceFound: true,
  noSpeechFound: true,
  noAudioTrack: true,
  tooFewShotBoundaries: tooFewShotBoundaries,
  transitions: const [],
);
