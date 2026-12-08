import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storyforge_mobile/features/style/style_controller.dart';
import 'package:storyforge_mobile/features/style/style_profile.dart';
import 'package:storyforge_mobile/features/style/style_summary_sheet.dart';

StyleProfile _profile() => StyleProfile(
  name: 'My style',
  analyzedAt: DateTime.utc(2026, 1, 1),
  pacing: const PacingStyle(
    status: DimensionStatus.partlyMatched('The edit is longer than the reference.'),
    avgShotLengthS: 2.1,
    pace: 'tight',
  ),
  zoomFraming: const ZoomFramingStyle(status: DimensionStatus.notMeasured('No speaker face was found.')),
  subtitleLook: const SubtitleLookStyle(
    status: DimensionStatus.matched(),
    hasSubtitles: true,
    wordsPerChunk: 2,
    textColor: 0xFFFFFFFF,
    highlightColor: 0xFFFFD400,
  ),
  music: const MusicStyle(status: DimensionStatus.matched(), hasMusic: true, levelDb: -18, duckClass: 'ducked'),
  format: const FormatStyle(status: DimensionStatus.matched(), shapeClass: 'vertical', durationS: 30),
  transitions: const TransitionsStyle(
    status: DimensionStatus.matched(),
    rates: {TransitionKind.crossDissolve: 0.25},
    hardCutRate: 0.75,
  ),
  structure: const StructureStyle(status: DimensionStatus.matched(), hasHookLine: true),
  notMatched: const [NotMatchedItem(kind: 'Animated text', reason: 'The app cannot animate text.', count: 2)],
);

Future<void> _pump(
  WidgetTester tester,
  StyleFlowState state, {
  bool hasTrack = true,
  void Function(String, bool)? onSwitch,
  VoidCallback? onRetry,
}) async {
  tester.view.physicalSize = const Size(900, 6000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: StyleSummaryView(
          state: state,
          scroll: ScrollController(),
          styledSeconds: 34,
          hasMusicTrack: hasTrack,
          onSwitch: onSwitch ?? (_, _) {},
          onApply: () {},
          onRemove: () {},
          onSave: (_) async => true,
          onChooseMusic: () {},
          onTryAgainStructure: onRetry ?? () {},
          onStartClipAnalysis: () {},
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('shows ten rows, statuses, switches, notes and the Beta label', (tester) async {
    final p = _profile();
    final calls = <String>[];
    await _pump(
      tester,
      StyleFlowState(phase: StylePhase.ready, profile: p, onDimensions: defaultOnDimensions(p)),
      hasTrack: false,
      onSwitch: (k, on) => calls.add('$k:$on'),
    );
    for (final k in kStyleDimensionKeys) {
      expect(find.byKey(Key('style-row-$k')), findsOneWidget);
    }
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Not measured'), findsWidgets);
    expect(find.text('Partly matched'), findsOneWidget);
    expect(find.text('The edit is longer than the reference.'), findsOneWidget);
    expect(find.text('No speaker face was found.'), findsOneWidget);
    expect(find.textContaining('Animated text'), findsOneWidget);
    expect(find.byKey(const Key('style-cannot-add')), findsOneWidget);
    expect(find.byKey(const Key('style-copy-nothing')), findsOneWidget);
    expect(find.byKey(const Key('style-opening-habit')), findsOneWidget);
    expect(find.text('Reference: 30.0 s. Your styled edit: 34.0 s.'), findsOneWidget);
    expect(find.byKey(const Key('style-choose-music')), findsOneWidget);
    expect(find.byKey(const Key('style-transition-shares')), findsOneWidget);

    final off = tester.widget<Switch>(find.byKey(const Key('style-switch-zoom_framing')));
    expect(off.value, isFalse);
    expect(off.onChanged, isNull);
    final on = tester.widget<Switch>(find.byKey(const Key('style-switch-pacing')));
    expect(on.value, isTrue);

    await tester.tap(find.byKey(const Key('style-switch-pacing')));
    expect(calls, ['pacing:false']);
  });

  testWidgets('Structure shows Try again after a connection problem', (tester) async {
    final p = _profile();
    var retried = 0;
    await _pump(
      tester,
      StyleFlowState(
        phase: StylePhase.applied,
        profile: p,
        onDimensions: defaultOnDimensions(p),
        structure: const StructureInfo(phase: StructurePhase.waitingForConnection, tryAgain: true),
      ),
      onRetry: () => retried++,
    );
    expect(find.textContaining('Waiting for a connection'), findsOneWidget);
    await tester.tap(find.byKey(const Key('style-structure-retry')));
    expect(retried, 1);
    expect(find.byKey(const Key('style-remove')), findsOneWidget);
  });
}
