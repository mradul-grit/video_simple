/// Plans which Transition_Kind goes at which Shot_Boundary of the Styled_Edit (Requirement 12).
/// Pure and deterministic: the same boundaries and rates always give the same plan, with no
/// randomness. No I/O, no Riverpod.
///
/// The native overlay draws a transition only between two consecutive segments. A Framing_Change
/// is a real segment join: `buildRenderPlan` splits the kept range at each `zoom.step` into two
/// consecutive segments of the same clip (contiguous source, alternating zoom, voice played
/// through), so a Framing_Change carries a transition like any other join and blends the wide and
/// the close framing of the same moment (Requirement 12.11). [shotBoundaries] lists the joins of a
/// plan and marks those ([ShotBoundaryKind.framingChange]); they are eligible by default
/// ([assignTransitions] `drawFramingChanges`). A caller whose engine cannot draw them passes false:
/// they then stay Hard_Cuts and [TransitionPlan.status] is Partly_Matched with a note that says so.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../edit/edit_settings.dart';
import '../editor/render_plan.dart' show PlanSegment, PlanTransitionSpec, kMaxTransitionS, kMinTransitionS;
import 'style_applier.dart' show DimensionResult;
import 'style_profile.dart';

/// Share error allowed between the reference and the edit (Requirement 12.4).
const double kTransitionShareTolerance = 0.15;

/// Duration used for a kind whose median the reference did not give.
const double kDefaultTransitionS = 0.3;

enum ShotBoundaryKind { segmentJoin, framingChange }

/// One place in the Styled_Edit where a transition could sit.
@immutable
class ShotBoundary {
  const ShotBoundary({
    required this.id,
    required this.outgoingLengthS,
    required this.incomingLengthS,
    this.kind = ShotBoundaryKind.segmentJoin,
  });

  /// For a segment join: the id of the segment that ends at the join (`seg_N`), which is the key
  /// `buildRenderPlan` reads.
  final String id;
  final double outgoingLengthS;
  final double incomingLengthS;
  final ShotBoundaryKind kind;

  double get shorterShotS => math.min(outgoingLengthS, incomingLengthS);

  @override
  bool operator ==(Object other) =>
      other is ShotBoundary &&
      other.id == id &&
      other.outgoingLengthS == outgoingLengthS &&
      other.incomingLengthS == incomingLengthS &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(id, outgoingLengthS, incomingLengthS, kind);
}

/// The Shot_Boundaries of a plan's segments, in playing order: the join after each segment but the
/// last. A join that continues the same clip without a gap (a split at a Framing_Change) is a
/// [ShotBoundaryKind.framingChange], any other a [ShotBoundaryKind.segmentJoin]. [assignTransitions]
/// walks segment joins first and then Framing_Changes, so the order here does not matter.
List<ShotBoundary> shotBoundaries(List<PlanSegment> segments) => [
  for (var i = 0; i + 1 < segments.length; i++)
    ShotBoundary(
      id: segments[i].id,
      outgoingLengthS: segments[i].length,
      incomingLengthS: segments[i + 1].length,
      kind: segments[i].framingChangeOut ? ShotBoundaryKind.framingChange : ShotBoundaryKind.segmentJoin,
    ),
];

/// What [assignTransitions] decided.
@immutable
class TransitionPlan {
  const TransitionPlan({
    required this.transitions,
    required this.status,
    required this.notes,
    required this.referenceShares,
    required this.appliedShares,
    required this.transitionsOn,
    required this.boundaryCount,
  });

  /// In the order the boundaries were walked. Hard_Cut boundaries have no entry.
  final List<PlanTransition> transitions;
  final DimensionStatus status;
  final List<String> notes;

  /// Share of each kind in the reference and in the edit (0 to 1), over the eligible boundaries.
  final Map<TransitionKind, double> referenceShares;
  final Map<TransitionKind, double> appliedShares;
  final bool transitionsOn;

  /// How many boundaries were eligible.
  final int boundaryCount;
}

