import 'dart:io';

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/editor/caption_layout.dart';
import 'package:storyforge_mobile/core/models.dart';
import 'package:storyforge_mobile/features/editor/autosave.dart';
import 'package:storyforge_mobile/features/editor/editor_doc.dart';

import 'app_flow_test.dart' show demoAnalysis;
import 'fakes.dart';

FakeApi _api() =>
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

Future<void> _openEditor(WidgetTester tester, FakeApi api, {MemoryDraftStore? drafts}) async {
  await pumpApp(tester, api: api, drafts: drafts);
  await tester.tap(find.text('Draft'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
}

Future<void> _settleAutosave(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
}

List<List<double>> _videoRanges(Map<String, dynamic> manifest) => [
  for (final i in ((manifest['tracks'] as List).first as Map)['items'] as List)
    [(i['start'] as num).toDouble(), (i['end'] as num).toDouble()],
];

/// Resize the (fake) phone screen. Sizes are in dp; the test view uses devicePixelRatio 3.
Future<void> _resize(WidgetTester tester, {required double width, required double height}) async {
  tester.view.physicalSize = Size(width * 3, height * 3);
  await tester.pumpAndSettle();
}

ProviderInfo _local(String name, String model) => ProviderInfo(name: name, model: model, runs: 'local', isDemo: false);

/// What a real (non-demo) analysis looks like: provenance, story roles, filler and removal cuts.
AnalysisResult realAnalysis() {
  final d = demoAnalysis();
  return AnalysisResult(
    segments: d.segments,
    captions: d.captions,
    cuts: [
      CutProposal(
        id: 'f1',
        start: 2.1,
        end: 2.5,
        reason: 'Filler word \u201cum\u201d',
        cutType: 'filler',
        confidence: 0.85,
      ),
      CutProposal(id: 'r1', start: 10, end: 12, reason: 'Off-topic aside', cutType: 'removal', confidence: 0.5),
    ],
    beats: [
      StoryBeat(id: 'b1', start: 0, end: 4, role: 'hook', topic: 'Why taps drip', summary: 'Grabs attention.'),
      StoryBeat(id: 'b2', start: 6, end: 10, role: 'key_point', topic: 'The worn washer'),
      StoryBeat(id: 'b3', start: 10, end: 12, role: 'tangent', topic: 'The cat'),
      StoryBeat(id: 'b4', start: 12, end: 20, role: 'conclusion', topic: 'Replace it'),
    ],
    provenance: AnalysisProvenance(
      transcription: _local('faster_whisper', 'small (int8)'),
      story: _local('ollama', 'llama3.2:3b'),
      isDemo: false,
    ),
  );
}

/// The caption lines drawn by the preview (fill layer only; each line also has an outline layer).
List<String> _previewLines(WidgetTester tester) => [
  for (final t in tester.widgetList<Text>(
    find.descendant(of: find.byKey(const Key('preview-caption')), matching: find.byType(Text)),
  ))
    if (t.style?.foreground == null) t.data!,
];

void main() {
  // Real caption font, so line breaks in these tests are the ones users and exports get.
  setUpAll(() async {
    final bytes = File('assets/fonts/DejaVuSans-Bold.ttf').readAsBytesSync();
    await (FontLoader(captionFontFamily)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });

  testWidgets('real AI output: no demo label, provenance shown, story roles, plain cut types', (tester) async {
    final api = _api()..analysis['p1'] = realAnalysis();
    await _openEditor(tester, api);
    expect(tester.takeException(), isNull); // four tabs fit at 360 dp
    expect(find.text('Demo data'), findsNothing);
    expect(find.textContaining('filler word'), findsOneWidget);
    expect(find.textContaining('suggested removal'), findsOneWidget);

    await tester.tap(find.text('Story'));
    await tester.pumpAndSettle();
    for (final label in ['Hook', 'Key point', 'Off topic', 'Conclusion']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Why taps drip'), findsOneWidget);
    expect(find.textContaining('Nothing is removed until you choose Cut'), findsOneWidget);

    await tester.tap(find.text('Transcript'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Transcribed by small (int8) on your StoryForge server \u00b7 story by llama3.2:3b on your StoryForge server',
      ),
      findsOneWidget,
    );
  });

  testWidgets('demo provenance is labelled even when the server is not in demo mode', (tester) async {
    final d = demoAnalysis();
    final demo = ProviderInfo(name: 'mock', runs: 'demo', isDemo: true);
    final api =
        _api()
          ..info = fakeSystemInfo(demo: false)
          ..analysis['p1'] = AnalysisResult(
            segments: d.segments,
            cuts: d.cuts,
            captions: d.captions,
            provenance: AnalysisProvenance(transcription: demo, story: demo, isDemo: true),
          );
    await _openEditor(tester, api);
    expect(find.text('Demo data'), findsOneWidget);
    await tester.tap(find.text('Transcript'));
    await tester.pumpAndSettle();
    expect(find.text('Demo data: placeholder text, not real AI output.'), findsOneWidget);
  });

  testWidgets('a failed story analysis keeps the transcript; retry brings captions in without losing edits', (
    tester,
  ) async {
    final d = demoAnalysis();
    AnalysisResult withStory(StoryStatus s, {bool done = false}) => AnalysisResult(
      segments: d.segments,
      cuts: [
        ...d.cuts,
        if (done)
          CutProposal(id: 'r9', start: 12, end: 14, reason: 'Off-topic aside', cutType: 'removal', confidence: 0.5),
      ],
      captions: [
        if (done)
          EditorialCaption(
            id: 'k9',
            start: 6,
            end: 9,
            text: 'Key idea in eight words',
            segmentIds: ['s2'],
            lowConfidence: false,
          ),
      ],
      beats: done ? [StoryBeat(id: 'b9', start: 6, end: 20, role: 'key_point', topic: 'The key insight')] : const [],
      story: s,
    );
    final api =
        _api()
          ..analysis['p1'] = withStory(
            StoryStatus(
              jobId: 'story-1',
              status: 'failed',
              message: 'The story-analysis model is not reachable.',
              errorCode: 'AI_UNAVAILABLE',
              retryable: true,
            ),
          );
    api.onRetry = (_) => api.analysis['p1'] = withStory(StoryStatus(jobId: 'story-1', status: 'completed'), done: true);
    await _openEditor(tester, api);

    // The transcript-based edit works while story analysis has failed.
    await tester.tap(find.widgetWithText(FilledButton, 'Cut').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Result 0:18 of 0:20'), findsOneWidget);

    await tester.tap(find.text('Story'));
    await tester.pumpAndSettle();
    expect(find.text('Story analysis didn\u2019t finish'), findsOneWidget);
    expect(find.textContaining('The story-analysis model is not reachable.'), findsOneWidget);
    await tester.tap(find.text('Retry story analysis'));
    await tester.pumpAndSettle();
    expect(api.retried, ['story-1']);
    expect(find.text('The key insight'), findsOneWidget); // story results arrived

    await tester.tap(find.text('Cuts'));
    await tester.pumpAndSettle();
    expect(find.textContaining('suggested removal'), findsOneWidget);
    expect(find.textContaining('Result 0:18 of 0:20'), findsOneWidget); // user's cut kept
    // Undo removes the user's cut, not the server's new suggestion.
    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Result 0:20 of 0:20'), findsOneWidget);
    expect(find.textContaining('suggested removal'), findsOneWidget);
    await tester.tap(find.text('Captions'));
    await tester.pumpAndSettle();
    expect(find.text('Key idea in eight words'), findsOneWidget);
  });

  group('layout on small screens', () {
    final cut = find.widgetWithText(FilledButton, 'Cut').first;
    final export = find.text('Export video');

    for (final h in [786.0, 640.0]) {
      testWidgets('360x${h.toInt()} dp: a cut card with Keep/Cut and Export are usable without scrolling', (
        tester,
      ) async {
        final api = _api();
        await _openEditor(tester, api);
        await _resize(tester, width: 360, height: h);
        expect(tester.takeException(), isNull); // no overflow
        expect(cut.hitTestable(), findsOneWidget, reason: 'Cut button must be tappable at $h dp');
        expect(find.widgetWithText(OutlinedButton, 'Keep').first.hitTestable(), findsOneWidget);
        expect(export.hitTestable(), findsOneWidget);
        expect(find.byKey(const Key('cut-timeline')).hitTestable(), findsOneWidget);
        // Tapping really works and changes the result.
        await tester.tap(cut);
        await tester.pumpAndSettle();
        expect(find.textContaining('Result 0:18 of 0:20'), findsOneWidget);
      });
    }

    testWidgets('360x480 dp: the panel is reachable by scrolling and tabs stay pinned', (tester) async {
      final api = _api();
      await _openEditor(tester, api);
      await _resize(tester, width: 360, height: 480);
      expect(tester.takeException(), isNull);
      for (var i = 0; i < 6 && cut.hitTestable().evaluate().isEmpty; i++) {
        await tester.drag(find.byType(TabBarView), const Offset(0, -150));
        await tester.pumpAndSettle();
      }
      expect(cut.hitTestable(), findsOneWidget);
      expect(find.text('Captions').hitTestable(), findsOneWidget); // tabs pinned while scrolled
      expect(export.hitTestable(), findsOneWidget);
      await tester.tap(cut);
      await tester.pumpAndSettle();
      // The header is scrolled away; bring it back to read the result.
      for (var i = 0; i < 6 && find.textContaining('Result').evaluate().isEmpty; i++) {
        await tester.drag(find.byType(TabBarView), const Offset(0, 300));
        await tester.pumpAndSettle();
      }
      expect(find.textContaining('Result 0:18 of 0:20'), findsOneWidget);
    });

    testWidgets('demo mode shows a compact label, not a banner that eats the screen', (tester) async {
      await _openEditor(tester, _api());
      expect(find.text('Demo data'), findsOneWidget);
      expect(find.textContaining('Demo mode:'), findsNothing);
    });
  });

  group('timeline handle drag', () {
    // c1 is 4-6 s of a 20 s video. Timeline width = 360 - 32 = 328 dp, so 1 s = 16.4 dp and
    // Flutter's touch slop (18 dp) is more than one second of drag.
    Future<(Rect, double Function(double))> select(WidgetTester tester) async {
      final box = tester.getRect(find.byKey(const Key('cut-timeline')));
      double x(double s) => box.left + box.width * s / 20;
      await tester.tapAt(Offset(x(5), box.center.dy));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('selected-cut')), findsOneWidget);
      return (box, x);
    }

    testWidgets('a drag shorter than the touch slop still moves the handle', (tester) async {
      final api = _api();
      await _openEditor(tester, api);
      final (box, x) = await select(tester);
      final delta = x(6.5) - x(6.0); // 0.5 s = ~8 dp, well under the 18 dp slop
      expect(delta, lessThan(kTouchSlop));
      await tester.dragFrom(Offset(x(6.0), box.center.dy), Offset(delta, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('0:04.0 \u2013 0:06.5'), findsOneWidget);
      await _settleAutosave(tester);
      expect(api.cutBounds['c1']![1], closeTo(6.5, 0.011));
    });

    testWidgets('a long, slightly diagonal drag keeps following the finger', (tester) async {
      final api = _api();
      await _openEditor(tester, api);
      final (box, x) = await select(tester);
      final gesture = await tester.startGesture(Offset(x(4.0), box.center.dy)); // start handle
      for (var i = 1; i <= 12; i++) {
        await gesture.moveBy(Offset((x(2.0) - x(4.0)) / 12, 3)); // 2 s left, drifting down 36 dp
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.textContaining('0:02.0 \u2013 0:06.0'), findsOneWidget);
    });

    testWidgets('a handle cannot be dragged past the other one', (tester) async {
      final api = _api();
      await _openEditor(tester, api);
      final (box, x) = await select(tester);
      await tester.dragFrom(Offset(x(6.0), box.center.dy), Offset(x(1.0) - x(6.0), 0)); // end -> 1 s
      await tester.pumpAndSettle();
      expect(find.textContaining('0:04.0 \u2013 0:04.1'), findsOneWidget); // min cut 0.1 s
    });

    testWidgets('a drag that starts away from a handle scrubs and leaves the cut unchanged', (tester) async {
      final api = _api();
      await _openEditor(tester, api);
      final (box, x) = await select(tester);
      await tester.dragFrom(Offset(x(12.0), box.center.dy), Offset(x(15.0) - x(12.0), 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('0:04.0 \u2013 0:06.0'), findsOneWidget);
      await _settleAutosave(tester);
      expect(api.cutBounds, isEmpty);
    });

    testWidgets('a tap away from the handles still selects and deselects cuts', (tester) async {
      await _openEditor(tester, _api());
      final (box, x) = await select(tester);
      await tester.tapAt(Offset(x(15.0), box.center.dy));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('selected-cut')), findsNothing);
    });
  });

  testWidgets('dragging a cut handle adjusts and applies the cut', (tester) async {
    final api = _api();
    await _openEditor(tester, api);
    final timeline = find.byKey(const Key('cut-timeline'));
    final box = tester.getRect(timeline);
    double x(double s) => box.left + box.width * s / 20;

    // Select c1 (4-6 s) by tapping it, then drag its end handle from 6 s to 8 s.
    await tester.tapAt(Offset(x(5), box.center.dy));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('selected-cut')), findsOneWidget);
    await tester.dragFrom(Offset(x(6), box.center.dy), Offset(x(8) - x(6), 0));
    await tester.pumpAndSettle();

    expect(find.textContaining('0:04.0 \u2013 0:08.0'), findsOneWidget);
    expect(find.textContaining('Result 0:16 of 0:20'), findsOneWidget);
    await _settleAutosave(tester);
    expect(api.reviewed['c1'], isTrue);
    expect(api.cutBounds['c1']![0], 4.0);
    expect(api.cutBounds['c1']![1], closeTo(8.0, 0.1));

    // Nudge the start 0.1 s later.
    await tester.tap(find.byTooltip('Start later'));
    await tester.pumpAndSettle();
    expect(find.textContaining('0:04.1 \u2013'), findsOneWidget);

    await tester.tap(find.text('Export video'));
    await tester.pumpAndSettle();
    final ranges = _videoRanges(api.savedManifests.single);
    expect(ranges.first, [0.0, 4.1]);
    expect(ranges.last[0], closeTo(8.0, 0.1));
  });

  testWidgets('captions can be edited, shown, styled, and reach the export', (tester) async {
    final api = _api();
    await _openEditor(tester, api);
    await tester.tap(find.text('Captions'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Edit caption'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('caption-text-field')), '  Hello   from\nStoryForge ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Hello from StoryForge'), findsOneWidget);
    expect(find.text('Edited'), findsOneWidget);

    await tester.tap(find.text('Show in video'));
    await tester.pumpAndSettle();
    // The preview overlays the shown caption at the playhead (0 s is inside 0-4 s).
    expect(_previewLines(tester).join(' '), 'Hello from StoryForge');

    await tester.tap(find.text('Top'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('L'));
    await tester.pumpAndSettle();
    final previewLines = _previewLines(tester); // what the user sees at size L

    await _settleAutosave(tester);
    // Debounced: the text edit and the show toggle go out as one PATCH.
    expect(api.captionEdits, [('k1', 'Hello from StoryForge', true)]);

    await tester.tap(find.text('Export video'));
    await tester.pumpAndSettle();
    final tracks = api.savedManifests.single['tracks'] as List;
    final caps = tracks.firstWhere((t) => t['type'] == 'editorial_caption')['items'] as List;
    expect(caps, hasLength(1));
    expect(caps.single['text'], 'Hello from StoryForge');
    expect(caps.single['source_segment_ids'], ['s0']);
    expect(caps.single['position'], {'x': 0.5, 'y': 0.22});
    expect(caps.single['scale'], 1.25);
    expect([caps.single['start'], caps.single['end']], [0.0, 4.0]);
    // One layout for both: the export receives exactly the lines the preview drew.
    expect(caps.single['lines'], previewLines);
    expect(previewLines, layoutCaption('Hello from StoryForge', scale: 1.25));
  });

  testWidgets('a rejected empty caption edit is refused in the dialog', (tester) async {
    final api = _api();
    await _openEditor(tester, api);
    await tester.tap(find.text('Captions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit caption'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('caption-text-field')), '   ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text("A caption can't be empty"), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('[DEMO CAPTION] Hello'), findsOneWidget);
  });

  testWidgets('undo and redo step through edits', (tester) async {
    final api = _api();
    await _openEditor(tester, api);
    expect(find.textContaining('Result 0:20 of 0:20'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Cut').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Result 0:18 of 0:20'), findsOneWidget);

    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Result 0:20 of 0:20'), findsOneWidget);
    await tester.tap(find.byTooltip('Redo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Result 0:18 of 0:20'), findsOneWidget);
    await _settleAutosave(tester);
    expect(find.text('Saved'), findsOneWidget);
  });

  testWidgets('unsynced local edits are restored when the editor reopens', (tester) async {
    final api = _api();
    final drafts =
        MemoryDraftStore()
          ..drafts['p1'] = {
            'synced': false,
            'doc': {
              'cuts': {
                'c1': {'start': 4.0, 'end': 6.0, 'accepted': true},
                'gone': {'start': 1.0, 'end': 2.0, 'accepted': true}, // removed by a re-analysis
              },
              'captions': {},
              'style': {'position': 'middle', 'size': 'small'},
            },
          };
    await _openEditor(tester, api, drafts: drafts);
    expect(find.text('Restored edits saved on this device'), findsOneWidget);
    expect(find.textContaining('Result 0:18 of 0:20'), findsOneWidget);
    await _settleAutosave(tester);
    expect(api.reviewed, {'c1': true}); // synced; the stale cut is ignored
    expect(drafts.drafts['p1']!['synced'], isTrue);
  });

  testWidgets('edits made earlier are shown when the editor is closed and reopened', (tester) async {
    final api = _api();
    await _openEditor(tester, api);
    // Edit a caption, show it, move it, and adjust a cut; then let autosave sync.
    await tester.tap(find.widgetWithText(FilledButton, 'Cut').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Captions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit caption').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('caption-text-field')), 'Reopen me');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show in video').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Top'));
    await tester.pumpAndSettle();
    await _settleAutosave(tester);
    expect(find.text('Saved'), findsOneWidget);

    // Leave the editor, then open it again (the project screen stays underneath).
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Result 0:18 of 0:20'), findsOneWidget); // the accepted cut
    await tester.tap(find.text('Captions'));
    await tester.pumpAndSettle();
    // Edited wording, not the suggestion: in the caption card and on the preview overlay.
    expect(find.descendant(of: find.byType(Card), matching: find.text('Reopen me')), findsOneWidget);
    expect(_previewLines(tester).join(' '), 'Reopen me');
    expect(find.text('[DEMO CAPTION] Hello'), findsNothing);
    final show = tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Show in video').first);
    expect(show.value, isTrue);
    expect(find.text('Edited'), findsOneWidget);
    // The style is part of the draft and also survives.
    final top = tester.widget<SegmentedButton<CaptionPosition>>(find.byType(SegmentedButton<CaptionPosition>));
    expect(top.selected, {CaptionPosition.top});
  });

  testWidgets('offline edits stay on the device and say so', (tester) async {
    final api = _api()..failEdits = true;
    final drafts = MemoryDraftStore();
    await _openEditor(tester, api, drafts: drafts);
    await tester.tap(find.widgetWithText(FilledButton, 'Cut').first);
    await tester.pumpAndSettle();
    await _settleAutosave(tester);
    expect(find.text('Saved on this device'), findsOneWidget);
    expect(drafts.drafts['p1']!['synced'], isFalse);
    expect((drafts.drafts['p1']!['doc'] as Map)['cuts']['c1']['accepted'], isTrue);

    api.failEdits = false; // back online: the retry timer syncs it
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(api.reviewed['c1'], isTrue);
    expect(find.text('Saved'), findsOneWidget);
  });
}
