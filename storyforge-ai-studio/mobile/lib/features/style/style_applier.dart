/// Turns a measured [StyleProfile] into [EditSettings] changes, one pure function per
/// Style_Dimension. No I/O, no Riverpod. A dimension that was Not_Measured never changes the
/// settings (Requirement 15.6), and every function returns the status and notes the
/// Style_Summary shows.
library;

import 'package:flutter/foundation.dart';

import '../edit/edit_settings.dart';
import '../projects/output_format.dart';
import 'style_profile.dart';

/// Close-framing zoom limits (Requirement 5.6).
const double kPunchInMin = 1.05;
const double kPunchInMax = 1.40;

/// Average shot length may differ this much from the reference before Pacing is Partly_Matched
/// (Requirement 4.7).
const double kShotLengthTolerance = 0.20;

/// The edit may be this much longer than the reference before the shortening switches are named
/// (Requirement 11.7).
const double kLengthOverrunRatio = 0.25;

/// Face-centre positions closer than this are treated as the same spot.
const double _faceEpsilon = 1e-9;

/// What one dimension did: the new settings, how well the dimension was matched and plain-language
/// notes for the Style_Summary.
@immutable
class DimensionResult {
  const DimensionResult(this.settings, this.status, [this.notes = const []]);

  final EditSettings settings;
  final DimensionStatus status;
  final List<String> notes;
}

/// The Format dimension changes the project's output preset, which is not an [EditSettings] field.
@immutable
class FormatResult {
  const FormatResult(this.preset, this.status, [this.notes = const []]);

  /// The preset key from `outputPresets` (`reels`, `shorts`, `story`, `original`).
  final String preset;
  final DimensionStatus status;
  final List<String> notes;
}

/// The shape classes of [FormatStyle.shapeClass].
const String kShapeVertical = 'vertical';
const String kShapeHorizontal = 'horizontal';
const String kShapeSquare = 'square';
const String kShapePortrait45 = 'portrait45';
const String kShapeOther = 'other';

const _shapeNames = {
  kShapeVertical: 'vertical (9:16)',
  kShapeHorizontal: 'landscape (16:9)',
  kShapeSquare: 'square (1:1)',
  kShapePortrait45: 'portrait (4:5)',
  kShapeOther: 'another shape',
};

String _shapeName(String? shape) => _shapeNames[shape] ?? 'an unknown shape';

/// Classifies a displayed frame size as one of the shape classes, within 4% of the ratio.
String classifyShape(int width, int height) {
  if (width <= 0 || height <= 0) return kShapeOther;
  final r = width / height;
  bool near(double target) => (r - target).abs() <= target * 0.04;
  if (near(9 / 16)) return kShapeVertical;
  if (near(16 / 9)) return kShapeHorizontal;
  if (near(1)) return kShapeSquare;
  if (near(4 / 5)) return kShapePortrait45;
  return kShapeOther;
}

String _fmt(double v) {
  final s = v.toStringAsFixed(2);
  return s.contains('.') ? s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '') : s;
}

// ---------------------------------------------------------------------------
// Pacing (Requirement 4.3, 4.7)
// ---------------------------------------------------------------------------

/// The [Pace] whose kept silence is nearest to [medianKeptPauseS]. A tie goes to the tighter pace.
Pace nearestPace(double medianKeptPauseS) {
  // Tightest first, so a strictly smaller distance is needed to move to a looser pace.
  final ordered = [...Pace.values]..sort((a, b) => a.keepS.compareTo(b.keepS));
  int dist(Pace p) => ((p.keepS - medianKeptPauseS).abs() * 1e9).round();
  var best = ordered.first;
  for (final p in ordered.skip(1)) {
    if (dist(p) < dist(best)) best = p;
  }
  return best;
}

/// Sets the [Pace] nearest to the reference's median Kept_Pause. [styledAvgShotLengthS], when the
/// caller knows it, is the edit's average shot length after styling; more than 20% away from the
/// reference's makes the dimension Partly_Matched with both values.
DimensionResult applyPacing(StyleProfile profile, EditSettings old, {double? styledAvgShotLengthS}) {
  final d = profile.pacing;
  if (d.status.isNotMeasured) return DimensionResult(old, d.status);
  final pause = d.medianKeptPauseS;
  if (pause == null) {
    return DimensionResult(old, const DimensionStatus.partlyMatched('The reference\u2019s pauses were not measured.'));
  }
  final next = old.copyWith(pace: nearestPace(pause));
  final ref = d.avgShotLengthS;
  if (ref != null && ref > 0 && styledAvgShotLengthS != null) {
    if ((styledAvgShotLengthS - ref).abs() / ref > kShotLengthTolerance) {
      final reason =
          'Your shots average ${_fmt(styledAvgShotLengthS)} s; the reference\u2019s average '
          '${_fmt(ref)} s.';
      return DimensionResult(next, DimensionStatus.partlyMatched(reason), [reason]);
    }
  }
  return DimensionResult(next, d.status);
}

