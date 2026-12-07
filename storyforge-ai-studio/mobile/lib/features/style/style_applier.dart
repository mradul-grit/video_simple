/// Turns a measured [StyleProfile] into [EditSettings] changes, one pure function per
/// Style_Dimension. No I/O, no Riverpod. A dimension that was Not_Measured never changes the
/// settings (Requirement 15.6), and every function returns the status and notes the
/// Style_Summary shows.
library;

import 'package:flutter/foundation.dart';

import '../edit/edit_settings.dart';
import '../edit/subtitle_look.dart';
import '../edit/suggestions.dart' show EditItem, itemOn;
import '../projects/output_format.dart';
import 'style_profile.dart';
import 'subtitle_matcher.dart';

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

// ---------------------------------------------------------------------------
// Subtitle_Look (Requirements 6.11 to 6.15, 6.17, 6.19)
// ---------------------------------------------------------------------------

/// Words shown at once (Requirement 6.13).
const int kSubtitleWordsMin = 1;
const int kSubtitleWordsMax = 6;

/// Subtitle position limits, as fractions of the frame (Requirement 6.15).
const double kSubtitleXMin = 0.2;
const double kSubtitleXMax = 0.8;
const double kSubtitleYMin = 0.1;
const double kSubtitleYMax = 0.95;

/// Subtitle size limits, times the standard size (Requirement 6.15).
const double kSubtitleScaleMin = 0.6;
const double kSubtitleScaleMax = 1.8;

/// Text height, as a fraction of the frame height, of a subtitle at the standard size and a
/// preset size of 1 (a 76 px font with 1.15 line height on the 1920 px canvas).
const double kStandardSubtitleHeightFrac = 0.045;

SubtitleStyle _subtitleStyleFor(SubtitleLookStyle d) {
  final named = SubtitleStyle.values.where((s) => s.name == d.styleCategory).firstOrNull;
  if (named != null) return named;
  final match = nearestSubtitleStyle(d).styleCategory;
  return SubtitleStyle.values.firstWhere((s) => s.name == match, orElse: () => SubtitleStyle.values.first);
}

/// A colour with no opacity is "none" in the measurement; it never replaces a style colour.
bool _visible(int? argb) => argb != null && (argb >>> 24) != 0;

/// Turns subtitles on or off as the reference does and, when it has them, sets the matched
/// [SubtitleStyle], words per chunk (1 to 6), the three colour slots, Uppercase, position and
/// size. A value outside the limits is limited and the dimension becomes Partly_Matched with the
/// reference's value and the applied one (Requirement 6.19). The words per chunk reach original and
/// dubbed subtitles alike because both chunkers read `subtitleWordsPerChunk` (Requirement 6.17).
DimensionResult applySubtitleLook(StyleProfile profile, EditSettings old) {
  final d = profile.subtitleLook;
  if (d.status.isNotMeasured) return DimensionResult(old, d.status);
  final has = d.hasSubtitles;
  if (has == null) return DimensionResult(old, d.status);
  if (!has) return DimensionResult(old.copyWith(subtitles: false), d.status);

  final style = _subtitleStyleFor(d);
  final look = presetLook(style);
  var next = old.copyWith(subtitles: true, subtitleStyle: style);
  final reasons = <String>[];

  final words = d.wordsPerChunk;
  if (words != null) {
    final applied = words.clamp(kSubtitleWordsMin, kSubtitleWordsMax);
    next = next.copyWith(subtitleWordsPerChunk: applied);
    if (applied != words) {
      reasons.add('The reference shows $words words at once; the app shows $applied.');
    }
  }

  // The three slots: text, highlight and the style's own back colour (outline, box or 3D depth).
  // Slots the reference did not give go back to the style's own colour.
  next = next.copyWith(clearSubtitleColors: true);
  next = next.copyWith(
    subtitleTextColor: _visible(d.textColor) ? d.textColor : null,
    subtitleHighlightColor: _visible(d.highlightColor) ? d.highlightColor : null,
    subtitleBoxColor: look.backSlot != 'none' && _visible(d.boxColor) ? d.boxColor : null,
  );

  next = next.copyWith(subtitleUppercase: d.uppercase ?? look.uppercase);

  final cx = d.centreX;
  if (cx != null) {
    final applied = cx.clamp(kSubtitleXMin, kSubtitleXMax).toDouble();
    next = next.copyWith(subtitleX: applied);
    if (applied != cx) {
      reasons.add('The reference puts subtitles at ${_fmt(cx)} of the width; the app uses ${_fmt(applied)}.');
    }
  }
  final cy = d.centreY;
  if (cy != null) {
    final applied = cy.clamp(kSubtitleYMin, kSubtitleYMax).toDouble();
    next = next.copyWith(subtitleY: applied);
    if (applied != cy) {
      reasons.add('The reference puts subtitles at ${_fmt(cy)} of the height; the app uses ${_fmt(applied)}.');
    }
  }
  final h = d.textHeightFrac;
  if (h != null) {
    final wanted = h / (kStandardSubtitleHeightFrac * look.sizeScale);
    final applied = wanted.clamp(kSubtitleScaleMin, kSubtitleScaleMax).toDouble();
    next = next.copyWith(subtitleScale: applied);
    if (applied != wanted) {
      reasons.add('The reference text is ${_fmt(wanted)}x the standard size; the app uses ${_fmt(applied)}x.');
    }
  }

  if (reasons.isEmpty) return DimensionResult(next, d.status);
  return DimensionResult(next, DimensionStatus.partlyMatched(reasons.join(' ')), reasons);
}