/// [DimensionResult] for the Transitions dimension, plus the structure to store.
@immutable
class TransitionsResult extends DimensionResult {
  const TransitionsResult(super.settings, super.status, super.notes, this.structure, this.plan);

  /// The given structure with `transitions` replaced.
  final StructurePlan structure;

  /// Null when the dimension was Not_Measured.
  final TransitionPlan? plan;
}

String _pct(double v) => '${(v * 100).round()}%';

String _kindName(TransitionKind k) => switch (k) {
  TransitionKind.crossDissolve => 'cross dissolve',
  TransitionKind.fadeColour => 'fade through colour',
  TransitionKind.zoom => 'zoom',
  TransitionKind.slidePush => 'slide or push',
  TransitionKind.flash => 'flash',
};

/// Duration of a transition: the kind's median (or [kDefaultTransitionS]) limited to 0.1 to 0.6 s,
/// then to the shorter adjoining shot, rounded down to the millisecond so it never passes it.
double transitionDuration(double? medianS, double shorterShotS) {
  final wanted = (medianS == null || medianS.isNaN ? kDefaultTransitionS : medianS).clamp(
    kMinTransitionS,
    kMaxTransitionS,
  );
  final d = math.min(wanted, shorterShotS);
  return (d * 1000).floorToDouble() / 1000;
}

/// Whole boundary counts per kind by the largest-remainder method. The Hard_Cut share is whatever
/// the kinds do not take. Ties go to the earlier kind in [TransitionKind.values], then Hard_Cut.
/// Returns counts keyed by kind; the Hard_Cut count is `n - sum`.
Map<TransitionKind, int> _quotas(int n, Map<TransitionKind, double> targets) {
  final kinds = TransitionKind.values;
  final raw = [for (final k in kinds) math.max(0.0, targets[k] ?? 0.0)];
  final sum = raw.fold(0.0, (a, b) => a + b);
  // Rates above 1 in total cannot be met; scale them down so they fit.
  final scale = sum > 1 ? 1 / sum : 1.0;
  final exact = [for (final r in raw) r * scale * n];
  final counts = [for (final e in exact) e.floor()];
  var left = exact.fold(0.0, (a, b) => a + b).round() - counts.fold(0, (a, b) => a + b);
  // Remainders, largest first; the Hard_Cut slot is not a candidate (it takes what is left).
  final order = List<int>.generate(kinds.length, (i) => i)..sort((a, b) {
    final c = (exact[b] - counts[b]).compareTo(exact[a] - counts[a]);
    return c != 0 ? c : a.compareTo(b);
  });
  for (final i in order) {
    if (left <= 0) break;
    if (exact[i] - counts[i] <= 1e-9) continue;
    counts[i]++;
    left--;
  }
  return {for (var i = 0; i < kinds.length; i++) kinds[i]: counts[i]};
}

