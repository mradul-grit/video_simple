import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_engine/media_engine.dart';
// ignore: implementation_imports
import 'package:media_engine/src/messages.g.dart' show MediaEngineHostApi;
import 'package:storyforge_mobile/core/api_client.dart';
import 'package:storyforge_mobile/core/db/app_database.dart';
import 'package:storyforge_mobile/core/db/db_providers.dart';
import 'package:storyforge_mobile/core/db/local_projects.dart';
import 'package:storyforge_mobile/core/models.dart';
import 'package:storyforge_mobile/features/edit/edit_controller.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';
import 'package:storyforge_mobile/features/enhance/enhance_advisor.dart';
import 'package:storyforge_mobile/features/enhance/enhance_api.dart';
import 'package:storyforge_mobile/features/enhance/enhance_controller.dart';
import 'package:storyforge_mobile/features/enhance/enhance_models.dart';
import 'package:storyforge_mobile/features/projects/clip_importer.dart';
import 'package:storyforge_mobile/features/projects/output_format.dart';

const _limits = EnhanceLimits(available: true, demo: false, maxSeconds: 300, maxMinutesPerDay: 20);

ClipAdvice _advise({
  int w = 478,
  int h = 850,
  double fps = 30,
  double dur = 60,
  int? bytes,
  double used = 20,
  String network = 'wifi',
  EnhanceLimits? limits = _limits,
  int planW = 1080,
  int planH = 1920,
}) => adviseAi(
  limits: limits,
  network: network,
  isImage: false,
  displayW: w,
  displayH: h,
  fps: fps,
  clipDurationS: dur,
  sizeBytes: bytes ?? (1.46e6 / 8 * dur).round(), // the WhatsApp clip: 1.46 Mbit/s
  usedS: used,
  planW: planW,
  planH: planH,
);

/// Native side: the lossless cut writes a file and reports where it really starts.
class _Host extends MediaEngineHostApi {
  int cuts = 0;
  bool unreadable = false;
  @override
  Future<VideoCutResult> cutVideoTrack(String uri, int startMs, int endMs, String outPath) async {
    cuts++;
    await File(outPath).writeAsBytes(List.filled(4000, 7));
    // The key frame before the asked start.
    final start = (startMs ~/ 1000) * 1000;
    // Key frames are rarely on a whole millisecond: 1/3 ms past it here, like a 30 fps clip.
    return VideoCutResult(
      path: outPath,
      startMs: start,
      startUs: start * 1000 + 333,
      durationMs: endMs - start,
      frames: 90,
      bytes: 4000,
    );
  }

  @override
  Future<ClipInfo> probe(String uri) async {
    if (unreadable) throw Exception('not a video');
    return ClipInfo(
      uri: uri,
      durationMs: 19567,
      width: 1080,
      height: 1920,
      rotation: 0,
      fps: 30,
      hasAudio: false,
      isHdr: false,
    );
  }

  @override
  Future<DeviceProfile> deviceProfile() async => DeviceProfile(
    ramMb: 4000,
    lowRam: false,
    sdk: 34,
    model: 'test',
    encodes2k: true,
    encodes4k: false,
    network: 'wifi',
  );
}

class _Api extends EnhanceApi {
  _Api() : super(baseUrl: 'http://x', token: () => 't');

  final calls = <String>[];
  var status = 'running';
  var polls = 0;
  bool failUpload = false;
  String? failMessage;
  int resultBytes = 1234;
  int? downloadBytes; // what really arrives (null: all of it)

  EnhanceJob _job({String? s}) => EnhanceJob(
    id: 'j1',
    status: s ?? status,
    progress: 50,
    message: failMessage ?? 'Sharpening part 1 of 2',
    retryable: true,
    uploadUrl: '/up',
    resultUrl: '/res',
    resultBytes: resultBytes,
  );

  @override
  Future<EnhanceJob> create({
    required String projectId,
    required String clipId,
    required double durationS,
    required int videoBytes,
    required int outW,
    required int outH,
    required String strength,
  }) async {
    calls.add('create $clipId ${durationS.toStringAsFixed(1)} $videoBytes ${outW}x$outH $strength');
    return _job(s: 'awaiting_upload');
  }

  @override
  Future<void> upload(String uploadUrl, String path, {void Function(double)? onProgress, CancelToken? cancel}) async {
    calls.add('upload ${File(path).lengthSync()}');
    if (failUpload) throw ApiException("Can't reach the StoryForge server.", isConnection: true);
    onProgress?.call(1);
  }

  @override
  Future<EnhanceJob> start(String id) async {
    calls.add('start');
    return _job(s: 'queued');
  }

