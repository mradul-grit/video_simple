// On-device end-to-end test against a real StoryForge backend.
//
// Run with scripts/run-device-e2e.ps1, which serves a generated test clip over HTTP and runs
// `flutter drive` (screenshots land in
// mobile/build/e2e_screenshots). Only the system file picker is replaced; it returns a clip the
// test downloads from the host first.
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:storyforge_mobile/app/app.dart';
import 'package:storyforge_mobile/core/providers.dart';
import 'package:storyforge_mobile/features/projects/project_screen.dart';
import 'package:video_player/video_player.dart';

/// Served by scripts/run-device-e2e.ps1 from the host (10.0.2.2 is the host from the emulator).
const clipUrl = String.fromEnvironment('SF_E2E_CLIP_URL', defaultValue: 'http://10.0.2.2:8765/e2e_clip.mp4');

// The real-speech clip (D:\\storyforge\\bench\\make_e2e_speech_clip.py): 35.655 s, known pause 10.87-12.87 s.
final clipDuration = double.parse(const String.fromEnvironment('SF_E2E_DURATION', defaultValue: '35.655'));
final pauseStart = double.parse(const String.fromEnvironment('SF_E2E_PAUSE_START', defaultValue: '10.87'));
final pauseEnd = double.parse(const String.fromEnvironment('SF_E2E_PAUSE_END', defaultValue: '12.87'));

/// The editor's 'Result x of y' line.
String resultText(WidgetTester tester) =>
    tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').firstWhere((d) => d.startsWith('Result '));

Future<File> downloadClip() async {
  final client = HttpClient();
  try {
    final res = await (await client.getUrl(Uri.parse(clipUrl))).close();
    if (res.statusCode != 200) throw TestFailure('clip server returned ${res.statusCode}');
    final file = File('${Directory.systemTemp.path}/e2e_clip.mp4');
    await res.pipe(file.openWrite());
    return file;
  } finally {
    client.close();
  }
}

Future<void> pumpUntil(WidgetTester tester, Finder finder, {Duration timeout = const Duration(seconds: 60)}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return;
  }
  throw TestFailure('Timed out after ${timeout.inSeconds}s waiting for $finder');
}

/// Scroll the editor's panels up (collapsing the header) until [finder] can be tapped.
Future<void> reveal(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 8 && finder.hitTestable().evaluate().isEmpty; i++) {
    await tester.drag(find.byType(TabBarView), const Offset(0, -160));
    await tester.pumpAndSettle();
  }
  expect(finder.hitTestable(), findsWidgets, reason: 'could not scroll $finder into view');
}

