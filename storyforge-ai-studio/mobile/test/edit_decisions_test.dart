import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/models.dart';
import 'package:storyforge_mobile/features/editor/edit_decisions.dart';
import 'package:storyforge_mobile/features/editor/edit_plan.dart';
import 'package:storyforge_mobile/features/editor/editor_doc.dart';

/// Captions as (source start, source end, text), all grounded and shown.
EditDecisions _decisions(double duration, List<(double, double)> cuts, List<(double, double, String)> caps) {
  final analysis = AnalysisResult(
    segments: [TranscriptSegment(id: 's', start: 0, end: duration, text: 'x', isSpeech: true)],
    cuts: [
      for (final (i, (s, e)) in cuts.indexed)
        CutProposal(id: 'c$i', start: s, end: e, reason: 'r', cutType: 'pause', confidence: 1, accepted: true),
    ],
    captions: [
      for (final (i, (s, e, t)) in caps.indexed)
        EditorialCaption(id: 'k$i', start: s, end: e, text: t, segmentIds: const ['s'], lowConfidence: false),
    ],
  );
  final doc = EditorDoc.fromAnalysis(analysis);
  final shown = EditorDoc(
    cuts: doc.cuts,
    captions: {for (final e in doc.captions.entries) e.key: e.value.copyWith(shown: true)},
  );
  // lineCache pre-filled so the test needs no font (layout is covered by caption_layout_test).
  final cache = {
    for (final (_, _, t) in caps) (t, 1.0): [t],
  };
  return EditDecisions.resolve(
    doc: shown,
    analysis: analysis,
    sourceDuration: duration,
    audio: AudioPreset.off,
    lineCache: cache,
  );
}

String? _at(EditDecisions d, double s) => d.captionAt(s)?.text;

void main() {
  // Mirrors backend tests/test_captions.py::test_layout_maps_source_time_across_cuts.
  test('captions follow the renderer across cuts: pieces, removed parts and slivers', () {
    final d = _decisions(
      8,
      [(2, 5)],
      [
        (0.5, 1.5, 'before the cut'),
        (1.5, 6.0, 'spans the cut'),
        (3.0, 4.0, 'inside the removed part'),
        (7.95, 9.0, 'sliver at the end'),
      ],
    );
    expect(d.keep, const [TimeRange(0, 2), TimeRange(5, 8)]);
    expect(d.removed, const [TimeRange(2, 5)]);
    expect(_at(d, 1.0), 'before the cut');
    expect(_at(d, 1.7), 'spans the cut'); // output 1.5-2.0
    expect(_at(d, 5.5), 'spans the cut'); // output 2.0-3.0 = source 5.0-6.0
    expect(_at(d, 6.2), isNull);
    expect(_at(d, 3.5), isNull); // removed by the cut
    expect(_at(d, 7.97), isNull); // 0.05 s sliver: dropped, as in the export
    expect(d.resultDuration, 5);
  });

  // Mirrors backend tests/test_captions.py::test_overlapping_captions_never_share_the_screen.
  test('one caption at a time: a caption that starts ends the previous one', () {
    final d = _decisions(10, const [], [
      (1.0, 3.0, 'first'),
      (2.0, 4.0, 'second'),
      (2.1, 6.0, 'third'), // leaves 0.1 s of "second": dropped
      (7.0, 9.0, 'fourth'),
      (7.5, 8.0, 'inner'), // cuts "fourth" short, not resumed
    ]);
    expect(_at(d, 1.5), 'first');
    expect(_at(d, 2.05), isNull); // "second" would show for 0.1 s: dropped
    expect(_at(d, 2.5), 'third');
    expect(_at(d, 7.2), 'fourth');
    expect(_at(d, 7.7), 'inner');
    expect(_at(d, 8.5), isNull); // not resumed
  });

  test('the manifest is built from the same decisions', () {
    final d = _decisions(8, [(2, 5)], [(0.5, 1.5, 'before the cut')]);
    final m = d.toManifest(projectId: 'p', mediaId: 'm');
    final tracks = m['tracks'] as List;
    expect(
      [
        for (final i in (tracks.first as Map)['items'] as List) [i['start'], i['end']],
      ],
      [
        [0.0, 2.0],
        [5.0, 8.0],
      ],
    );
    final cap = (((tracks.last as Map)['items'] as List).single as Map);
    expect(
      [cap['text'], cap['lines'], cap['start'], cap['end']],
      [
        'before the cut',
        ['before the cut'],
        0.5,
        1.5,
      ],
    );
  });
}
