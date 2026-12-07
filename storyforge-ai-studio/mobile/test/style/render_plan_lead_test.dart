import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/edit/subtitle_overlay.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';

const _c1 = PlanClip(id: 'c1', uri: 'file:///c1.mp4', durationS: 10, width: 1080, height: 1920);
const _c2 = PlanClip(id: 'c2', uri: 'file:///c2.mp4', durationS: 6, width: 1080, height: 1920);

// c1 keeps 0-3 and 4-10 (cut 3-4); c2 keeps 0-6. Segments: seg_0, seg_1, seg_2.
const _cut = PlanSuggestion(id: 'cut1', kind: 'cut.silence', clipId: 'c1', start: 3, end: 4);
const _sub = PlanSuggestion(
  id: 'sub1',
  kind: 'subtitle',
  clipId: 'c1',
  start: 5,
  end: 6,
  payload: {
    'text': 'hi',
    'words': [
      {'t': 'hi', 's': 5.0, 'e': 5.5},
    ],
  },
);

RenderPlan _build({List<String>? lead}) =>
    lead == null
        ? buildRenderPlan(
          projectId: 'p',
          clips: const [_c1, _c2],
          suggestions: const [_cut, _sub],
          settings: const PlanSettings(switches: {'cuts': true, 'subtitles': true}),
        )
        : buildRenderPlan(
          projectId: 'p',
          clips: const [_c1, _c2],
          suggestions: const [_cut, _sub],
          settings: const PlanSettings(switches: {'cuts': true, 'subtitles': true}),
          leadSegmentIds: lead,
        );

void main() {
  test('empty or unknown leadSegmentIds build the same plan as not passing it', () {
    final base = _build().json;
    expect(_build(lead: const []).json, base);
    expect(_build(lead: const ['nope']).json, base);
  });

  test('the lead segment plays first, ids and total length are kept, out times are recomputed', () {
    final plain = _build();
    final moved = _build(lead: const ['seg_1']);
    final segs = moved.timeline.segments;
    expect([for (final s in segs) s.id], ['seg_1', 'seg_0', 'seg_2']);
    expect(segs[0].outStart, 0);
    expect(segs[1].outStart, 6);
    expect(segs[2].outStart, 9);
    expect(moved.durationS, plain.durationS);
  });

  test('timeOf and outputTimeFor map by source order when segments play out of order', () {
    final moved = _build(lead: const ['seg_1']);
    expect(moved.timeline.timeOf('c1', 5), 1);
    expect(moved.timeline.timeOf('c1', 1), 7);
    expect(moved.timeline.timeOf('c1', 3.5), 0); // cut: the next kept moment in source order is seg_1
    expect(outputTimeFor(moved, 'c1', 3.5), 0);
    expect(moved.timeline.timeOf('c2', 2), 11);
    expect(moved.timeline.timeOf('c2', 7), isNull);
  });

  test('subtitles and their words move with the line', () {
    Map<String, dynamic> sub(RenderPlan p) =>
        (((p.json['overlays']! as Map)['subtitles']! as List).single as Map).cast();
    expect(sub(_build())['start'], 4);
    final moved = sub(_build(lead: const ['seg_1']));
    expect(moved['start'], 1);
    expect(moved['end'], 2);
    final w = ((moved['payload'] as Map)['out_words'] as List).single as Map;
    expect(w['s'], 1);
    expect(w['e'], 1.5);
  });

  test('music speech ranges and used ranges follow the moved line', () {
    final plan = buildRenderPlan(
      projectId: 'p',
      clips: const [_c1, _c2],
      suggestions: const [_cut],
      settings: const PlanSettings(
        switches: {'cuts': true, 'music': true},
        music: MusicChoice(path: 'm.mp3'),
        speechByClip: {
          'c1': [(5.0, 6.0)],
        },
      ),
      leadSegmentIds: const ['seg_1'],
    );
    expect(((plan.json['music']! as Map)['speech']! as List).single, [1, 2]);
    expect(usedRanges(plan)['c1'], (start: 0.0, end: 10.0));
  });
}
