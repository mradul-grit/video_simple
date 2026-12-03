// Signed preview links expire after 5 minutes. On the emulator (2026-11-25) the next range
// request then got HTTP 403, ExoPlayer reported "Source error", video_player put the controller
// into its error state, and the editor showed a spinner forever (the app at ~80 % CPU).
// The session must renew the link and resume, and stop with a static error when that fails.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/models.dart';
import 'package:storyforge_mobile/shared/signed_video.dart';
import 'package:video_player/video_player.dart';

import 'app_flow_test.dart' show demoAnalysis;
import 'fakes.dart';

/// A player without the native plugin. [fail] does what video_player does on a source error.
class FakeVideoController extends ValueNotifier<VideoPlayerValue> implements VideoPlayerController {
  FakeVideoController(this.url, {this.failInit = false}) : super(const VideoPlayerValue(duration: Duration.zero));

  final Uri url;
  final bool failInit;
  bool disposed = false;
  final seeks = <Duration>[];

  @override
  Future<void> initialize() async {
    if (failInit) throw Exception('Source error: Response code: 403');
    value = value.copyWith(isInitialized: true, duration: const Duration(seconds: 36), size: const Size(720, 1280));
  }

  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);

  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);

  @override
  Future<void> seekTo(Duration position) async {
    seeks.add(position);
    value = value.copyWith(position: position);
  }

  void fail(String message) => value = VideoPlayerValue.erroneous(message);

  @override
  Future<void> dispose() async {
    disposed = true;
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late List<FakeVideoController> made;
  late int links;

  SignedVideoSession session({int maxRenewals = 3, bool Function(int link)? failInit}) {
    made = [];
    links = 0;
    return SignedVideoSession(
      fetchUrl: () async => Uri.parse('http://test/preview?token=${++links}'),
      create: (url) {
        final c = FakeVideoController(url, failInit: failInit?.call(links) ?? false);
        made.add(c);
        return c;
      },
      maxRenewals: maxRenewals,
    );
  }

  test('an expired link is renewed and playback resumes at the same position', () async {
    final s = session();
    await s.open();
    expect(s.isReady, isTrue);
    await s.controller!.seekTo(const Duration(seconds: 12));
    await s.controller!.play();

    made.first.fail('Source error: Response code: 403');
    expect(s.isRenewing, isTrue);
    expect(s.isReady, isFalse);
    await pumpEventQueue();

    expect(made, hasLength(2));
    expect(made[1].url.query, 'token=2', reason: 'a fresh signed link');
    expect(made[1].seeks.last, const Duration(seconds: 12));
    expect(made[1].value.isPlaying, isTrue, reason: 'it was playing, so it plays again');
    expect(made[0].disposed, isTrue);
    expect(identical(s.controller, made[1]), isTrue);
    expect(s.isReady, isTrue);
    expect(s.error, isNull);
    expect(s.renewals, 1);
  });

  test('a paused preview stays paused after renewal', () async {
    final s = session();
    await s.open();
    await s.controller!.seekTo(const Duration(seconds: 3));
    made.first.fail('Source error');
    await pumpEventQueue();
    expect(made[1].value.isPlaying, isFalse);
    expect(made[1].seeks.last, const Duration(seconds: 3));
  });

  test('repeated failures stop with an error instead of looping, and retry starts over', () async {
    final s = session(maxRenewals: 2);
    await s.open();
    for (var i = 0; i < 2; i++) {
      made.last.fail('Source error');
      await pumpEventQueue();
    }
    expect(made, hasLength(3));
    made.last.fail('Source error');
    await pumpEventQueue();
    expect(made, hasLength(3), reason: 'no third renewal within the window');
    expect(s.error, isA<VideoUnavailable>());
    expect(s.isRenewing, isFalse);

    await s.retry();
    expect(made, hasLength(4));
    expect(s.error, isNull);
    expect(s.isReady, isTrue);
  });

  test('a link that cannot be opened ends in an error, not an endless wait', () async {
    final s = session(failInit: (_) => true);
    await s.open();
    expect(s.error, isA<VideoUnavailable>());
    expect(s.isReady, isFalse);
    expect(made.single.disposed, isTrue);
  });

  test('disposing during a renewal leaves no player behind', () async {
    final s = session();
    await s.open();
    made.first.fail('Source error');
    s.dispose();
    await pumpEventQueue();
    expect(made.every((c) => c.disposed), isTrue);
  });

  testWidgets('editor: a preview that cannot load shows a static error with Retry', (tester) async {
    final api =
        FakeApi()
          ..projects.add(project('p1', 'Draft'))
          ..media['p1'] = [
            MediaAsset(
              id: 'm1',
              status: 'ready',
              originalFilename: 'a.mp4',
              durationSeconds: 20,
              width: 1080,
              height: 1920,
            ),
          ]
          ..analysis['p1'] = demoAnalysis();
    var attempts = 0;
    await pumpApp(
      tester,
      api: api,
      videoFactory: (url) {
        attempts++;
        return FakeVideoController(url, failInit: true);
      },
    );
    await tester.tap(find.text('Draft'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open editor'));
    // pumpAndSettle returning at all proves no animation is left running.
    await tester.pumpAndSettle();
    expect(find.text('Preview unavailable'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('Preview unavailable'), findsOneWidget);
  });
}
