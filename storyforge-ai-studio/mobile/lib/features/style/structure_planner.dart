/// Plans the structure of the Styled_Edit: Framing_Changes (Requirement 4.4 to 4.6), the Hook_Line
/// move and Length_Trims (Requirement 13). Pure and deterministic: the same inputs always give the
/// same plan. No I/O, no Riverpod.
///
/// A Framing_Change is a `zoom.step` item. `buildRenderPlan` splits the kept range at it into two
/// consecutive segments of the same clip, so it is a real Shot_Boundary in the preview and the
/// export, removes no time, and the voice plays through it. A Length_Trim is a `cut.trim` item.
/// The Hook_Line move is a lead span for `buildRenderPlan`.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../analysis/clip_result.dart';
import '../edit/edit_settings.dart';
import '../edit/suggestions.dart' show EditItem, imageEnd, itemOn;
import '../editor/render_plan.dart' show LeadSpan, PlanSegment, RenderPlan;
import 'style_applier.dart' show DimensionResult;
import 'style_profile.dart';

/// A Framing_Change sits at least this far from every other Shot_Boundary (Requirement 4.5).
const double kFramingMinGapS = 0.8;

/// Framing_Changes are added until the average shot length is at most this times the reference's
/// (Requirement 4.4).
const double kShotLengthGoal = 1.2;

/// The edit is shortened when it is longer than this times the reference's duration (13.4, 13.5).
const double kLengthTriggerRatio = 1.15;

/// A style is Partly_Matched when the edit is shorter than this share of the reference (13.10).
const double kLengthShortRatio = 0.85;

/// Length_Trims together remove at most this share of the speech the edit kept before them (13.8).
const double kTrimSpeechCap = 0.6;

/// Rank given to a line the server did not rank: neither protected nor targeted.
const double kDefaultLinePriority = 0.5;

/// Builds the plan for [settings], [items] and the lead spans (see `buildRenderPlan`). The
/// caller supplies the same builder it uses for the preview, so lengths here are the real ones.
typedef StructurePlanBuilder = RenderPlan Function(EditSettings settings, List<EditItem> items, List<LeadSpan> lead);

// ---------------------------------------------------------------------------
// Transcript lines
// ---------------------------------------------------------------------------

/// One numbered line of the project's transcript, as the editorial AI pass numbers them: the
/// clips' segments with text, in clip order, counted from 1.
@immutable
class TranscriptLine {
  const TranscriptLine({
    required this.index,
    required this.clipId,
    required this.start,
    required this.end,
    required this.text,
  });

  final int index;
  final String clipId;
  final double start;
  final double end;
  final String text;

  double get length => end - start;
}

/// The Transcript_Lines of a project. Numbering matches the server's (`run_project_ai`), which
/// skips segments without text.
List<TranscriptLine> transcriptLines(Map<String, ClipResult> results, List<String> clipOrder) {
  final out = <TranscriptLine>[];
  for (final id in clipOrder) {
    final r = results[id];
    if (r == null) continue;
    for (final s in r.segments) {
      final text = s.text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
      if (text.isEmpty) continue;
      out.add(TranscriptLine(index: out.length + 1, clipId: id, start: s.start, end: s.end, text: text));
    }
  }
  return out;
}

/// The line the editorial AI pass named as the hook. [hook] is its span as the server returns it
/// (`ProjectAi.hook`: `clip_id`, `start`, `end`). Null when there is none or no line matches.
TranscriptLine? findHookLine(List<TranscriptLine> lines, Map<String, dynamic>? hook) {
  if (hook == null) return null;
  final clip = hook['clip_id'];
  final start = hook['start'], end = hook['end'];
  if (clip is! String || start is! num || end is! num) return null;
  for (final l in lines) {
    if (l.clipId == clip && (l.start - start).abs() < 0.01 && (l.end - end).abs() < 0.01) return l;
  }
  return null;
}

/// `line_<number>` for [StructurePlan.hookLineId].
String hookLineIdOf(TranscriptLine l) => 'line_${l.index}';

/// The line a stored [StructurePlan.hookLineId] names, null when it no longer exists.
TranscriptLine? hookLineFor(StructurePlan structure, List<TranscriptLine> lines) {
  final id = structure.hookLineId;
  if (id == null) return null;
  for (final l in lines) {
    if (hookLineIdOf(l) == id) return l;
  }
  return null;
}