// ---------------------------------------------------------------------------
// Headline (Requirements 7.4 to 7.7)
// ---------------------------------------------------------------------------

/// How long the Hook_Caption stays up (Requirement 7.4).
const double kHookCaptionMinS = 1.5;
const double kHookCaptionMaxS = 6;

/// The reason shown when the project has no Hook_Caption and none was given (Requirement 7.7).
const String kNoHookCaptionReason =
    'Your project has no hook caption yet: the AI pass has not run, failed, is offline or found no hook.';

/// The Headline result: [hookDurationS] is how long the Hook_Caption stays up from the start of the
/// edit, null when the reference shows no Headline or its length is unknown. There is no settings
/// field for it; the caller sets the hook caption item's end to start + [hookDurationS].
class HeadlineResult extends DimensionResult {
  const HeadlineResult(super.settings, super.status, [super.notes, this.hookDurationS]);

  final double? hookDurationS;
}

bool _isHook(EditItem i) => i.payload['hook'] == true;

/// Sets the Hook_Caption and the key-point captions. [captionItems] are the project's caption items
/// (kind `caption`, `payload['hook'] == true` for the Hook_Caption); other kinds are ignored.
/// [noHookReason] says why the project has no Hook_Caption (AI pass not run, failed, offline or no
/// hook found) and is shown when the reference has a Headline but the project has no hook.
HeadlineResult applyHeadline(
  StyleProfile profile,
  EditSettings old, {
  List<EditItem> captionItems = const [],
  String noHookReason = kNoHookCaptionReason,
}) {
  final d = profile.headline;
  if (d.status.isNotMeasured) return HeadlineResult(old, d.status);
  final hookWant = d.hasHeadline;
  final keyWant = d.hasKeyPointText;
  if (hookWant == null && keyWant == null) return HeadlineResult(old, d.status);

  final items = [
    for (final i in captionItems)
      if (i.kind == 'caption') i,
  ];
  bool wantOf(EditItem i) => (_isHook(i) ? hookWant : keyWant) ?? itemOn(i, old);
  final wants = {for (final i in items) i.id: wantOf(i)};

  // The master switch is on when any caption is wanted; with no items yet it follows the reference.
  final master = items.isEmpty ? (keyWant ?? hookWant ?? old.captions) : wants.values.any((w) => w);
  final overrides = {...old.overrides};
  for (final i in items) {
    overrides.remove(i.id);
    final want = wants[i.id]!;
    if (master && want != i.defaultOn) overrides[i.id] = want;
  }
  var next = old.copyWith(captions: master, overrides: overrides);

  final reasons = <String>[];
  double? hookDuration;
  if (hookWant == true) {
    final dur = d.durationS;
    if (dur != null) {
      hookDuration = dur.clamp(kHookCaptionMinS, kHookCaptionMaxS).toDouble();
      if (hookDuration != dur) {
        reasons.add(
          'The reference headline stays ${_fmt(dur)} s; the app shows the hook caption for ${_fmt(hookDuration)} s.',
        );
      }
    }
    if (!items.any(_isHook)) reasons.add(noHookReason);
  }

  if (reasons.isEmpty) return HeadlineResult(next, d.status, const [], hookDuration);
  return HeadlineResult(next, DimensionStatus.partlyMatched(reasons.join(' ')), reasons, hookDuration);
}

// ---------------------------------------------------------------------------
// Pictures (Requirements 8.4 to 8.9)
// ---------------------------------------------------------------------------

/// The number of picture moments to switch on: the Picture_Rate times the edit's minutes, rounded
/// to the nearest whole number (Requirement 8.4).
int pictureCount(double ratePerMin, double editDurationS) {
  if (ratePerMin <= 0 || editDurationS <= 0) return 0;
  return (ratePerMin * editDurationS / 60).round();
}

