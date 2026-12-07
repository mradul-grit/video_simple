import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/analysis/clip_result.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/suggestions.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';
import 'package:storyforge_mobile/features/style/structure_planner.dart';
import 'package:storyforge_mobile/features/style/style_profile.dart';

const _clip = PlanClip(id: 'c1', uri: 'file:///c1.mp4', durationS: 30, width: 1080, height: 1920);

// Six lines of 5 s; a word every 0.5 s.
ClipResult _result() {
  final segments = <ClipSegment>[];
  for (var l = 0; l < 6; l++) {
    final words = [for (var w = 0; w < 10; w++) ClipWord('w${l}_$w', l * 5 + w * 0.5, l * 5 + w * 0.5 + 0.4, 0.9)];
    segments.add(ClipSegment(start: l * 5.0, end: l * 5.0 + 4.9, text: 'line $l', words: words));
  }
  return ClipResult(
    durationS: 30,
    language: 'en',
    languageProbability: 1,
    segments: segments,
    pauses: const [],
    fillers: const [],
    speech: const [(0, 30)],
    provenance: const {},
  );
}

RenderPlan _planFor(EditSettings s, List<EditItem> items, List<LeadSpan> lead) => buildRenderPlan(
  projectId: 'p',
  clips: const [_clip],
  suggestions: [
    for (final i in items)
      PlanSuggestion(
        id: i.id,
        kind: i.kind,
        clipId: i.clipId,
        start: i.start,
        end: i.end,
        status: itemOn(i, s) ? 'on' : 'off',
      ),
  ],
  settings: PlanSettings(switches: {'cuts': s.cuts}, autoZoom: s.autoZoom),
  leadSpans: lead,
);

StyleProfile _profile({double? avgShot, double? duration, double? punchIn = 0.5}) => StyleProfile(
  name: 'ref',
  analyzedAt: DateTime.utc(2025),
  pacing: PacingStyle(status: const DimensionStatus.matched(), avgShotLengthS: avgShot, medianKeptPauseS: 0.2),
  zoomFraming: ZoomFramingStyle(status: const DimensionStatus.matched(), punchInRate: punchIn, punchInStrength: 1.2),
  format: FormatStyle(status: const DimensionStatus.matched(), durationS: duration),
  structure: const StructureStyle(status: DimensionStatus.matched(), hasHookLine: true),
);

StructureResult _run(
  StyleProfile p, {
  Set<String> on = const {'pacing', 'zoom_framing', 'structure'},
  Map<int, double>? priorities,
  Map<String, dynamic>? hook,
  List<EditItem> items = const [],
  EditSettings settings = const EditSettings(),
}) => planStructure(
  profile: p,
  settings: settings,
  onDimensions: on,
  results: {'c1': _result()},
  clipOrder: const ['c1'],
  items: items,
  buildPlan: _planFor,
  priorities: priorities,
  prioritiesMissingReason: 'offline',
  hook: hook,
);