/// Assigns a kind (or a Hard_Cut) to each boundary and builds the [PlanTransition]s.
///
/// Boundaries are walked in a fixed order: segment joins in the order given, then Framing_Changes
/// in the order given. Each kind gets its largest-remainder share of the eligible boundaries, and
/// the kinds are spread through the walk by always taking the one furthest behind its share, so
/// the same input gives the same plan. Boundaries with a shorter shot of zero or less are skipped.
///
/// Framing_Changes are eligible when [drawFramingChanges] is true (the default: they are real
/// segment joins, see the library note). With false they are skipped; skipped ones are counted in
/// the notes and make the result Partly_Matched.
///
/// [referenceRates] is the share of boundaries per kind; [hardCutRate] the Hard_Cut share, which
/// is taken to be what the kinds leave when null. [medianDurations] is per kind in seconds.
TransitionPlan assignTransitions(
  List<ShotBoundary> boundaries,
  Map<TransitionKind, double> referenceRates,
  Map<TransitionKind, double> medianDurations, {
  bool drawFramingChanges = true,
}) {
  final joins = [
    for (final b in boundaries)
      if (b.kind == ShotBoundaryKind.segmentJoin && b.shorterShotS > 0) b,
  ];
  final framing = [
    for (final b in boundaries)
      if (b.kind == ShotBoundaryKind.framingChange && b.shorterShotS > 0) b,
  ];
  final eligible = [...joins, if (drawFramingChanges) ...framing];
  final skippedFraming = drawFramingChanges ? 0 : framing.length;
  final n = eligible.length;

  final ref = {for (final k in TransitionKind.values) k: math.max(0.0, referenceRates[k] ?? 0.0)};
  final wantsAny = ref.values.any((v) => v > 0);
  final notes = <String>[];

  if (!wantsAny) {
    return TransitionPlan(
      transitions: const [],
      status: const DimensionStatus.matched(),
      notes: const ['The reference uses hard cuts only, so transitions are off.'],
      referenceShares: ref,
      appliedShares: {for (final k in TransitionKind.values) k: 0.0},
      transitionsOn: false,
      boundaryCount: n,
    );
  }

  final quotas = _quotas(n, ref);
  final remaining = {...quotas};
  final hardCuts = n - quotas.values.fold(0, (a, b) => a + b);
  var hardLeft = hardCuts;
  final transitions = <PlanTransition>[];
  for (var i = 0; i < n; i++) {
    final slots = n - i;
    // The category with the largest share of the slots still to fill goes next. Kinds come before
    // the Hard_Cut on ties, and earlier kinds before later ones.
    TransitionKind? pick;
    var best = 0.0;
    for (final k in TransitionKind.values) {
      final r = remaining[k]! / slots;
      if (r > best + 1e-12) {
        best = r;
        pick = k;
      }
    }
    if (pick == null || hardLeft / slots > best + 1e-12) {
      hardLeft--;
      continue;
    }
    remaining[pick] = remaining[pick]! - 1;
    final b = eligible[i];
    transitions.add(
      PlanTransition(
        id: 'tr_${b.id}',
        boundaryId: b.id,
        kind: pick,
        durationS: transitionDuration(medianDurations[pick], b.shorterShotS),
      ),
    );
  }

  final counts = {for (final k in TransitionKind.values) k: 0};
  for (final t in transitions) {
    counts[t.kind] = counts[t.kind]! + 1;
  }
  final applied = {for (final k in TransitionKind.values) k: n == 0 ? 0.0 : counts[k]! / n};

  var partly = false;
  if (n == 0) {
    partly = true;
    notes.add('The edit has no shot boundaries, so no transitions were added.');
  } else {
    final off = [
      for (final k in TransitionKind.values)
        if ((applied[k]! - ref[k]!).abs() > kTransitionShareTolerance) k,
    ];
    if (off.isNotEmpty) {
      partly = true;
      notes.add(
        'The edit has only $n shot boundaries, too few to match the reference: '
        '${[for (final k in off) '${_kindName(k)} reference ${_pct(ref[k]!)}, applied ${_pct(applied[k]!)}'].join('; ')}.',
      );
    }
  }
  if (skippedFraming > 0) {
    partly = true;
    notes.add(
      '$skippedFraming framing change${skippedFraming == 1 ? '' : 's'} stay hard cuts: '
      'this engine draws transitions only where one clip segment joins the next.',
    );
  }

  return TransitionPlan(
    transitions: transitions,
    status: partly ? DimensionStatus.partlyMatched(notes.join(' ')) : const DimensionStatus.matched(),
    notes: notes,
    referenceShares: ref,
    appliedShares: applied,
    transitionsOn: transitions.isNotEmpty,
    boundaryCount: n,
  );
}

