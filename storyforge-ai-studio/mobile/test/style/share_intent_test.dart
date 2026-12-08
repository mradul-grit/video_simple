import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/crash_reporter.dart';
import 'package:storyforge_mobile/core/db/app_database.dart';
import 'package:storyforge_mobile/core/db/local_projects.dart';
import 'package:storyforge_mobile/features/style/share_intent.dart';

class _CountingHttp extends HttpOverrides {
  var created = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    created++;
    return super.createHttpClient(context);
  }
}

ClipDraft _clip(String id, {bool image = false}) =>
    ClipDraft(id: id, uri: 'content://c/$id', durationMs: 2000, width: 1080, height: 1920, isImage: image);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LocalProjects repo;

  setUp(() async {
    db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    repo = LocalProjects(db);
    // Newest by creation time is "c"; "photos" has only a photo and "empty" has no clip.
    await repo.create(
      id: 'a',
      title: 'A',
      language: 'en',
      preset: 'reels',
      clips: [_clip('a1')],
      now: DateTime(2024, 1, 1),
    );
    await repo.create(
      id: 'c',
      title: 'C',
      language: 'en',
      preset: 'reels',
      clips: [_clip('c1'), _clip('c2', image: true)],
      now: DateTime(2024, 3, 1),
    );
    await repo.create(
      id: 'photos',
      title: 'P',
      language: 'en',
      preset: 'reels',
      clips: [_clip('p1', image: true)],
      now: DateTime(2024, 5, 1),
    );
    await repo.create(id: 'empty', title: 'E', language: 'en', preset: 'reels', clips: [], now: DateTime(2024, 6, 1));
  });
  tearDown(() => db.close());

  test('eligible projects have a video clip and are newest first', () async {
    final ids = (await eligibleShareProjects(repo)).map((s) => s.project.id).toList();
    expect(ids, ['c', 'a']);
  });

  test('one video leads to the project picker', () async {
    final d = decideShare(const ShareResult(videoUris: ['content://v/1']), await eligibleShareProjects(repo));
    expect(d, isA<ShareChooseProject>());
    expect((d as ShareChooseProject).videoUri, 'content://v/1');
    expect(d.projects.map((s) => s.project.id), ['c', 'a']);
  });

  test('several videos give the one-reference message', () {
    final d = decideShare(const ShareResult(videoUris: ['content://v/1', 'content://v/2']), const []);
    expect(d, isA<ShareManyVideos>());
  });

  test('one video with no eligible project gives the needs-a-clip message', () {
    expect(decideShare(const ShareResult(videoUris: ['content://v/1']), const []), isA<ShareNoEligibleProject>());
  });

  test('a link share gives the links message and makes no network request', () async {
    final http = _CountingHttp();
    final d = await HttpOverrides.runWithHttpOverrides(
      () async => decideShare(const ShareResult(text: 'https://example.com/reel'), await eligibleShareProjects(repo)),
      http,
    );
    expect(d, isA<ShareLinkOnly>());
    expect(ShareLinkOnly.message, contains('screen'));
    expect(http.created, 0);
  });

  test('fromMap reads the native map and rejects empty shares', () {
    final s = ShareResult.fromMap({
      'videoUris': ['content://v/1'],
      'text': null,
    });
    expect(s!.videoUris, ['content://v/1']);
    expect(s.text, isNull);
    expect(ShareResult.fromMap({'videoUris': <String>[], 'text': '  '}), isNull);
    expect(ShareResult.fromMap(null), isNull);
  });

  test('channel emits the initial share, then pushed ones', () async {
    const channel = MethodChannel(ShareChannel.name);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getInitialShare') {
        return {
          'videoUris': ['content://v/1'],
          'text': null,
        };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final got = <ShareResult>[];
    final sub = ShareChannel(channel).shares().listen(got.add);
    await pumpEventQueue();
    expect(got.single.videoUris, ['content://v/1']);

    await messenger.handlePlatformMessage(
      ShareChannel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onShare', {'videoUris': <String>[], 'text': 'https://x.y/z'}),
      ),
      (_) {},
    );
    await pumpEventQueue();
    expect(got.last.text, 'https://x.y/z');
    await sub.cancel();
  });

  test('pending shares keep order and keep the Uri out of crash text until released', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final pending = container.read(pendingSharesProvider.notifier);
    pending.add(const ShareResult(videoUris: ['secret-reel.mp4']));
    pending.add(const ShareResult(text: 'https://example.com/reel'));
    expect(CrashReporter.scrubForTest('failed on secret-reel.mp4'), isNot(contains('secret')));
    expect(pending.take()!.videoUris, ['secret-reel.mp4']);
    pending.releaseIfIdle();
    expect(container.read(pendingSharesProvider), hasLength(1)); // not idle: the link is still waiting
    expect(pending.take()!.text, 'https://example.com/reel');
    pending.releaseIfIdle();
    expect(pending.take(), isNull);
    CrashReporter.clearSensitive();
  });
}