// ---------------------------------------------------------------------------
// Zoom_And_Framing (Requirements 5.5 to 5.11)
// ---------------------------------------------------------------------------

/// Sets auto-zoom, the punch-in strength (limited to 1.05 to 1.40) and Fill or Fit. The punch-in
/// rate itself is met by the Framing_Changes the structure planner adds (Requirement 4.4).
/// [preset] is the project's output preset: the Video format keeps whole frames, so the dimension
/// is then Partly_Matched (Requirement 5.10).
DimensionResult applyZoomFraming(StyleProfile profile, EditSettings old, {required String preset}) {
  final d = profile.zoomFraming;
  if (d.status.isNotMeasured) return DimensionResult(old, d.status);

  final rate = d.punchInRate;
  final hasPunchIns = rate != null && rate > 0;
  var next = old.copyWith(autoZoom: hasPunchIns);

  final reasons = <String>[];
  if (hasPunchIns) {
    final strength = d.punchInStrength;
    if (strength != null) {
      final applied = strength.clamp(kPunchInMin, kPunchInMax).toDouble();
      next = next.copyWith(punchInStrength: applied);
      if (applied != strength) {
        reasons.add('The reference zooms in ${_fmt(strength)}x; the app limits zoom to ${_fmt(applied)}x.');
      }
    }
  }

  final framing = d.framingClass;
  if (framing != null) next = next.copyWith(reframe: framing == 'fill');

  if (keepsOriginalFrame(preset)) {
    reasons.insert(0, 'The Video format keeps whole frames.');
  }

  if (reasons.isEmpty) return DimensionResult(next, d.status);
  return DimensionResult(next, DimensionStatus.partlyMatched(reasons.join(' ')), reasons);
}

/// Where to move a clip's picture so the speaker's face lands on the reference's face centre
/// (Requirement 5.9). All values are fractions of the frame. The shift is limited to what the
/// picture reaches without showing an edge: [scale] is how far the picture is zoomed beyond the
/// frame (1 = exactly the frame, so no shift), which leaves (scale - 1) / 2 on each side.
({double dx, double dy}) faceShift({
  required double faceX,
  required double faceY,
  required double targetX,
  required double targetY,
  required double scale,
}) {
  final reach = scale > 1 ? (scale - 1) / 2 : 0.0;
  double axis(double from, double to) {
    final want = to - from;
    if (want.abs() < _faceEpsilon) return 0;
    return want.clamp(-reach, reach).toDouble();
  }

  return (dx: axis(faceX, targetX), dy: axis(faceY, targetY));
}

// ---------------------------------------------------------------------------
// Format (Requirements 11.3 to 11.8)
// ---------------------------------------------------------------------------

/// The vertical presets, all exported at 1080x1920.
const _verticalPresets = {'reels', 'shorts', 'story'};

/// Chooses the project's output preset for the reference's shape. [firstClipShape] is the shape
/// class of the project's first video clip (see [classifyShape]), null when unknown.
///
/// - Vertical reference: keep a vertical preset; the Video format becomes Instagram Reel.
/// - Landscape, square or portrait reference that matches the first clip: the Video format, which
///   keeps the clips' own shape.
/// - Anything else: the preset stays and the dimension is Partly_Matched with both shapes.
FormatResult applyFormat(StyleProfile profile, String preset, {String? firstClipShape}) {
  final d = profile.format;
  if (d.status.isNotMeasured) return FormatResult(preset, d.status);
  final shape = d.shapeClass;

  if (shape == kShapeVertical) {
    if (_verticalPresets.contains(preset)) return FormatResult(preset, d.status);
    if (keepsOriginalFrame(preset)) return FormatResult('reels', d.status);
    return FormatResult(preset, d.status);
  }

  final canMatch =
      (shape == kShapeHorizontal || shape == kShapeSquare || shape == kShapePortrait45) && firstClipShape == shape;
  if (canMatch) return FormatResult(originalPreset, d.status);

  final reason =
      'The reference is ${_shapeName(shape)}; your project makes '
      '${keepsOriginalFrame(preset) ? _shapeName(firstClipShape) : _shapeName(kShapeVertical)}.';
  return FormatResult(preset, DimensionStatus.partlyMatched(reason), [reason]);
}

/// The note shown next to the edit's length (Requirement 11.7): while Structure is off and the edit
/// is more than 25% longer than the reference, it names the switches that shorten the edit.
/// Null when no note is needed.
String? lengthOverrunNote({required StyleProfile profile, required double editDurationS, required bool structureOn}) {
  final ref = profile.format.durationS;
  if (structureOn || profile.format.status.isNotMeasured || ref == null || ref <= 0) return null;
  if (editDurationS <= ref * (1 + kLengthOverrunRatio)) return null;
  return 'Your edit is ${_fmt(editDurationS)} s; the reference is ${_fmt(ref)} s. '
      'To shorten it, switch on Structure, Pace, retakes or off-topic asides.';
}