/// Applies the Transitions dimension: plans the transitions and sets `transitionsOn`. A reference
/// whose Transitions dimension was not measured changes nothing (Requirement 15.6); one with only
/// hard cuts switches transitions off (Requirement 12.15). [structure] is the current structure
/// plan; its `transitions` are replaced.
///
/// [user] is what the user chose by hand (Requirement 15.8): its mix replaces the reference's
/// shares, its kinds replace the planned kind of those transitions, and its duration replaces the
/// planned duration of every transition. With a mix set the status is Matched and there are no
/// notes: the user, not the reference, decides the shares.
TransitionsResult applyTransitions(
  StyleProfile profile,
  EditSettings old,
  List<ShotBoundary> boundaries, {
  StructurePlan structure = StructurePlan.empty,
  bool drawFramingChanges = true,
  UserTransitions user = UserTransitions.empty,
}) {
  final d = profile.transitions;
  if (d.status.isNotMeasured) return TransitionsResult(old, d.status, const [], structure, null);
  final mix = user.mix;
  final plan = assignTransitions(boundaries, mix ?? d.rates, d.medianDurationS, drawFramingChanges: drawFramingChanges);
  return TransitionsResult(
    old.copyWith(transitionsOn: mix != null ? true : plan.transitionsOn),
    // A status the analyzer already lowered stays lowered.
    mix != null
        ? const DimensionStatus.matched()
        : d.status.isPartlyMatched && plan.status.isMatched
        ? d.status
        : plan.status,
    mix != null ? const [] : plan.notes,
    structure.copyWith(transitions: applyUserTransitions(plan.transitions, user)),
    plan,
  );
}

/// [planned] with the user's per-transition kinds and duration put on. A user mix gives its own
/// kinds, so the caller drops the per-transition kinds when it sets a new mix.
List<PlanTransition> applyUserTransitions(List<PlanTransition> planned, UserTransitions user) {
  if (user.isEmpty) return planned;
  final dur = user.durationS?.clamp(kMinTransitionS, kMaxTransitionS).toDouble();
  return [for (final t in planned) t.copyWith(kind: user.kinds[t.id], durationS: dur)];
}

/// Share of each kind among [boundaryCount] eligible boundaries, as the planned [transitions]
/// have it (0 to 1). The rest is hard cuts.
Map<TransitionKind, double> transitionMixOf(List<PlanTransition> transitions, int boundaryCount) => {
  for (final k in TransitionKind.values)
    k: boundaryCount <= 0 ? 0.0 : transitions.where((t) => t.kind == k).length / boundaryCount,
};

/// [mix] with the share of [kind] set to [share] (0 to 1). The other kinds are scaled down
/// together when the total would pass 1, so the shares plus the hard cuts always sum to 1.
Map<TransitionKind, double> mixWithShare(Map<TransitionKind, double> mix, TransitionKind kind, double share) {
  final s = share.clamp(0.0, 1.0).toDouble();
  final others = {
    for (final k in TransitionKind.values)
      if (k != kind) k: math.max(0.0, mix[k] ?? 0.0),
  };
  final sum = others.values.fold(0.0, (a, b) => a + b);
  final scale = sum + s > 1 && sum > 0 ? (1 - s) / sum : 1.0;
  return {for (final k in TransitionKind.values) k: k == kind ? s : others[k]! * scale};
}

/// Number of boundaries [assignTransitions] spreads the shares over.
int eligibleBoundaryCount(List<ShotBoundary> boundaries, {bool drawFramingChanges = true}) =>
    boundaries
        .where((b) => b.shorterShotS > 0 && (drawFramingChanges || b.kind == ShotBoundaryKind.segmentJoin))
        .length;

/// The `transitions` argument of `buildRenderPlan`: the planned transitions that are switched on,
/// keyed by the outgoing segment id. Empty when [transitionsOn] is false, so the plan is then the
/// same as with hard cuts (Requirement 12.10).
Map<String, PlanTransitionSpec> transitionSpecs(List<PlanTransition> transitions, {required bool transitionsOn}) {
  if (!transitionsOn) return const {};
  return {
    for (final t in transitions)
      if (t.on) t.boundaryId: PlanTransitionSpec(kind: t.kind, durationS: t.durationS),
  };
}