/// The lead span of the Hook_Line for `buildRenderPlan`'s `leadSpans`: empty unless the move is on
/// and the line exists.
List<LeadSpan> hookLeadSpans(StructurePlan structure, List<TranscriptLine> lines) {
  if (!structure.hookMoveOn) return const [];
  final l = hookLineFor(structure, lines);
  return l == null ? const [] : [(clipId: l.clipId, start: l.start, end: l.end)];
}

// ---------------------------------------------------------------------------
// Framing_Changes (Requirement 4.4 to 4.6)
// ---------------------------------------------------------------------------

/// What [planFramingChanges] decided.
@immutable
class FramingPlan {
  const FramingPlan({
    required this.changes,
    required this.avgShotBeforeS,
    required this.avgShotAfterS,
    required this.goalReached,
  });

  /// In the order they were placed.
  final List<FramingChange> changes;

  /// Average shot length before and after adding [changes]; null when the edit has no shots.
  final double? avgShotBeforeS;
  final double? avgShotAfterS;

  /// True when the average shot length is at most 1.2 times the reference's. False means no
  /// Word_Boundary was left at least 0.8 s from every other Shot_Boundary.
  final bool goalReached;
}

/// Places Framing_Changes at Word_Boundaries until the edit's average shot length (its duration
/// divided by its number of shots) is at most [kShotLengthGoal] times [referenceAvgShotS], or no
/// Word_Boundary is left at least [minGapS] from every other Shot_Boundary.
///
/// [segments] are the plan's segments in playing order, built with no Framing_Changes (any in them
/// count as ordinary Shot_Boundaries). [fullPictureEdges] are the starts and ends of full-screen
/// pictures (clip time); they are Shot_Boundaries too. Each new change goes where it is furthest
/// from the Shot_Boundaries around it (the middle of the longest shot first), the earliest on a tie,
/// so the changes spread evenly and the same input gives the same result. A change never removes
/// time: it is a split inside a kept range (Requirement 4.6).
FramingPlan planFramingChanges({
  required List<PlanSegment> segments,
  required Map<String, ClipResult> results,
  required double? referenceAvgShotS,
  List<({String clipId, double timeS})> fullPictureEdges = const [],
  double minGapS = kFramingMinGapS,
}) {
  final duration = segments.fold<double>(0, (a, s) => a + s.length);

  // Per segment: its Shot_Boundaries inside it (picture edges), in source time.
  final inner = <List<double>>[
    for (final s in segments)
      [
        for (final e in fullPictureEdges)
          if (e.clipId == s.clipId && e.timeS > s.srcStart && e.timeS < s.srcEnd) e.timeS,
      ],
  ];
  final edgeCount = inner.fold<int>(0, (a, l) => a + l.length);
  final shots = segments.length + edgeCount;
  if (segments.isEmpty || duration <= 0) {
    return const FramingPlan(changes: [], avgShotBeforeS: null, avgShotAfterS: null, goalReached: false);
  }
  final before = duration / shots;
  final ref = referenceAvgShotS;
  if (ref == null || ref <= 0) {
    return FramingPlan(changes: const [], avgShotBeforeS: before, avgShotAfterS: before, goalReached: true);
  }
  final goal = ref * kShotLengthGoal;
  // Shots needed so that duration / shots <= goal (a tiny margin keeps an exact fit from adding one).
  final needed = (duration / goal - 1e-9).ceil() - shots;
  if (needed <= 0) {
    return FramingPlan(changes: const [], avgShotBeforeS: before, avgShotAfterS: before, goalReached: true);
  }

  // Word_Boundaries per clip: the moment between two consecutive words.
  final boundaries = <String, List<double>>{};
  for (final id in {for (final s in segments) s.clipId}) {
    final words = (results[id]?.words.toList() ?? <ClipWord>[])..sort((a, b) => a.start.compareTo(b.start));
    boundaries[id] = [
      for (var i = 0; i + 1 < words.length; i++) _ms((words[i].end + math.max(words[i].end, words[i + 1].start)) / 2),
    ];
  }

  final chosen = <FramingChange>[];
  while (chosen.length < needed) {
    double bestGap = -1;
    int? bestSeg;
    double bestT = 0;
    for (var i = 0; i < segments.length; i++) {
      final s = segments[i];
      final marks = [s.srcStart, s.srcEnd, ...inner[i]];
      for (final t in boundaries[s.clipId] ?? const <double>[]) {
        if (t <= s.srcStart || t >= s.srcEnd) continue;
        var gap = double.infinity;
        for (final m in marks) {
          gap = math.min(gap, (t - m).abs());
        }
        // Compare in whole milliseconds so float noise never flips a tie.
        final g = (gap * 1000).round() / 1000;
        if (g + 1e-9 < minGapS) continue;
        if (g > bestGap + 1e-9) {
          bestGap = g;
          bestSeg = i;
          bestT = t;
        }
      }
    }
    final seg = bestSeg;
    if (seg == null) break;
    inner[seg].add(bestT);
    chosen.add(
      FramingChange(
        id: 'zoom:${segments[seg].clipId}:${bestT.toStringAsFixed(3)}',
        clipId: segments[seg].clipId,
        timeS: bestT,
      ),
    );
  }
  final after = duration / (shots + chosen.length);
  return FramingPlan(changes: chosen, avgShotBeforeS: before, avgShotAfterS: after, goalReached: after <= goal + 1e-9);
}

