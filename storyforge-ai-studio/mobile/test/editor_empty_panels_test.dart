// Regression: editor panels with nothing to show (no captions yet, no story, no speech,
// no cuts) must fit the space left under the expanded editor header. That space is the
// 200 dp panel budget, or 145 dp while the selected-cut bar is shown. On the Android E2E run
// (2026-11-25) the non-scrollable "No captions" state overflowed there by 52 px (Column
// constraints h<=81 at offset 32,32) while story analysis was still running.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/models.dart';

import 'app_flow_test.dart' show demoAnalysis;
import 'fakes.dart';

FakeApi _api(AnalysisResult a) =>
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
      ..analysis['p1'] = a;

AnalysisResult _with({
  List<EditorialCaption>? captions,
  List<CutProposal>? cuts,
  List<StoryBeat>? beats,
  List<TranscriptSegment>? segments,
}) {
  final d = demoAnalysis();
  return AnalysisResult(
    segments: segments ?? d.segments,
    cuts: cuts ?? d.cuts,
    captions: captions ?? d.captions,
    beats: beats ?? d.beats,
  );
}

/// Opens the editor, then resizes to a phone screen in dp (pumpApp starts with a tall view).
Future<void> _openEditor(WidgetTester tester, FakeApi api, Size size) async {
  await pumpApp(tester, api: api);
  await tester.tap(find.text('Draft'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
  tester.view.physicalSize = Size(size.width * 3, size.height * 3);
  await tester.pumpAndSettle();
}

/// Selects demo cut c1 (4-6 s of 20 s) on the timeline, as the E2E run had before Captions.
Future<void> _selectCut(WidgetTester tester) async {
  final box = tester.getRect(find.byKey(const Key('cut-timeline')));
  await tester.tapAt(Offset(box.left + box.width * 5 / 20, box.center.dy));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('selected-cut')), findsOneWidget);
}

Future<void> _showTab(WidgetTester tester, String tab) async {
  await tester.tap(find.text(tab));
  await tester.pumpAndSettle();
}

/// No layout error, and scrolling the empty panel collapses the header and shows the message.
Future<void> _expectFitsAndScrolls(WidgetTester tester, String title, String message) async {
  expect(tester.takeException(), isNull);
  expect(find.text(title), findsOneWidget);
  for (var i = 0; i < 6 && find.text(message).hitTestable().evaluate().isEmpty; i++) {
    await tester.drag(find.byType(TabBarView), const Offset(0, -150));
    await tester.pumpAndSettle();
  }
  expect(find.text(message).hitTestable(), findsOneWidget, reason: 'message reachable by scrolling');
  expect(tester.takeException(), isNull);
}

void main() {
  // 411x914 is the E2E emulator (1080x2400 at 2.625); 360x640 is a small phone.
  for (final size in [const Size(411, 914), const Size(360, 640)]) {
    final s = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('$s: "No captions" fits with a cut selected (story still running)', (tester) async {
      await _openEditor(tester, _api(_with(captions: [])), size);
      await _selectCut(tester);
      await _showTab(tester, 'Captions');
      await _expectFitsAndScrolls(tester, 'No captions', 'No key-point captions were suggested for this video.');
    });

    testWidgets('$s: "No story structure yet" fits with a cut selected', (tester) async {
      await _openEditor(tester, _api(_with(beats: [])), size);
      await _selectCut(tester);
      await _showTab(tester, 'Story');
      await _expectFitsAndScrolls(
        tester,
        'No story structure yet',
        'Analyse the video to find its hook, key points and conclusion.',
      );
    });

    testWidgets('$s: "No speech found" fits with a cut selected', (tester) async {
      final silent = [TranscriptSegment(id: 's1', start: 0, end: 20, text: '', isSpeech: false)];
      await _openEditor(tester, _api(_with(segments: silent)), size);
      await _selectCut(tester);
      await _showTab(tester, 'Transcript');
      await _expectFitsAndScrolls(tester, 'No speech found', 'The transcript is empty.');
    });

    testWidgets('$s: "No cuts suggested" fits', (tester) async {
      await _openEditor(tester, _api(_with(cuts: [])), size);
      await _expectFitsAndScrolls(
        tester,
        'No cuts suggested',
        'No long pauses or filler words were found. Your video is kept as recorded.',
      );
    });
  }
}
