import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/api_client.dart';
import 'package:storyforge_mobile/core/db/app_database.dart';
import 'package:storyforge_mobile/core/db/db_providers.dart';
import 'package:storyforge_mobile/core/db/local_projects.dart';
import 'package:storyforge_mobile/features/analysis/analysis_runner.dart';
import 'package:storyforge_mobile/features/dub/dub_api.dart';
import 'package:storyforge_mobile/features/dub/dub_controller.dart';
import 'package:storyforge_mobile/features/dub/my_voice_screen.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/suggestions.dart';
import 'package:storyforge_mobile/features/projects/clip_importer.dart';

class FakeDubApi extends DubApi {
  FakeDubApi() : super(baseUrl: 'http://test', token: () => 't');

  final calls = <String>[];
  var voiceStatus = 'ready';
  final voiceList = <VoiceProfile>[];
  var dubPolls = 0;

  VoiceProfile _v(String status) => VoiceProfile(
    id: 'v1',
    name: 'Priya',
    language: 'en',
    status: status,
    consentText: 'My name is Priya.',
    uploadUrl: '/api/v1/storage/upload/x',
    message: status == 'failed' ? 'We could not hear the consent sentence clearly.' : null,
  );

  @override
  Future<List<VoiceProfile>> voices() async => voiceList;
  @override
  Future<VoiceProfile> createVoice({
    required String name,
    required String language,
    required int recordingBytes,
  }) async {
    calls.add('create $name $language');
    return _v('awaiting_upload');
  }

  @override
  Future<void> uploadRecording(String uploadUrl, String path) async => calls.add('upload');
  @override
  Future<VoiceProfile> verify(String id) async {
    calls.add('verify');
    return _v('verifying');
  }

  @override
  Future<VoiceProfile> voice(String id) async {
    final v = _v(voiceStatus);
    if (v.ready) voiceList.add(v);
    return v;
  }

  @override
  Future<DubJob> createDub({
    required String projectId,
    required String voiceId,
    required String language,
    required List<String> clipJobIds,
  }) async {
    calls.add('dub $language ${clipJobIds.join(',')}');
    return DubJob(id: 'd1', targetLanguage: language, status: 'queued', progress: 0);
  }

  @override
  Future<DubJob> dub(String id) async {
    if (dubPolls++ == 0) return DubJob(id: id, targetLanguage: 'hi', status: 'running', progress: 40);
    return DubJob(
      id: id,
      targetLanguage: 'hi',
      status: 'completed',
      progress: 100,
      clips: {
        'c1': (
          audioUrl: '/signed/c1',
          segments: [
            {'start': 0.5, 'end': 2.0, 'text': 'नमस्ते दोस्तों', 'source': 'Hello friends'},
          ],
        ),
      },
    );
  }

  @override
  Future<void> download(String signedPath, String toPath) async => File(toPath).writeAsBytesSync([1, 2, 3]);
}