/// Picks [count] of [times] (ascending) so the shortest gap between two picked times is as long as
/// possible (Requirement 8.5). Returns the picked indexes in ascending order. Ties go to the
/// earliest moments, so the same input always gives the same pick.
List<int> pickSpacedMoments(List<double> times, int count) {
  final n = times.length;
  if (count <= 0 || n == 0) return const [];
  if (count >= n) return [for (var i = 0; i < n; i++) i];
  if (count == 1) return const [0];

  List<int> greedy(double gap) {
    final picked = [0];
    for (var i = 1; i < n; i++) {
      if (times[i] - times[picked.last] >= gap) picked.add(i);
    }
    return picked;
  }

  // The best shortest gap is one of the differences between two times.
  final gaps =
      <double>{
          for (var i = 0; i < n; i++)
            for (var j = i + 1; j < n; j++) times[j] - times[i],
        }.toList()
        ..sort();
  var lo = 0, hi = gaps.length - 1;
  while (lo < hi) {
    final mid = (lo + hi + 1) ~/ 2;
    if (greedy(gaps[mid]).length >= count) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  return greedy(gaps[lo]).take(count).toList();
}

/// A picture's time on screen: the reference's median limited to the layout's range, 2.5 to 3.5 s
/// full screen and 3 to 5 s card (Requirement 8.7).
double pictureOnScreenS(double medianS, ImageLayout layout) => medianS.clamp(layout.minS, layout.maxS).toDouble();

/// The Pictures result: [onScreenS] is each picture's time on screen, null when unknown or when
/// pictures are off. `imageEnd` in suggestions.dart already limits a picture to the layout's range,
/// so the caller uses [onScreenS] as the picture's length where the spoken line is longer or
/// shorter.
class PicturesResult extends DimensionResult {
  const PicturesResult(super.settings, super.status, [super.notes, this.onScreenS, this.applied = const []]);

  final double? onScreenS;

  /// The ids of the picture moments that were switched on.
  final List<String> applied;
}

/// Switches pictures on or off and picks the moments. [imageItems] are the project's suggested
/// picture moments (kind `image`), [editDurationS] the styled edit's length and [clipStartS] where
/// each clip begins in the edit (a missing clip counts as 0), so moments from different clips are
/// spaced on the edit's own timeline.
PicturesResult applyPictures(
  StyleProfile profile,
  EditSettings old, {
  List<EditItem> imageItems = const [],
  required double editDurationS,
  Map<String, double> clipStartS = const {},
}) {
  final d = profile.pictures;
  if (d.status.isNotMeasured) return PicturesResult(old, d.status);
  final rate = d.ratePerMin;
  if (rate == null) return PicturesResult(old, d.status);
  if (rate <= 0) return PicturesResult(old.copyWith(images: false), d.status);

  final moments = [
    for (final i in imageItems)
      if (i.kind == 'image') i,
  ];
  double timeOf(EditItem i) => (clipStartS[i.clipId] ?? 0) + i.start;
  moments.sort((a, b) {
    final c = timeOf(a).compareTo(timeOf(b));
    return c != 0 ? c : a.id.compareTo(b.id);
  });

  final wanted = pictureCount(rate, editDurationS);
  final picked = pickSpacedMoments([for (final m in moments) timeOf(m)], wanted);
  final chosen = {for (final i in picked) moments[i].id};

  final overrides = {...old.overrides};
  for (final m in moments) {
    overrides.remove(m.id);
    final want = chosen.contains(m.id);
    if (want != m.defaultOn) overrides[m.id] = want;
  }

  final layout = switch (d.layout) {
    'full' => ImageLayout.full,
    'card' => ImageLayout.card,
    _ => null,
  };
  final picks = {...old.imagePicks};
  if (layout != null) {
    for (final id in chosen) {
      picks[id] = (picks[id] ?? const ImagePick()).copyWith(layout: layout);
    }
  }

  final next = old.copyWith(images: true, overrides: overrides, imagePicks: picks);
  final median = d.medianOnScreenS;
  final onScreen = median == null || layout == null ? null : pictureOnScreenS(median, layout);

  if (chosen.length < wanted) {
    final minutes = editDurationS / 60;
    final reason =
        'The reference shows ${_fmt(rate)} pictures per minute; your edit has room for '
        '${_fmt(chosen.length / minutes)} per minute.';
    return PicturesResult(next, DimensionStatus.partlyMatched(reason), [reason], onScreen, [...chosen]);
  }
  return PicturesResult(next, d.status, const [], onScreen, [...chosen]);
}