/// Scroll the editor back to the top so the preview and timeline are on screen.
Future<void> showHeader(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.drag(find.byType(TabBarView), const Offset(0, 600));
    await tester.pumpAndSettle();
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.pump(const Duration(milliseconds: 400));
    await binding.takeScreenshot(name);
  }

  testWidgets('record-to-export flow against the real backend', (tester) async {
    final clip = await downloadClip();
    expect(clip.lengthSync(), greaterThan(10000));
    await SecureTokenStore().clear(); // start signed out
    await binding.convertFlutterSurfaceToImage();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          videoPickerProvider.overrideWithValue(
            () async => (path: clip.path, name: 'e2e_clip.mp4', size: clip.lengthSync()),
          ),
        ],
        child: const StoryForgeApp(),
      ),
    );

    // Sign in (development endpoint on the local server).
    await pumpUntil(tester, find.text('Development sign-in'));
    await shot(tester, '01_sign_in');
    final email = 'device-${DateTime.now().millisecondsSinceEpoch}@example.com';
    // ignore: avoid_print
    print('E2E_EMAIL=$email'); // lets the host fetch and inspect the export afterwards
    await tester.enterText(find.byType(TextFormField), email);
    await tester.tap(find.text('Continue'));
    await pumpUntil(tester, find.text('No projects yet'));
    await shot(tester, '02_home_empty');

    // Create a project.
    await tester.tap(find.text('New video'));
    await pumpUntil(tester, find.text('Create project'));
    await tester.enterText(find.byType(TextFormField), 'How a tap washer works');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 500));
    await shot(tester, '03_new_project');
    await tester.tap(find.text('Create project'));

    // Upload a real file over HTTP, then wait for the worker's ffprobe validation.
    await pumpUntil(tester, find.text('Choose video'));
    await shot(tester, '04_project_empty');
    await tester.tap(find.text('Choose video'));
    await pumpUntil(tester, find.text('Upload this video?'));
    await shot(tester, '05_consent');
    await tester.tap(find.text('Upload'));
    await pumpUntil(tester, find.text('Analyse video'), timeout: const Duration(minutes: 4));
    expect(find.text('Original kept'), findsOneWidget);
    await shot(tester, '06_uploaded');

    // Analyse with the server's real providers (Whisper + local LLM). Never demo output here.
    await tester.tap(find.text('Analyse video'));
    await pumpUntil(tester, find.text('Open editor'), timeout: const Duration(minutes: 6));
    expect(find.textContaining('Demo mode'), findsNothing);
    await shot(tester, '07_analysed');

    // Editor: real video preview; accept the first suggested cut with the Cut button.
    await tester.tap(find.text('Open editor'));
    await pumpUntil(tester, find.text('Export video'));
    await pumpUntil(tester, find.byType(VideoPlayer), timeout: const Duration(seconds: 30));
    expect(find.text('Demo data'), findsNothing);
    await shot(tester, '08_editor');
    final initial = resultText(tester);
    final cut = find.widgetWithText(FilledButton, 'Cut');
    expect(cut, findsWidgets, reason: 'pause detection should find the 2 s pause');
    await reveal(tester, cut.first);
    await tester.tap(cut.first.hitTestable());
    await pumpUntil(
      tester,
      find.byWidgetPredicate((w) => w is Text && w.data != initial && (w.data ?? '').startsWith('Result ')),
    );
    await pumpUntil(tester, find.text('Saved'), timeout: const Duration(seconds: 20));
    final afterCut = resultText(tester);
    await shot(tester, '09_cut_accepted');

    // Timeline: select the known 2 s pause cut, then drag its end handle 1.5 s later. The handle
    // drag also applies the cut. 1.5 s is > 10 dp: a real drag, not a tap.
    await showHeader(tester);
    final timeline = find.byKey(const Key('cut-timeline'));
    final box = tester.getRect(timeline);
    double x(double s) => box.left + box.width * s / clipDuration;
    await tester.tapAt(Offset(x((pauseStart + pauseEnd) / 2), box.center.dy));
    await pumpUntil(tester, find.byKey(const Key('selected-cut')));
    await tester.pumpAndSettle();
    await tester.dragFrom(
      Offset(x(pauseEnd - 0.15), box.center.dy),
      Offset(x(pauseEnd + 1.35) - x(pauseEnd - 0.15), 0),
    );
    await tester.pumpAndSettle();
    await pumpUntil(
      tester,
      find.byWidgetPredicate((w) => w is Text && w.data != afterCut && (w.data ?? '').startsWith('Result ')),
    );
    await pumpUntil(tester, find.text('Saved'), timeout: const Duration(seconds: 20));
    final afterDrag = resultText(tester);
    await shot(tester, '10_cut_handle_dragged');

    // Undo, then redo, the drag.
    await tester.tap(find.byTooltip('Undo'));
    await pumpUntil(tester, find.text(afterCut));
    await tester.tap(find.byTooltip('Redo'));
    await pumpUntil(tester, find.text(afterDrag));
    await pumpUntil(tester, find.text('Saved'), timeout: const Duration(seconds: 20));

    // Story analysis runs as its own job after the transcript; wait for its captions.
    await tester.tap(find.text('Captions'));
    await tester.pumpAndSettle();
    await pumpUntil(tester, find.byTooltip('Edit caption'), timeout: const Duration(minutes: 20));
    await shot(tester, '10b_real_captions');
    await tester.tap(find.text('Captions'));
    await tester.pumpAndSettle();
    for (final label in ['Top', 'L']) {
      await reveal(tester, find.text(label));
      await tester.tap(find.text(label).hitTestable());
      await tester.pumpAndSettle();
    }
    final edit = find.byTooltip('Edit caption').first;
    await reveal(tester, edit);
    await tester.tap(edit.hitTestable());
    await pumpUntil(tester, find.byKey(const Key('caption-text-field')));
    await tester.enterText(find.byKey(const Key('caption-text-field')), 'Edited on Android: Café 100%');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Edited on Android: Café 100%'), findsOneWidget);
    final show = find.text('Show in video').first;
    await reveal(tester, show);
    await tester.tap(show.hitTestable());
    await tester.pumpAndSettle();
    // Move the playhead into the edited caption so the preview overlay shows it.
    final seek = find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('caption-seek-'),
    );
    await reveal(tester, seek.first);
    await tester.tap(seek.first.hitTestable());
    await tester.pumpAndSettle();
    await showHeader(tester);
    await pumpUntil(tester, find.text('Saved'), timeout: const Duration(seconds: 20));
    expect(find.byKey(const Key('preview-caption')), findsOneWidget);
    expect(find.text('Edited on Android: Café 100%'), findsWidgets);
    await shot(tester, '11_caption_styled');

    // Draft recovery: leave the editor and reopen it; the edits come back from the device
    // draft and the server (caption text, shown state, style).
    await tester.pageBack();
    await pumpUntil(tester, find.text('Open editor'));
    await tester.tap(find.text('Open editor'));
    await pumpUntil(tester, find.text('Export video'));
    await tester.tap(find.text('Captions'));
    await tester.pumpAndSettle();
    await pumpUntil(tester, find.text('Edited on Android: Café 100%'));
    await shot(tester, '12_reopened_with_edits');
    await showHeader(tester);

    // Export and wait for the worker's ffmpeg render + ffprobe verification.
    await tester.tap(find.text('Export video'));
    await pumpUntil(tester, find.text('Ready'), timeout: const Duration(minutes: 8));
    await shot(tester, '13_exports');

    // Play the export through its short-lived signed URL.
    await tester.tap(find.text('How a tap washer works'));
    await pumpUntil(tester, find.byType(VideoPlayer), timeout: const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 2));
    await shot(tester, '14_export_player');
  });
}
