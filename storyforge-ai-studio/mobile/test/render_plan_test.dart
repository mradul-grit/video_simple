import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';

const _clips = [
  PlanClip(id: 'c1', uri: 'content://1', durationS: 10, width: 1080, height: 1920),
  PlanClip(id: 'c2', uri: 'content://2', durationS: 8, width: 1920, height: 1080),
  PlanClip(id: 'c3', uri: 'content://3', durationS: 6, width: 1080, height: 1920, rotation: 0),
];

List<PlanSuggestion> _cuts() => const [
  PlanSuggestion(id: 's1', kind: 'cut.silence', clipId: 'c1', start: 2, end: 3),
  PlanSuggestion(id: 's2', kind: 'cut.filler', clipId: 'c2', start: 0, end: 1),
  PlanSuggestion(id: 's3', kind: 'cut.retake', clipId: 'c2', start: 4, end: 4.5, status: 'off'),
];

void main() {
  const on = PlanSettings(switches: {'cuts': true, 'subtitles': true}, autoZoom: false);

  test('3 clips with 2 cuts give the right segments and duration', () {
    final plan = buildRenderPlan(projectId: 'p', clips: _clips, suggestions: _cuts(), settings: on);
    final segs = plan.timeline.segments.map((s) => (s.clipId, s.srcStart, s.srcEnd, s.outStart)).toList();
    expect(segs, [('c1', 0.0, 2.0, 0.0), ('c1', 3.0, 10.0, 2.0), ('c2', 1.0, 8.0, 9.0), ('c3', 0.0, 6.0, 16.0)]);
    expect(plan.durationS, 22.0); // 2 + 7 + 7 + 6; the 'off' retake cut is ignored

    // Source times map across the cuts: a range over the 2-3 s cut is split, short pieces dropped.
    expect(plan.timeline.mapRange('c1', 1.0, 5.0), [(1.0, 2.0), (2.0, 4.0)]);
    expect(plan.timeline.mapRange('c1', 1.9, 3.1), isEmpty);
    expect(plan.timeline.mapRange('c2', 0.0, 3.0), [(9.0, 11.0)]);

    // Landscape clip is cropped to 9:16 around the face; portrait clips are untouched.
    final landscape = plan.json['video']! as List;
    final crop = (landscape[2] as Map)['crop'] as Map;
    expect((crop['w']! as double) / (crop['h']! as double) * (1920 / 1080), closeTo(9 / 16, 0.01));
    expect((landscape[0] as Map)['crop'], {'x': 0.0, 'y': 0.0, 'w': 1.0, 'h': 1.0});

    // Written for the one-off schema validation (scripts/validate_plan_schema.py).
    Directory('build').createSync();
    File('build/plan_sample.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(plan.json));
  });

  test('switches decide what applies, per-item status overrides them', () {
    PlanSettings s(Map<String, bool> sw) => PlanSettings(switches: sw, autoZoom: false);
    double total(Map<String, bool> sw) =>
        buildRenderPlan(projectId: 'p', clips: _clips, suggestions: _cuts(), settings: s(sw)).durationS;

    expect(total({'cuts': false}), 24.0); // category off: no cuts
    expect(total({'cuts': true, 'cut.filler': false}), 23.0); // only the silence cut
    expect(total({}), 24.0); // a category that is not listed is off
    final forced = [
      ..._cuts(),
      const PlanSuggestion(id: 's4', kind: 'cut.silence', clipId: 'c3', start: 0, end: 2, status: 'on'),
    ];
    expect(
      buildRenderPlan(projectId: 'p', clips: _clips, suggestions: forced, settings: s({'cuts': false})).durationS,
      22.0,
    );
  });

  test('overlays follow the cuts; auto zoom alternates; music needs its switch', () {
    final subs = [
      const PlanSuggestion(id: 'w1', kind: 'subtitle', clipId: 'c1', start: 1.0, end: 4.0, payload: {'text': 'hello'}),
      const PlanSuggestion(id: 'w2', kind: 'subtitle', clipId: 'c1', start: 2.1, end: 2.9), // fully cut
    ];
    final plan = buildRenderPlan(
      projectId: 'p',
      clips: _clips,
      suggestions: [..._cuts(), ...subs],
      settings: const PlanSettings(
        switches: {'cuts': true, 'subtitles': true},
        music: MusicChoice(path: '/m.mp3'),
        speechByClip: {
          'c1': [(0.0, 2.0)],
        },
      ),
    );
    final subtitles = (plan.json['overlays']! as Map)['subtitles'] as List;
    expect(subtitles.map((i) => (i as Map)['id']), ['w1', 'w1_1']); // split in two by the cut
    expect((plan.json['video']! as List).map((v) => (v as Map)['zoom']), [1.0, 1.12, 1.0, 1.12]);
    expect(plan.json['music'], isNull); // 'music' switch is off

    // With music, light and a cleaned voice file on, for the schema check.
    final full = buildRenderPlan(
      projectId: 'p',
      clips: _clips,
      suggestions: [..._cuts(), ...subs],
      settings: const PlanSettings(
        switches: {'cuts': true, 'subtitles': true, 'music': true, 'light': true},
        music: MusicChoice(path: '/m.mp3'),
        speechByClip: {
          'c1': [(0.0, 2.0), (3.0, 9.0)],
        },
        voiceFiles: {'c1': '/clean_c1.m4a'},
        lightPreset: 'ring',
      ),
    );
    expect((full.json['music']! as Map)['speech'], [
      [0.0, 2.0],
      [2.0, 8.0],
    ]);
    expect(full.json['light'], {'preset': 'ring', 'strength': 0.6});
    Directory('build').createSync();
    File('build/plan_sample2.json').writeAsStringSync(jsonEncode(full.json));
  });
}