class FakeRecorder implements VoiceRecorder {
  String? path;
  @override
  Future<bool> hasPermission() async => true;
  @override
  Future<void> start(String p) async => path = p;
  @override
  Future<String?> stop() async {
    File(path!).writeAsBytesSync(List.filled(4000, 1));
    return path;
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  group('dubbed subtitles and cuts', () {
    test('a translated sentence becomes short chunks across its time', () {
      final items = dubSubtitleChunks('hi', 'c1', [(start: 1.0, end: 3.0, text: 'आज हम एक नई चीज़ सीखेंगे।')]);
      expect(items.map((i) => i.label), ['आज हम एक', 'नई चीज़ सीखेंगे।']);
      expect(items.first.start, 1.0);
      expect(items.last.end, closeTo(3.0, 1e-9));
      expect(items.every((i) => i.kind == 'subtitle'), isTrue);
    });

    test('cuts never remove dubbed words', () {
      EditItem cut(String kind, double a, double b) =>
          EditItem(id: '$kind$a', kind: kind, clipId: 'c', start: a, end: b, label: kind);
      final speech = {
        'c': [(1.0, 3.5), (5.0, 7.0)],
      };
      final out = cutsForDub([
        cut('cut.filler', 1.5, 1.8), // dubbed speech has no fillers
        cut('cut.silence', 3.0, 4.8), // the dub runs to 3.5: the pause cut starts after it
        cut('cut.silence', 4.0, 5.6), // and ends where the next dubbed sentence starts
        cut('cut.retake', 4.9, 5.5), // a retake removes its whole dubbed sentence
      ], speech);
      expect(out.map((i) => (i.kind, i.start, i.end)), [
        ('cut.silence', 3.5, 4.8),
        ('cut.silence', 4.0, 5.0),
        ('cut.retake', 4.9, 7.0),
      ]);
    });

    test('the dub language is saved with the edit and can be switched off', () {
      final s = const EditSettings().withDub('hi');
      expect(EditSettings.fromJson(s.toJson()).dubLanguage, 'hi');
      expect(s.withDub(null).dubLanguage, isNull);
      expect(s.copyWith(captions: true).dubLanguage, 'hi', reason: 'other changes keep the dub');
    });
  });

  testWidgets('your AI voice: read the consent sentence, send it, see it ready', (tester) async {
    final api = FakeDubApi()..voiceStatus = 'ready';
    final rec = FakeRecorder();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dubApiProvider.overrideWithValue(api),
          voiceRecorderProvider.overrideWithValue(rec),
          recordingDirProvider.overrideWithValue(() async => Directory.systemTemp),
        ],
        child: const MaterialApp(home: MyVoiceScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('record-button')));
    await tester.pump();
    expect(find.byKey(const Key('voice-error')), findsOneWidget, reason: 'name first');

    await tester.enterText(find.byKey(const Key('voice-name')), 'Priya');
    await tester.pump();
    expect(find.textContaining('My name is Priya. I agree that StoryForge'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('record-button')));
      await tester.pump();
    });
    // The recording timer runs on real time (it started outside the fake clock).
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5600)));
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('record-button'))); // stop after 5+ s
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(find.text('Record again'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('Create my AI voice'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    // The screen checks the server every 2 s until the voice is ready.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2600)));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(api.calls, ['create Priya en', 'upload', 'verify']);
    expect(find.byKey(const Key('voice-ready')), findsOneWidget);
  });

  test('a dub runs on the server, arrives on the phone and survives a restart', () async {
    final root = Directory.systemTemp.createTempSync('sf_dub_');
    addTearDown(() => root.deleteSync(recursive: true));
    final db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    addTearDown(db.close);
    final api = FakeDubApi();
    ProviderContainer container() {
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          projectsDirProvider.overrideWithValue(() async => root),
          dubApiProvider.overrideWithValue(api),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    final c = container();
    await c
        .read(localProjectsRepoProvider)
        .create(
          id: 'p1',
          title: 'T',
          language: 'en',
          preset: 'reels',
          clips: const [
            ClipDraft(id: 'c1', uri: '/v.mp4', durationMs: 8000, width: 1080, height: 1920),
            ClipDraft(
              id: 'ph',
              uri: '/p.jpg',
              durationMs: 3000,
              width: 100,
              height: 100,
              hasAudio: false,
              isImage: true,
            ),
          ],
        );
    await c.read(analysisStoreProvider).saveDoneJob('p1', 'c1', 'job-c1');
    final sub = c.listen(dubProvider('p1'), (_, _) {});
    await c.read(dubProvider('p1').notifier).start('hi', 'v1');
    expect(api.calls, ['dub hi job-c1'], reason: 'photos are not dubbed');
    for (var i = 0; i < 40 && !(c.read(dubProvider('p1'))['hi']?.ready ?? false); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    final ready = c.read(dubProvider('p1'))['hi']!;
    expect(ready.ready, isTrue);
    expect(File(ready.files['c1']!).existsSync(), isTrue);
    expect(ready.segments['c1']!.single.text, 'नमस्ते दोस्तों');
    sub.close();

    // A new app run reads it from the phone; nothing is asked of the server.
    final before = api.dubPolls;
    final c2 = container();
    final sub2 = c2.listen(dubProvider('p1'), (_, _) {});
    for (var i = 0; i < 20 && c2.read(dubProvider('p1'))['hi'] == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(c2.read(dubProvider('p1'))['hi']!.ready, isTrue);
    expect(api.dubPolls, before);
    await c2.read(dubProvider('p1').notifier).remove('hi');
    expect(c2.read(dubProvider('p1'))['hi'], isNull);
    sub2.close();
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('a voice the server could not hear explains why', () {
    final v = FakeDubApi()._v('failed');
    expect(v.ready, isFalse);
    expect(v.message, contains('consent sentence'));
    expect(ApiException('x').message, 'x');
  });
}
