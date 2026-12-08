import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_engine/media_engine.dart';
import 'package:storyforge_mobile/core/db/app_database.dart';
import 'package:storyforge_mobile/core/db/db_providers.dart';
import 'package:storyforge_mobile/features/edit/export_state.dart';
import 'package:storyforge_mobile/features/projects/clip_importer.dart';
import 'package:storyforge_mobile/features/style/reference_picker_flow.dart';
import 'package:storyforge_mobile/features/style/saved_styles.dart';
import 'package:storyforge_mobile/features/style/style_analyzer.dart';
import 'package:storyforge_mobile/features/style/style_controller.dart';

import '../fakes.dart';

class _Host extends FakeMediaEngineHost {
  int durationMs = 30000;
  Object? probeError;

  @override
  Future<ClipInfo> probe(String uri) async {
    final e = probeError;
    if (e != null) throw e;
    return ClipInfo(
      uri: uri,
      durationMs: durationMs,
      width: 1080,
      height: 1920,
      rotation: 0,
      fps: 30,
      hasAudio: true,
      isHdr: false,
    );
  }
}

/// The pick button shows a spinner while the dialog is open, so the tree never settles.
Future<void> _showDialog(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

/// The analysis writes to the database, which needs real time: wait for [what] to appear.
Future<void> _until(WidgetTester tester, Finder what) async {
  for (var i = 0; i < 100 && what.evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
}

void main() {
  late AppDatabase db;
  late _Host host;
  var picks = 0;
  var ready = 0;

  setUp(() {
    db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    host = _Host();
    picks = 0;
    ready = 0;
  });
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await db.close();
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          mediaEngineProvider.overrideWithValue(MediaEngine(api: host)),
          exportRunningProvider.overrideWithValue(ValueNotifier(false)),
          referenceFreeBytesProvider.overrideWithValue(() async => 1 << 30),
          referencePickerProvider.overrideWithValue(() async {
            picks++;
            return (uri: 'content://ref', name: 'ref.mp4');
          }),
        ],
        child: MaterialApp(
          home: Builder(
            builder:
                (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => showReferencePickerFlow(context, projectId: 'p1', onProfileReady: (_) => ready++),
                    child: const Text('open'),
                  ),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('the note shows the limits and saved styles sit above the pick button, newest first', (tester) async {
    final profile = styleProfileFromMeasurement(fakeStyleMeasurement(), name: 'x', analyzedAt: DateTime(2025));
    var t = DateTime(2025);
    final store = SavedStylesStore(db, now: () => t = t.add(const Duration(minutes: 1)));
    await tester.runAsync(() async {
      await store.save('Older', profile);
      await store.save('Newer', profile);
    });
    await open(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('5 to 180 seconds'), findsOneWidget);
    expect(find.textContaining('cannot be a link'), findsOneWidget);
    final newer = tester.getTopLeft(find.text('Newer')).dy;
    final older = tester.getTopLeft(find.text('Older')).dy;
    final pick = tester.getTopLeft(find.text('Pick a new reference video')).dy;
    expect(newer, lessThan(older));
    expect(older, lessThan(pick));
  });

  testWidgets('a video over 180 seconds shows its length and the limit, and starts nothing', (tester) async {
    host.durationMs = 200000;
    await open(tester);
    await tester.tap(find.text('Pick a new reference video'));
    await tester.pumpAndSettle();
    expect(find.text('This video is too long'), findsOneWidget);
    expect(find.textContaining('200 seconds'), findsOneWidget);
    expect(find.textContaining('180 seconds'), findsOneWidget);
    expect(find.text('I confirm'), findsNothing);
    expect(host.analyzedUris, isEmpty);
  });

  testWidgets('a video under 5 seconds shows its length and the minimum', (tester) async {
    host.durationMs = 3000;
    await open(tester);
    await tester.tap(find.text('Pick a new reference video'));
    await tester.pumpAndSettle();
    expect(find.text('This video is too short'), findsOneWidget);
    expect(find.textContaining('3.0 seconds'), findsOneWidget);
    expect(host.analyzedUris, isEmpty);
  });

  testWidgets('unreadable, no picture and denied access each get their own message', (tester) async {
    await open(tester);
    for (final (error, title) in [
      (PlatformException(code: 'PROBE_UNREADABLE'), "Can't read this video"),
      (PlatformException(code: 'PROBE_NO_VIDEO'), 'No picture in this file'),
      (PlatformException(code: 'PROBE_UNREADABLE', message: 'SecurityException'), 'No access to this video'),
    ]) {
      host.probeError = error;
      await tester.tap(find.text(picks == 0 ? 'Pick a new reference video' : 'Pick another video'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
    }
    expect(host.analyzedUris, isEmpty);
  });

  testWidgets('declining the rights confirmation closes the flow and starts no analysis', (tester) async {
    await open(tester);
    await tester.tap(find.text('Pick a new reference video'));
    await _showDialog(tester);
    expect(find.text('Use as inspiration only'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Match a reference'), findsNothing);
    expect(host.analyzedUris, isEmpty);
    expect(ready, 0);
  });

  testWidgets('confirming the rights analyses the video and hands the ready style over once', (tester) async {
    await open(tester);
    await tester.tap(find.text('Pick a new reference video'));
    await _showDialog(tester);
    await tester.tap(find.text('I confirm'));
    await _until(tester, find.text('Open style summary'));
    expect(host.analyzedUris, ['content://ref']);
    expect(ready, 1);
    expect(find.text('Open style summary'), findsOneWidget);
  });

  testWidgets('a failed analysis shows the reason and Try again runs it again', (tester) async {
    host.referenceError = PlatformException(code: 'REF_TOO_WARM');
    await open(tester);
    await tester.tap(find.text('Pick a new reference video'));
    await _showDialog(tester);
    await tester.tap(find.text('I confirm'));
    await _until(tester, find.text('The phone is too warm'));
    expect(find.text('The phone is too warm'), findsOneWidget);
    host.referenceError = null;
    await tester.tap(find.text('Try again'));
    await _until(tester, find.text('Open style summary'));
    expect(host.analyzedUris, ['content://ref', 'content://ref']);
    expect(ready, 1);
  });
}