void main() {
  test('framing changes reach 1.2x the reference shot length, 0.8 s from every boundary, removing no time', () {
    final r = _run(_profile(avgShot: 5));
    final f = r.framing!;
    expect(f.goalReached, isTrue);
    expect(f.avgShotBeforeS, 30);
    expect(f.avgShotAfterS!, lessThanOrEqualTo(6 + 1e-9));
    expect(f.changes.length, 4);
    final times = [for (final c in f.changes) c.timeS]..sort();
    for (var i = 0; i < times.length; i++) {
      expect(times[i], greaterThanOrEqualTo(0.8));
      expect(30 - times[i], greaterThanOrEqualTo(0.8));
      if (i > 0) expect(times[i] - times[i - 1], greaterThanOrEqualTo(0.8));
    }
    final plain = _planFor(const EditSettings(), const [], const []);
    final styled = _planFor(const EditSettings(), r.items, const []);
    expect(styled.durationS, closeTo(plain.durationS, 1e-9));
    expect(styled.timeline.segments.length, 5);
    expect(r.items.every((i) => i.kind == 'zoom.step'), isTrue);
    // Same input, same result.
    expect(_run(_profile(avgShot: 5)).structure, r.structure);
  });

  test('nothing is added when the edit is already near the reference or the dimensions are off', () {
    expect(_run(_profile(avgShot: 40)).framing!.changes, isEmpty);
    expect(_run(_profile(avgShot: 5), on: const {'structure'}).framing, isNull);
    expect(_run(_profile(avgShot: 5, punchIn: 0)).framing, isNull);
  });

  test('stops when no word boundary is 0.8 s from the others', () {
    final f = _run(_profile(avgShot: 0.5)).framing!;
    expect(f.goalReached, isFalse);
    final times = [for (final c in f.changes) c.timeS]..sort();
    for (var i = 1; i < times.length; i++) {
      expect(times[i] - times[i - 1], greaterThanOrEqualTo(0.8));
    }
  });

  test('over 1.15x the reference: trims whole lines by ascending priority, never the hook', () {
    final prio = {1: 0.9, 2: 0.1, 3: 0.2, 4: 0.3, 5: 0.0, 6: 0.8};
    final hook = {'clip_id': 'c1', 'start': 25.0, 'end': 29.9}; // line 6
    final r = _run(_profile(avgShot: 30, duration: 20), priorities: prio, hook: hook);
    expect(r.settings.cuts, isTrue);
    final lines = transcriptLines({'c1': _result()}, const ['c1']);
    final starts = {for (final l in lines) l.index: l};
    expect([for (final t in r.structure.trims) t.lineIndices.single], [5, 2, 3, 4].take(r.structure.trims.length));
    for (final t in r.structure.trims) {
      final l = starts[t.lineIndices.single]!;
      expect((t.start, t.end), (l.start, l.end));
      expect(t.lineIndices.single, isNot(6));
    }
    final removed = r.structure.trims.fold<double>(0, (a, t) => a + (t.end - t.start));
    expect(removed, lessThanOrEqualTo(0.6 * 29.4 + 1e-9));
    expect(r.durationAfterS!, lessThan(r.durationBeforeS!));
    expect(r.items.where((i) => i.kind == 'cut.trim').length, r.structure.trims.length);
    expect(r.structure.hookMoveOn, isTrue);
    expect(r.structure.hookLineId, 'line_6');
    expect(r.leadSpans.single, (clipId: 'c1', start: 25.0, end: 29.9));
  });

  test('the hook moves to the front and the length does not change', () {
    final hook = {'clip_id': 'c1', 'start': 15.0, 'end': 19.9};
    final r = _run(_profile(avgShot: 30, duration: 30), hook: hook);
    final moved = _planFor(r.settings, r.items, r.leadSpans);
    final plain = _planFor(r.settings, r.items, const []);
    expect(moved.timeline.segments.first.srcStart, 15);
    expect(moved.durationS, closeTo(plain.durationS, 1e-9));
  });

  test('missing priorities, no hook and a shorter edit are reported', () {
    final over = _run(_profile(avgShot: 30, duration: 20));
    expect(over.structure.trims, isEmpty);
    expect(over.status.isPartlyMatched, isTrue);
    expect(over.status.reason, contains('rankings are missing (offline)'));
    expect(over.status.reason, contains('no hook line'));
    final short = _run(_profile(avgShot: 30, duration: 100), hook: {'clip_id': 'c1', 'start': 0.0, 'end': 4.9});
    expect(short.structure.trims, isEmpty);
    expect(short.status.reason, contains('adds no content'));
    expect(short.status.reason, contains('30 s'));
    expect(short.status.reason, contains('100 s'));
  });

  test('a Not_Measured structure changes nothing', () {
    final p = _profile(avgShot: 30, duration: 20).copyWith(structure: const StructureStyle.notMeasured());
    final r = _run(p, priorities: {1: 0}, hook: {'clip_id': 'c1', 'start': 25.0, 'end': 29.9});
    expect(r.structure.trims, isEmpty);
    expect(r.structure.hookMoveOn, isFalse);
    expect(r.settings, const EditSettings());
  });

  test('trim and zoom.step items follow the cuts switch and the per-item override', () {
    const trim = EditItem(id: 't', kind: 'cut.trim', clipId: 'c1', start: 0, end: 1, label: 'x');
    const step = EditItem(id: 'z', kind: 'zoom.step', clipId: 'c1', start: 2, end: 2, label: 'x');
    expect(itemOn(trim, const EditSettings()), isTrue);
    expect(itemOn(step, const EditSettings(cuts: false)), isFalse);
    expect(itemOn(trim, const EditSettings(overrides: {'t': false})), isFalse);
    expect(categoryOn('zoom.step', const EditSettings(cuts: false)), isFalse);
  });
}