double _ms(double v) => (v * 1000).round() / 1000;

// ---------------------------------------------------------------------------
// Structure dimension (Requirement 13) and the combined plan
// ---------------------------------------------------------------------------

/// The Structure result: settings (retake and off-topic cuts switched on when the edit is too
/// long), the structure to store, the items to add and the lead spans for `buildRenderPlan`.
@immutable
class StructureResult extends DimensionResult {
  const StructureResult({
    required EditSettings settings,
    required DimensionStatus status,
    required List<String> notes,
    required this.structure,
    required this.items,
    required this.leadSpans,
    this.framing,
    this.durationBeforeS,
    this.durationAfterS,
    this.referenceDurationS,
  }) : super(settings, status, notes);

  /// The given structure with the hook move, trims and Framing_Changes replaced.
  final StructurePlan structure;

  /// The `cut.trim` and `zoom.step` items of [structure] (see [structureItems]).
  final List<EditItem> items;

  /// For `buildRenderPlan`'s `leadSpans`; empty when the hook does not move.
  final List<LeadSpan> leadSpans;

  /// Null when Framing_Changes were not planned (needs Pacing and Zoom_And_Framing on).
  final FramingPlan? framing;

  /// The edit's duration before and after the Length_Trims, and the reference's; null when unknown.
  final double? durationBeforeS;
  final double? durationAfterS;
  final double? referenceDurationS;
}

/// Longest run of the trimmed words shown on a trim row before the ellipsis.
const int kTrimWordsMaxChars = 80;

/// The words a trim removes, as the row label: the lines' text joined, cut at
/// [kTrimWordsMaxChars] with an ellipsis, or 'Trimmed line' when the transcript is not at hand.
String _trimWords(Iterable<String> lineTexts) {
  final words = lineTexts.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (words.isEmpty) return 'Trimmed line';
  return words.length <= kTrimWordsMaxChars ? words : '${words.substring(0, kTrimWordsMaxChars).trimRight()}\u2026';
}

/// The `cut.trim` and `zoom.step` [EditItem]s of [structure], so they fold into the cuts category
/// and the per-item switches. [lines] gives each trim its words as the label.
List<EditItem> structureItems(StructurePlan structure, {List<TranscriptLine> lines = const []}) {
  final byIndex = {for (final l in lines) l.index: l};
  return [
    for (final t in structure.trims)
      EditItem(
        id: t.id,
        kind: 'cut.trim',
        clipId: t.clipId,
        start: t.start,
        end: t.end,
        label: _trimWords([for (final i in t.lineIndices) byIndex[i]?.text].whereType<String>()),
        defaultOn: t.on,
        payload: {'lines': t.lineIndices},
      ),
    for (final f in structure.framingChanges)
      EditItem(
        id: f.id,
        kind: 'zoom.step',
        clipId: f.clipId,
        start: f.timeS,
        end: f.timeS,
        label: 'Framing change',
        defaultOn: f.on,
      ),
  ];
}

