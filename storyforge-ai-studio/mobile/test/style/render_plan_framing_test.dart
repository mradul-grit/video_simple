import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';
import 'package:storyforge_mobile/features/style/style_profile.dart' show TransitionKind;
import 'package:storyforge_mobile/features/style/transition_planner.dart';

const _c1 = PlanClip(id: 'c1', uri: 'file:///c1.mp4', durationS: 10, width: 1080, height: 1920);
const _c2 = PlanClip(id: 'c2', uri: 'file:///c2.mp4', durationS: 6, width: 1080, height: 1920);
const _cut = PlanSuggestion(id: 'cut1', kind: 'cut.silence', clipId: 'c1', start: 3, end: 4);
const _step = PlanSuggestion(id: 'z1', kind: 'zoom.step', clipId: 'c1', start: 6, end: 6, status: 'on');
const _sub = PlanSuggestion(
  id: 'sub1',
  kind: 'subtitle',
  clipId: 'c1',
  start: 5.5,
  end: 6.5,
  payload: {
    'text': 'hello there',
    'words': [
      {'t': 'hello', 's': 5.5, 'e': 5.9},
      {'t': 'there', 's': 6.1, 'e': 6.5},
    ],
  },
);

RenderPlan _build(List<PlanSuggestion> s, {PlanSettings? settings, List<LeadSpan> span = const []}) => buildRenderPlan(
  projectId: 'p',
  clips: const [_c1, _c2],
  suggestions: s,
  settings: settings ?? const PlanSettings(switches: {'cuts': true, 'subtitles': true}),
  leadSpans: span,
);

void main() {
  test('without zoom.step the plan is the same, whatever else is given', () {
    final base = _build(const [_cut, _sub]);
    expect(
      _build(const [
        _cut,
        _sub,
        PlanSuggestion(id: 'z', kind: 'zoom.step', clipId: 'c1', start: 6, end: 6, status: 'off'),
      ]).json,
      base.json,
    );
    expect([for (final s in base.timeline.segments) s.id], ['seg_0', 'seg_1', 'seg_2']);
    expect(base.json.containsKey('transitions'), isFalse);
  });

  test('a framing change splits a range into contiguous segments and removes no time', () {
    final plain = _build(const [_cut, _sub]);
    final split = _build(const [_cut, _sub, _step]);
    final segs = split.timeline.segments;
    expect([for (final s in segs) s.id], ['seg_0', 'seg_1@6000', 'seg_1@10000', 'seg_2']);
    expect(segs[1].srcEnd, segs[2].srcStart);
    expect(segs[1].srcEnd, 6);
    expect(segs[1].framingChangeOut, isTrue);
    expect(segs[2].framingChangeOut, isFalse);
    expect(segs[1].zoom != segs[2].zoom, isTrue);
    expect(split.durationS, closeTo(plain.durationS, 1e-9));
    expect(segs[2].outStart, segs[1].outEnd);
  });

  test('subtitles that cross the split stay one item and keep their word times', () {
    Map<String, dynamic> sub(RenderPlan p) =>
        (((p.json['overlays']! as Map)['subtitles']! as List).single as Map).cast();
    final a = sub(_build(const [_cut, _sub]));
    final b = sub(_build(const [_cut, _sub, _step]));
    expect(b['id'], 'sub1');
    expect(b['start'], a['start']);
    expect(b['end'], a['end']);
    expect((b['payload'] as Map)['out_words'], (a['payload'] as Map)['out_words']);
  });

  test('no split without auto-zoom, for a photo, or when a piece would be too short', () {
    const off = PlanSettings(switches: {'cuts': true}, autoZoom: false);
    expect(_build(const [_cut, _step], settings: off).timeline.segments.length, 3);
    const tooClose = PlanSuggestion(id: 'z2', kind: 'zoom.step', clipId: 'c1', start: 4.05, end: 4.05, status: 'on');
    expect(_build(const [_cut, tooClose]).timeline.segments.length, 3);
    final photo = buildRenderPlan(
      projectId: 'p',
      clips: const [PlanClip(id: 'c1', uri: 'f', durationS: 10, width: 10, height: 10, isImage: true)],
      suggestions: const [_step],
      settings: const PlanSettings(),
    );
    expect(photo.timeline.segments.length, 1);
  });

  test('a lead span splits the range at the line and moves only the line', () {
    final plan = _build(const [_cut], span: const [(clipId: 'c1', start: 5, end: 7)]);
    final segs = plan.timeline.segments;
    expect((segs[0].clipId, segs[0].srcStart, segs[0].srcEnd), ('c1', 5.0, 7.0));
    expect(plan.durationS, _build(const [_cut]).durationS);
    expect(segs[0].framingChangeOut, isFalse);
  });

  test('a transition can sit at a framing change and is listed as one', () {
    final plain = _build(const [_cut, _step]);
    final boundaries = shotBoundaries(plain.timeline.segments);
    expect(
      [for (final b in boundaries) b.kind],
      [ShotBoundaryKind.segmentJoin, ShotBoundaryKind.framingChange, ShotBoundaryKind.segmentJoin],
    );
    final plan = buildRenderPlan(
      projectId: 'p',
      clips: const [_c1, _c2],
      suggestions: const [_cut, _step],
      settings: const PlanSettings(switches: {'cuts': true}),
      transitions: {'seg_1@6000': const PlanTransitionSpec(kind: TransitionKind.flash, durationS: 0.3)},
    );
    final t = (plan.json['transitions']! as List).single as Map;
    expect(t['out_segment'], 'seg_1@6000');
    expect(t['in_segment'], 'seg_1@10000');
    expect(t['time_s'], plan.timeline.segments[1].outEnd);
    expect(plan.durationS, plain.durationS);
  });

  test('framing changes are eligible for transitions by default and can be switched out', () {
    final b = shotBoundaries(_build(const [_cut, _step]).timeline.segments);
    const rates = {TransitionKind.flash: 1.0};
    expect(assignTransitions(b, rates, const {}).boundaryCount, 3);
    final without = assignTransitions(b, rates, const {}, drawFramingChanges: false);
    expect(without.boundaryCount, 2);
    expect(without.status.isPartlyMatched, isTrue);
  });
}