  @override
  Future<EnhanceJob> get(String id) async {
    polls++;
    if (polls >= 3 && status == 'running') status = 'completed';
    return _job();
  }

  @override
  Future<void> cancel(String id) async => calls.add('cancel');

  @override
  Future<void> delete(String id) async => calls.add('delete');

  @override
  Future<void> download(
    String signedPath,
    String toPath, {
    void Function(double)? onProgress,
    CancelToken? cancel,
  }) async {
    calls.add('download');
    await File(toPath).writeAsBytes(List.filled(downloadBytes ?? resultBytes, 1));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EnhanceController.pollEvery = const Duration(milliseconds: 20);

  group('advisor', () {
    test('low-resolution WhatsApp clip: recommended, covers the 1080x1920 frame', () {
      final a = _advise();
      expect(a.advice, AiAdvice.recommended);
      expect(a.reason, contains('Low resolution (478\u00d7850)'));
      expect((a.outW, a.outH), (1080, 1920));
      expect(a.uploadBytes, closeTo(1.46e6 / 8 * 20, 1000)); // only the part the edit uses
    });

    test('a well-recorded 1080p clip needs no AI', () {
      final a = _advise(w: 1080, h: 1920, bytes: (17e6 / 8 * 60).round());
      expect(a.advice, AiAdvice.notNeeded);
      expect(a.canRun, isFalse);
    });

    test('a heavily compressed 1080p clip is recommended', () {
      final a = _advise(w: 1080, h: 1920, bytes: (2e6 / 8 * 60).round());
      expect(a.advice, AiAdvice.recommended);
      expect(a.reason, contains('compressed'));
    });

    test('720p at a normal bitrate is optional; 4K never goes to the cloud', () {
      expect(_advise(w: 720, h: 1280, bytes: (8e6 / 8 * 60).round()).advice, AiAdvice.optional);
      expect(_advise(w: 2160, h: 3840).advice, AiAdvice.notNeeded);
    });

    test('a landscape clip filling a vertical frame is sized to cover it, at most 2K', () {
      final a = _advise(w: 1280, h: 720, bytes: (1e6 / 8 * 60).round());
      expect(a.outW * a.outH, lessThanOrEqualTo(2560 * 1440));
      expect(a.outW / a.outH, closeTo(1280 / 720, 0.01));
      expect(a.outH, greaterThan(720));
    });

    test('HDR clips stay on the phone (the cloud model is 8-bit SDR)', () {
      final a = adviseAi(
        limits: _limits,
        network: 'wifi',
        isImage: false,
        isHdr: true,
        displayW: 720,
        displayH: 1280,
        fps: 30,
        clipDurationS: 10,
        sizeBytes: 1000,
        usedS: 5,
        planW: 1080,
        planH: 1920,
      );
      expect(a.advice, AiAdvice.notNeeded);
    });

    test('unavailable: no server support, offline, too long', () {
      expect(_advise(limits: null).advice, AiAdvice.unavailable);
      expect(_advise(network: 'none').advice, AiAdvice.unavailable);
      final long = _advise(used: 400);
      expect(long.advice, AiAdvice.unavailable);
      expect(long.reason, contains('5 minutes'));
    });
  });

  test('export size follows the chosen quality and the encoder limit', () {
    const base = (width: 1080, height: 1920);
    expect(scaledOutput(base, 0), base);
    expect(scaledOutput(base, 1440), (width: 1440, height: 2560));
    expect(scaledOutput(base, 2160, maxShort: 1440), (width: 1440, height: 2560));
    expect(scaledOutput((width: 1280, height: 720), 2160), (width: 3840, height: 2160));
  });

  test('plan: enhance level and the AI picture with its offset; the sound stays the original', () {
    final plan = buildRenderPlan(
      projectId: 'p',
      clips: const [
        PlanClip(
          id: 'c1',
          uri: '/orig.mp4',
          durationS: 10,
          width: 478,
          height: 850,
          videoUri: '/ai.mp4',
          videoOffsetS: 2.0333333333,
          videoDurationS: 0.9666666,
        ),
      ],
      suggestions: const [],
      settings: const PlanSettings(enhance: 'natural'),
    );
    final src = (plan.json['sources']! as List).single as Map;
    expect(src['uri'], '/orig.mp4');
    // To the microsecond (milliseconds would move a frame across a cut that falls on a frame time).
    expect(src['video'], {'uri': '/ai.mp4', 'offset_s': 2.033333, 'duration_s': 0.966667});
    expect(plan.json['enhance'], {'level': 'natural'});
    expect(usedRanges(plan)['c1'], (start: 0.0, end: 10.0));
    final off = buildRenderPlan(
      projectId: 'p',
      clips: const [PlanClip(id: 'c1', uri: '/o', durationS: 4, width: 2, height: 2)],
      suggestions: const [],
    );
    expect(off.json['enhance'], isNull);
  });

  group('cloud flow', () {
    late Directory root;
    late AppDatabase db;
    late _Api api;
    late _Host host;

    setUp(() {
      root = Directory.systemTemp.createTempSync('sf_enh_');
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      api = _Api();
      host = _Host();
    });
    tearDown(() async {
      // Background writes (index, downloads) may still be finishing.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await db.close();
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows: a file still open for a moment; the temp folder is cleaned later.
      }
    });

    ProviderContainer container() {
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          projectsDirProvider.overrideWithValue(() async => root),
          enhanceApiProvider.overrideWithValue(api),
          mediaEngineProvider.overrideWithValue(MediaEngine(api: host)),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    Future<ClipRow> project(ProviderContainer c) async {
      await c
          .read(localProjectsRepoProvider)
          .create(
            id: 'p1',
            title: 'T',
            language: 'en',
            preset: 'reels',
            clips: const [
              ClipDraft(id: 'c1', uri: '/v.mp4', durationMs: 60000, width: 478, height: 850, sizeBytes: 11000000),
            ],
          );
      return (await c.read(localProjectsRepoProvider).clips('p1')).single;
    }

    Future<EnhancedClip?> waitFor(ProviderContainer c, bool Function(EnhancedClip? e) done) async {
      for (var i = 0; i < 1000 && !done(c.read(enhanceProvider('p1'))['c1']); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      return c.read(enhanceProvider('p1'))['c1'];
    }

    test('cut, upload, sharpen, download; the editor then plays the AI picture', () async {
      final c = container();
      final clip = await project(c);
      final sub = c.listen(enhanceProvider('p1'), (_, _) {});
      final ed = c.listen(editorProvider('p1'), (_, _) {});
      await c
          .read(enhanceProvider('p1').notifier)
          .start(clip: clip, usedStartS: 12.3, usedEndS: 30, outW: 1080, outH: 1920, strength: 'strong');
      final e = await waitFor(c, (e) => e?.ready ?? false);
      expect(e!.ready, isTrue);
      // The cut starts on the key frame before 11.8 s (11.000333 s, kept to the microsecond); the
      // picture covers 11.000333..30.500333 s and the file, measured after the download, is 19.567 s.
      expect(e.offsetS, closeTo(11.000333, 1e-9));
      expect(e.endS, closeTo(30.500333, 1e-9));
      expect(e.durationS, 19.567);
      expect(File(e.path!).lengthSync(), 1234);
      for (var i = 0; i < 50 && !api.calls.contains('delete'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(api.calls, [
        'create c1 19.6 4000 1080x1920 strong',
        'upload 4000',
        'start',
        'download',
        'cancel',
        'delete',
      ]);
      expect(
        root.listSync(recursive: true).whereType<File>().where((f) => f.path.contains('upload_')),
        isEmpty,
        reason: 'the upload copy is deleted',
      );
      // The editor: the whole clip (0..60 s) is used, which the picture does not cover -> original.
      for (var i = 0; i < 50 && c.read(editorProvider('p1')).plan == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      var src = (c.read(editorProvider('p1')).plan!.json['sources']! as List).single as Map;
      expect(src['video'], isNull, reason: 'a picture that does not cover the edit is not used');
      // A picture that covers it is used, and switching AI off shows the original again.
      await c
          .read(enhanceProvider('p1').notifier)
          .put(
            EnhancedClip(clipId: 'c1', status: 'ready', path: e.path, offsetS: 0, endS: 60, width: 1080, height: 1920),
          );
      src = (c.read(editorProvider('p1')).plan!.json['sources']! as List).single as Map;
      expect(src['video'], {'uri': e.path, 'offset_s': 0.0, 'duration_s': 60.1});
      c.read(editorProvider('p1').notifier).update((s) => s.copyWith(aiEnhance: false));
      src = (c.read(editorProvider('p1')).plan!.json['sources']! as List).single as Map;
      expect(src['video'], isNull);
      // Comparing shows the original too, without changing the settings.
      c.read(editorProvider('p1').notifier).update((s) => s.copyWith(aiEnhance: true, enhance: EnhanceLevel.natural));
      c.read(editorProvider('p1').notifier).setCompare(true);
      var plan = c.read(editorProvider('p1')).plan!.json;
      expect(plan['enhance'], isNull);
      expect(((plan['sources']! as List).single as Map)['video'], isNull);
      c.read(editorProvider('p1').notifier).setCompare(false);
      plan = c.read(editorProvider('p1')).plan!.json;
      expect(plan['enhance'], {'level': 'natural'});
      sub.close();
      ed.close();
    });

    test('a failed upload can be retried; cancel removes everything', () async {
      final c = container();
      final clip = await project(c);
      final sub = c.listen(enhanceProvider('p1'), (_, _) {});
      api.failUpload = true;
      final ctl = c.read(enhanceProvider('p1').notifier);
      await ctl.start(clip: clip, usedStartS: 0, usedEndS: 10, outW: 1080, outH: 1920, strength: 'natural');
      final failed = c.read(enhanceProvider('p1'))['c1']!;
      expect(failed.status, 'failed');
      expect(failed.retryable, isTrue);
      expect(failed.message, contains("Can't reach"));
      expect(api.calls, contains('delete'), reason: 'the half-made server job is removed');
      api
        ..failUpload = false
        ..calls.clear();
      api.status = 'queued'; // the GPU never gets to it: the user cancels
      await ctl.start(clip: clip, usedStartS: 0, usedEndS: 10, outW: 1080, outH: 1920, strength: 'natural');
      expect(c.read(enhanceProvider('p1'))['c1']!.busy, isTrue);
      await ctl.cancel('c1');
      expect(c.read(enhanceProvider('p1'))['c1'], isNull);
      expect(
        api.calls,
        containsAllInOrder(['create c1 10.6 4000 1080x1920 natural', 'upload 4000', 'start', 'cancel', 'delete']),
      );
      sub.close();
    });

    test('a server failure is shown with its reason', () async {
      final c = container();
      final clip = await project(c);
      final sub = c.listen(enhanceProvider('p1'), (_, _) {});
      api
        ..status = 'failed'
        ..failMessage = 'This clip is already sharp enough (above 1080p).';
      await c
          .read(enhanceProvider('p1').notifier)
          .start(clip: clip, usedStartS: 0, usedEndS: 5, outW: 1080, outH: 1920, strength: 'natural');
      final e = await waitFor(c, (e) => e?.status == 'failed');
      expect(e!.message, 'This clip is already sharp enough (above 1080p).');
      sub.close();
    });

    test('after a restart: a running job is followed again, an interrupted upload is not', () async {
      final c = container();
      await project(c);
      final dir = Directory('${root.path}/p1/enhance')..createSync(recursive: true);
      File('${dir.path}/index.json').writeAsStringSync(
        '{"clips": {"c1": {"clip_id": "c1", "status": "running", "job_id": "j1", "offset_s": 0, "end_s": 20, "width": 1080, "height": 1920},'
        ' "c2": {"clip_id": "c2", "status": "uploading", "job_id": "j2"}}}',
      );
      final sub = c.listen(enhanceProvider('p1'), (_, _) {});
      final e = await waitFor(c, (e) => e?.ready ?? false);
      expect(e!.ready, isTrue);
      expect(c.read(enhanceProvider('p1'))['c2']!.status, 'failed');
      expect(c.read(enhanceProvider('p1'))['c2']!.retryable, isTrue);
      sub.close();
    });

    test('a download the phone cannot read is refused and deleted', () async {
      final c = container();
      final clip = await project(c);
      final sub = c.listen(enhanceProvider('p1'), (_, _) {});
      host.unreadable = true;
      await c
          .read(enhanceProvider('p1').notifier)
          .start(clip: clip, usedStartS: 0, usedEndS: 5, outW: 1080, outH: 1920, strength: 'natural');
      final e = await waitFor(c, (e) => e?.status == 'failed' || (e?.ready ?? false));
      expect(e!.status, 'failed');
      expect(e.message, contains('could not be read'));
      expect(root.listSync(recursive: true).whereType<File>().where((f) => f.path.contains('clip_c1_')), isEmpty);
      sub.close();
    });

    test('a short download is refused, not used', () async {
      final c = container();
      final clip = await project(c);
      final sub = c.listen(enhanceProvider('p1'), (_, _) {});
      api.downloadBytes = 999; // the connection drops: less than the server sent
      await c
          .read(enhanceProvider('p1').notifier)
          .start(clip: clip, usedStartS: 0, usedEndS: 5, outW: 1080, outH: 1920, strength: 'natural');
      final e = await waitFor(c, (e) => e?.status == 'failed' || (e?.ready ?? false));
      expect(e!.status, 'failed');
      expect(e.message, contains('incomplete'));
      sub.close();
    });
  });

  test('export sizes offered follow the phone encoder', () {
    expect(maxShortSide(null), 1080);
    expect(
      maxShortSide(
        DeviceProfile(ramMb: 1, lowRam: true, sdk: 30, model: 'm', encodes2k: true, encodes4k: false, network: 'wifi'),
      ),
      1440,
    );
    expect(OutputQuality.p2160.shortSide > maxShortSide(null), isTrue);
  });
}