String _fmtS(double v) {
  final s = v.toStringAsFixed(1);
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

double _overlap(double a0, double a1, double b0, double b1) => math.max(0.0, math.min(a1, b1) - math.max(a0, b0));

/// Seconds of [line] that [plan]'s segments show.
double _keptIn(RenderPlan plan, TranscriptLine line) {
  var sum = 0.0;
  for (final s in plan.timeline.segments) {
    if (s.clipId == line.clipId) sum += _overlap(line.start, line.end, s.srcStart, s.srcEnd);
  }
  return sum;
}

/// Plans Framing_Changes, the Hook_Line move and Length_Trims for [profile], and says how well the
/// Structure dimension was matched.
///
/// - [onDimensions]: the dimension keys switched on (see [kStyleDimensionKeys]). Structure (hook,
///   cuts, trims) needs `structure`; Framing_Changes need `pacing` and `zoom_framing`, a punch-in
///   rate above zero and auto-zoom on in [settings].
/// - [items]: every item of the project, without the trims and framing changes of an earlier style
///   (those are dropped). [buildPlan] builds the plan for given settings, items and lead spans.
/// - [hook]: the editorial AI pass's hook span (`ProjectAi.hook`), null when there is none.
/// - [priorities]: Line_Priorities by line number (the server's `priorities` map, keys as numbers),
///   null when they are missing; [prioritiesMissingReason] then says why (AI pass not run, failed,
///   offline, daily limit reached, server busy or AI unavailable).
/// - [structure]: the current structure plan; its transitions are kept.
///
/// Order: (1) the edit's length is measured; over 1.15 times the reference's duration the retake and
/// off-topic cuts are switched on; (2) still over, Length_Trims of whole lines are added by
/// ascending Line_Priority, never the Hook_Line, never more than 60% of the kept speech in total,
/// until the edit is at most 1.15 times the reference; (3) the Hook_Line moves to the front;
/// (4) Framing_Changes are added to the resulting edit. A project shorter than the reference gets
/// nothing added. A Not_Measured Structure dimension changes nothing (Requirement 15.6).
StructureResult planStructure({
  required StyleProfile profile,
  required EditSettings settings,
  required Set<String> onDimensions,
  required Map<String, ClipResult> results,
  required List<String> clipOrder,
  required List<EditItem> items,
  required StructurePlanBuilder buildPlan,
  Map<int, double>? priorities,
  String? prioritiesMissingReason,
  Map<String, dynamic>? hook,
  StructurePlan structure = StructurePlan.empty,
}) {
  final d = profile.structure;
  final structureOn = onDimensions.contains('structure') && !d.status.isNotMeasured;
  final framingOn =
      onDimensions.contains('pacing') &&
      onDimensions.contains('zoom_framing') &&
      !profile.pacing.status.isNotMeasured &&
      !profile.zoomFraming.status.isNotMeasured &&
      (profile.zoomFraming.punchInRate ?? 0) > 0 &&
      settings.autoZoom;

  final lines = transcriptLines(results, clipOrder);
  final base = [
    for (final i in items)
      if (i.kind != 'cut.trim' && i.kind != 'zoom.step') i,
  ];
  var next = settings;
  // Everything a style adds is planned again; only the transitions (planned separately) carry over.
  var plan = StructurePlan(transitions: structure.transitions);
  TranscriptLine? hookLine;
  final reasons = <String>[];
  final notes = <String>[];

  final refDuration = profile.format.durationS;
  final refKnown = refDuration != null && refDuration > 0;
  double? before, after;

  if (structureOn) {
    // (1) Length, and the retake and off-topic cuts.
    var current = buildPlan(next, base, const []);
    before = current.durationS;
    final limit = refKnown ? refDuration * kLengthTriggerRatio : double.infinity;
    if (refKnown && current.durationS > limit) {
      final hasAiCuts = base.any((i) => i.kind == 'cut.retake' || i.kind == 'cut.offtopic');
      if (hasAiCuts) {
        next = next.copyWith(cuts: true, cutRetakes: true, cutOfftopic: true);
        current = buildPlan(next, base, const []);
        notes.add('Retake and off-topic cuts switched on to bring the edit nearer the reference\u2019s length.');
      }
    }

    // The hook line, found early so a trim never takes it.
    hookLine = findHookLine(lines, hook);

    // (2) Length_Trims.
    var trims = <LengthTrim>[];
    if (refKnown && current.durationS > limit) {
      if (priorities == null) {
        reasons.add(
          'The length could not be matched because the line rankings are missing'
          '${prioritiesMissingReason == null || prioritiesMissingReason.isEmpty ? '' : ' ($prioritiesMissingReason)'}.',
        );
      } else {
        trims = _chooseTrims(plan: current, lines: lines, priorities: priorities, hookLine: hookLine, limit: limit);
        if (trims.isNotEmpty) next = next.copyWith(cuts: true);
      }
    }
    plan = plan.copyWith(trims: trims);

    // (3) The Hook_Line.
    if (hookLine == null) {
      reasons.add('The opening could not be matched: the project has no hook line.');
    } else {
      plan = plan.copyWith(hookMoveOn: true, hookLineId: hookLineIdOf(hookLine));
    }
  }

  final lead = hookLeadSpans(plan, lines);
  final trimItems = structureItems(plan, lines: lines);
  final all = [...base, ...trimItems];
  final built = buildPlan(next, all, lead);
  if (structureOn) {
    after = built.durationS;
    if (hookLine != null && _keptIn(built, hookLine) <= 0) {
      reasons.add('The opening could not be matched: the hook line is cut out of the edit.');
    }
    if (refKnown) {
      if (after > refDuration * kLengthTriggerRatio + 1e-9) {
        // With the rankings missing the reason above already says so.
        if (priorities != null) {
          reasons.add(
            'Your edit runs ${_fmtS(after)} s; the reference runs ${_fmtS(refDuration)} s. '
            'StoryForge removes whole lines only, and at most 60% of the speech.',
          );
        }
      } else if (after < refDuration * kLengthShortRatio - 1e-9) {
        reasons.add(
          'Your edit runs ${_fmtS(after)} s; the reference runs ${_fmtS(refDuration)} s. '
          'StoryForge adds no content, so the edit stays shorter.',
        );
      }
    }
  }

  // (4) Framing_Changes, on the edit as it now plays.
  FramingPlan? framing;
  if (framingOn) {
    framing = planFramingChanges(
      segments: built.timeline.segments,
      results: results,
      referenceAvgShotS: profile.pacing.avgShotLengthS,
      fullPictureEdges: _fullPictureEdges(all, next),
    );
    plan = plan.copyWith(framingChanges: framing.changes);
  }

  final status =
      !structureOn
          ? d.status
          : reasons.isEmpty
          ? (d.status.isPartlyMatched ? d.status : const DimensionStatus.matched())
          : DimensionStatus.partlyMatched(reasons.join(' '));
  return StructureResult(
    settings: next,
    status: status,
    notes: [...notes, ...reasons],
    structure: plan,
    items: structureItems(plan, lines: lines),
    leadSpans: lead,
    framing: framing,
    durationBeforeS: before,
    durationAfterS: structureOn ? after : null,
    referenceDurationS: refKnown ? refDuration : null,
  );
}

/// Starts and ends of the full-screen pictures that are on, in clip time.
List<({String clipId, double timeS})> _fullPictureEdges(List<EditItem> items, EditSettings s) => [
  for (final i in items)
    if (i.kind == 'image' && itemOn(i, s) && (s.imagePicks[i.id]?.layout ?? ImageLayout.full) == ImageLayout.full) ...[
      (clipId: i.clipId, timeS: i.start),
      (clipId: i.clipId, timeS: imageEnd(i, s.imagePicks[i.id]?.layout ?? ImageLayout.full)),
    ],
];

/// Whole lines to remove, lowest Line_Priority first (the earlier line on a tie), until the plan is
/// at most [limit] long. The Hook_Line, lines already cut out and lines that touch the hook's
/// span are never taken; the removed speech never passes 60% of the speech [plan] keeps.
List<LengthTrim> _chooseTrims({
  required RenderPlan plan,
  required List<TranscriptLine> lines,
  required Map<int, double> priorities,
  required TranscriptLine? hookLine,
  required double limit,
}) {
  final kept = {for (final l in lines) l.index: _keptIn(plan, l)};
  final keptSpeech = kept.values.fold(0.0, (a, b) => a + b);
  final cap = keptSpeech * kTrimSpeechCap;
  final candidates = [
    for (final l in lines)
      if (kept[l.index]! > 0.05 &&
          (hookLine == null ||
              (l.index != hookLine.index &&
                  !(l.clipId == hookLine.clipId && _overlap(l.start, l.end, hookLine.start, hookLine.end) > 0))))
        l,
  ]..sort((a, b) {
    final c = (priorities[a.index] ?? kDefaultLinePriority).compareTo(priorities[b.index] ?? kDefaultLinePriority);
    return c != 0 ? c : a.index.compareTo(b.index);
  });

  final out = <LengthTrim>[];
  var duration = plan.durationS;
  var removed = 0.0;
  for (final l in candidates) {
    if (duration <= limit) break;
    final k = kept[l.index]!;
    if (removed + k > cap + 1e-9) continue; // would pass the cap: try a shorter line
    out.add(
      LengthTrim(
        id: 'trim:${l.clipId}:${l.start.toStringAsFixed(3)}',
        clipId: l.clipId,
        lineIndices: [l.index],
        start: l.start,
        end: l.end,
      ),
    );
    removed += k;
    duration -= k;
    if (removed >= cap - 1e-9) break;
  }
  return out;
}
