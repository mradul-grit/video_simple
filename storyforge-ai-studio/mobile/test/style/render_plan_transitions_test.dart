import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';
import 'package:storyforge_mobile/features/style/style_profile.dart';

const _c1 = PlanClip(id: 'c1', uri: 'file:///c1.mp4', durationS: 10, width: 1080, height: 1920);
const _c2 = PlanClip(id: 'c2', uri: 'file:///c2.mp4', durationS: 6, width: 1080, height: 1920);
// Segments: seg_0 c1 0-3, seg_1 c1 4-10, seg_2 c2 0-0.4 after the cut 0.4-6.
const _cut1 = PlanSuggestion(id: 'cut1', kind: 'cut.silence', clipId: 'c1', start: 3, end: 4);
const _cut2 = PlanSuggestion(id: 'cut2', kind: 'cut.silence', clipId: 'c2', start: 0.4, end: 6);
const _settings = PlanSettings(switches: {'cuts': true}, autoZoom: false);

RenderPlan _build({Map<String, PlanTransitionSpec> transitions = const {}}) => buildRenderPlan(
  projectId: 'p',
  clips: const [_c1, _c2],
  suggestions: const [_cut1, _cut2],
  settings: _settings,
  transitions: transitions,
);

void main() {
  test('no transitions: no key, same JSON as before', () {
    final base = _build();
    expect(base.json.containsKey('transitions'), isFalse);
    expect(jsonEncode(_build(transitions: const {}).json), jsonEncode(base.json));
  });

  test('transitions are written centred on the join, limited and in play order', () {
    final plan = _build(
      transitions: const {
        'seg_0': PlanTransitionSpec(kind: TransitionKind.crossDissolve, durationS: 0.3),
        'seg_1': PlanTransitionSpec(kind: TransitionKind.flash, durationS: 2.0),
        'seg_2': PlanTransitionSpec(kind: TransitionKind.zoom, durationS: 0.3), // last: no join
        'nope': PlanTransitionSpec(kind: TransitionKind.zoom, durationS: 0.3),
      },
    );
    final t = (plan.json['transitions']! as List).cast<Map<String, Object?>>();
    expect(t, hasLength(2));
    expect(t[0], {
      'boundary_id': 'seg_0',
      'out_segment': 'seg_0',
      'in_segment': 'seg_1',
      'kind': 'cross_dissolve',
      'time_s': 3.0,
      'duration_s': 0.3,
    });
    expect(t[1]['time_s'], 9.0);
    expect(t[1]['duration_s'], 0.4); // 0.6 s cap, then the 0.4 s shot after the join
    // Duration, audio and everything else is unchanged by transitions.
    final base = _build().json;
    expect(plan.durationS, _build().durationS);
    final withoutT = {...plan.json}..remove('transitions');
    expect(jsonEncode(withoutT), jsonEncode(base));
  });

  test('a too-short wanted duration is raised to 0.1 s', () {
    final plan = _build(
      transitions: const {'seg_0': PlanTransitionSpec(kind: TransitionKind.fadeColour, durationS: 0.01)},
    );
    expect(((plan.json['transitions']! as List).single as Map)['duration_s'], 0.1);
  });
}
