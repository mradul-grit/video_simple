/// Turns a measured [StyleProfile] into [EditSettings] changes, one pure function per
/// Style_Dimension. No I/O, no Riverpod. A dimension that was Not_Measured never changes the
/// settings (Requirement 15.6), and every function returns the status and notes the
/// Style_Summary shows.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../analysis/clip_result.dart' show ClipResult;
import '../edit/clip_stats.dart' show ClipStats;
import '../edit/edit_settings.dart';
import '../edit/subtitle_look.dart';
import '../edit/suggestions.dart' show EditItem, itemOn;
import '../editor/render_plan.dart' show LeadSpan;
import '../projects/output_format.dart';
import 'structure_planner.dart';
import 'style_profile.dart';
import 'subtitle_matcher.dart';
import 'transition_planner.dart';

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

// ---------------------------------------------------------------------------
// Music (Requirements 9.4 to 9.8)
// ---------------------------------------------------------------------------

/// Ducking depth the app can set, in dB (Requirement 9.5).
const double kMusicDuckMinDb = 3;
const double kMusicDuckMaxDb = 30;

/// Music volume limits (a linear gain of the track; the volume slider runs 0 to 1). 0.001 is -60 dB.
const double kMusicVolumeMin = 0.001;
const double kMusicVolumeMax = 1;

/// The music level may differ this much from the reference's before Music is Partly_Matched
/// (Requirement 9.4), in dB.
const double kMusicLevelToleranceDb = 4;

/// Shown when the project has no music track (Requirement 9.8).
const String kChooseTrackNote =
    'Your project has no music track yet. Choose a track from your phone to hear the reference\u2019s music level.';

/// The music volume that puts the music [levelDb] relative to speech. The speech plays at gain 1
/// (`voiceGain`) and a music track is taken to be as loud as speech at volume 1, so the volume is
/// the level as a linear gain, limited to the volume range.
double musicVolumeForLevel(double levelDb) =>
    math.pow(10, levelDb / 20).toDouble().clamp(kMusicVolumeMin, kMusicVolumeMax).toDouble();

/// The level relative to speech, in dB, that a music [volume] gives (the inverse of
/// [musicVolumeForLevel]).
double musicLevelForVolume(double volume) => 20 * math.log(volume.clamp(kMusicVolumeMin, kMusicVolumeMax)) / math.ln10;

/// Switches music on or off as the reference does. With music it sets the volume so the music level
/// relative to speech is within 4 dB of the reference's, and the ducking depth: the measured depth
/// limited to 3 to 30 dB for Ducked music, 0 for Steady music. The measured level is taken as the
/// music's own level, before ducking. A project with no track gets Partly_Matched and the offer to
/// choose a track (Requirement 9.8); the settings are still set so the choice sounds right later.
DimensionResult applyMusic(StyleProfile profile, EditSettings old) {
  final d = profile.music;
  if (d.status.isNotMeasured) return DimensionResult(old, d.status);
  final has = d.hasMusic;
  if (has == null) return DimensionResult(old, d.status);
  if (!has) return DimensionResult(old.copyWith(music: false), d.status);

  var next = old.copyWith(music: true);
  final reasons = <String>[];

  final level = d.levelDb;
  if (level != null) {
    final volume = musicVolumeForLevel(level);
    next = next.copyWith(musicVolume: volume);
    final got = musicLevelForVolume(volume);
    if ((got - level).abs() > kMusicLevelToleranceDb) {
      reasons.add('The reference\u2019s music is ${_fmt(level)} dB against speech; the app can reach ${_fmt(got)} dB.');
    }
  }

  final ducked = d.duckClass == 'ducked';
  if (d.duckClass == 'steady') {
    next = next.copyWith(musicDuckDepthDb: 0);
  } else if (ducked) {
    final depth = d.duckDepthDb;
    if (depth != null) {
      final applied = depth.clamp(kMusicDuckMinDb, kMusicDuckMaxDb).toDouble();
      next = next.copyWith(musicDuckDepthDb: applied);
      if (applied != depth) {
        reasons.add('The reference lowers its music ${_fmt(depth)} dB; the app lowers it ${_fmt(applied)} dB.');
      }
    }
  }

  final track = old.musicTrack;
  if (track == null || track.isEmpty) reasons.add(kChooseTrackNote);

  if (reasons.isEmpty) return DimensionResult(next, d.status);
  return DimensionResult(next, DimensionStatus.partlyMatched(reasons.join(' ')), reasons);
}

// ---------------------------------------------------------------------------
// Colour_Look (Requirements 10.2 to 10.5)
// ---------------------------------------------------------------------------

/// Limits of one clip's adjustment (Requirement 10.4). Brightness is in luma units; contrast and
/// saturation are fractions of the clip's own value; warmth is the change of the red and blue
/// channels each (the engine adds it to red and takes it from blue).
const double kBrightnessLimit = 0.15;
const double kContrastLimit = 0.25;
const double kSaturationLimit = 0.30;
const double kWarmthLimit = 0.10;

/// How far a Look_Measure may stay from the reference before Colour_Look is Partly_Matched
/// (Requirement 23): brightness 0.05, contrast and saturation 15% of the reference's, warmth 0.03.
const double kBrightnessTolerance = 0.05;
const double kContrastTolerance = 0.15;
const double kSaturationTolerance = 0.15;
const double kWarmthTolerance = 0.03;

/// Shown when the tolerance is not reached (Requirement 10.5).
const String kSkinToneNote = 'A larger change would distort skin tones.';

/// The Look_Measures of one clip. [contrast] and [saturation] are null when they were not
/// measured: [ClipStats] holds the mean luma and colour only, so [ClipLook.fromStats] leaves them
/// null and the dimension then leaves contrast and saturation as they are.
@immutable
class ClipLook {
  const ClipLook({
    required this.brightness,
    required this.r,
    required this.g,
    required this.b,
    this.contrast,
    this.saturation,
  });

  factory ClipLook.fromStats(ClipStats s, {double? contrast, double? saturation}) =>
      ClipLook(brightness: s.luma, r: s.r, g: s.g, b: s.b, contrast: contrast, saturation: saturation);

  /// Mean luma, 0 to 1.
  final double brightness;

  /// Mean red, green and blue, 0 to 1.
  final double r, g, b;

  /// Standard deviation of luma and mean saturation, null when not measured.
  final double? contrast;
  final double? saturation;

  /// Mean red minus mean blue.
  double get warmth => r - b;
}

/// The Colour_Look result: the shared warmth, contrast and saturation adjustment (the values that go
/// into `AppliedStyle.colourWarmth`, `colourContrast` and `colourSaturation`).
class ColourResult extends DimensionResult {
  const ColourResult(
    super.settings,
    super.status, [
    super.notes,
    this.warmth = 0,
    this.contrast = 0,
    this.saturation = 0,
  ]);

  final double warmth;
  final double contrast;
  final double saturation;
}

/// The look of [c] after the light with [strength] (preset `auto`; the other presets start from the
/// same exposure and white balance). Mirrors the exposure curve and the half-strength grey-world
/// balance of `LightEffect.kt`, on the clip's mean values.
ClipLook lookAfterLight(ClipLook c, double strength) {
  final k = strength.clamp(0.0, 1.0).toDouble();
  if (k == 0) return c;
  final exposure = math.pow((0.45 / c.brightness.clamp(0.05, 0.95)).clamp(0.8, 1.9), k).toDouble();
  final mean = (c.r + c.g + c.b) / 3;
  double balance(double v) => (1 + ((mean / math.max(v, 0.02)) - 1) * 0.5 * k).clamp(0.88, 1.12).toDouble();
  double channel(double v, double bal) => 1 - math.pow(1 - (v * bal).clamp(0.0, 1.0), exposure).toDouble();
  final r = channel(c.r, balance(c.r));
  final g = channel(c.g, balance(c.g));
  final b = channel(c.b, balance(c.b));
  return ClipLook(
    brightness: 0.2126 * r + 0.7152 * g + 0.0722 * b,
    r: r,
    g: g,
    b: b,
    contrast: c.contrast,
    saturation: c.saturation,
  );
}

/// The look of [c] after the warmth, contrast and saturation change of `ColourAdjustEffect.kt`,
/// ignoring clipping at 0 and 1. Warmth [warmth] moves red up and blue down by that much, so the
/// warmth measure moves by twice it.
ClipLook lookAfterColourAdjust(ClipLook c, {double warmth = 0, double contrast = 0, double saturation = 0}) {
  if (warmth == 0 && contrast == 0 && saturation == 0) return c;
  final cm = c.contrast;
  final sm = c.saturation;
  return ClipLook(
    brightness: c.brightness,
    r: c.r + warmth,
    g: c.g,
    b: c.b - warmth,
    contrast: cm == null ? null : cm * (1 + contrast),
    saturation: sm == null ? null : sm * (1 + saturation),
  );
}

/// The one shared change [delta] of a measure: [wanted] holds what each clip would need (positive
/// moves the measure up). A shared change must not move any clip away from the reference, so it
/// has the clips' common sign and the smallest need among them (never past the reference for the
/// nearest clip, so never more than twice any clip's distance); clips that disagree on the sign
/// get 0. The result is limited to [limit].
double _sharedChange(List<double> wanted, double limit) {
  if (wanted.isEmpty) return 0;
  final allUp = wanted.every((w) => w > 0);
  final allDown = wanted.every((w) => w < 0);
  if (!allUp && !allDown) return 0;
  final smallest = wanted.map((w) => w.abs()).reduce(math.min);
  return (allUp ? 1 : -1) * math.min(smallest, limit);
}

double _snap(double v) => v.abs() < 1e-12 ? 0 : v;

/// Chooses the light and the warmth, contrast and saturation adjustment for [clips] and sets them.
///
/// The engine has one light preset and strength for the project and one colour_adjust block for
/// every clip (see `render_plan.dart` and `ColourAdjustEffect.kt`), so "for each clip" is met by
/// choosing one value that does not move any clip away from the reference. Every clip's measure
/// ends no farther from the reference than it started, whatever the mix of clips.
///
/// - Light: preset `auto` with the strength (0 to 1, steps of 0.05) that brings the brightness
///   nearest the reference without moving any clip's brightness or warmth away from it or
///   brightness by more than 0.15. When no strength helps, the light is switched off.
/// - Adjustment: warmth up to +-0.10, contrast up to +-25%, saturation up to +-30%, from the clips'
///   look after the light. Contrast and saturation need [ClipLook.contrast] and
///   [ClipLook.saturation]; where no clip has them they are left alone and the dimension is
///   Partly_Matched.
///
/// A measure that stays outside the Requirement 23 tolerance makes the dimension Partly_Matched with
/// the reason that a larger change would distort skin tones (Requirement 10.5).
ColourResult applyColourLook(StyleProfile profile, EditSettings old, {required List<ClipLook> clips}) {
  final d = profile.colourLook;
  if (d.status.isNotMeasured) return _unchanged(old, d.status);
  if (d.brightness == null && d.contrast == null && d.saturation == null && d.warmth == null) {
    return _unchanged(old, d.status);
  }
  if (clips.isEmpty) return _unchanged(old, d.status);

  final refB = d.brightness;
  final refW = d.warmth;

  // Light strength: nearest brightness to the reference, never worse for any clip.
  double strength = 0;
  if (refB != null || refW != null) {
    var best = double.infinity;
    for (var step = 0; step <= 20; step++) {
      final k = step / 20;
      var ok = true;
      var score = 0.0;
      for (final c in clips) {
        final a = lookAfterLight(c, k);
        if (refB != null) {
          if ((a.brightness - refB).abs() > (c.brightness - refB).abs()) ok = false;
          if ((a.brightness - c.brightness).abs() > kBrightnessLimit) ok = false;
          score += (a.brightness - refB).abs();
        }
        if (refW != null) {
          if ((a.warmth - refW).abs() > (c.warmth - refW).abs()) ok = false;
          score += (a.warmth - refW).abs();
        }
      }
      if (ok && score < best) {
        best = score;
        strength = k;
      }
    }
  }
  final lit = [for (final c in clips) lookAfterLight(c, strength)];

  // Shared adjustment from the lit clips.
  final warmth = refW == null ? 0.0 : _sharedChange([for (final c in lit) (refW - c.warmth) / 2], kWarmthLimit);
  double relative(double? ref, double? Function(ClipLook) pick, double limit) {
    if (ref == null) return 0;
    final wanted = <double>[];
    for (final c in lit) {
      final v = pick(c);
      if (v != null && v > 1e-6) wanted.add(ref / v - 1);
    }
    return _sharedChange(wanted, limit);
  }

  final contrast = relative(d.contrast, (c) => c.contrast, kContrastLimit);
  final saturation = relative(d.saturation, (c) => c.saturation, kSaturationLimit);

  var next = old;
  if (refB != null || refW != null) {
    next = next.copyWith(light: strength == 0 ? LightPreset.off : LightPreset.auto);
    if (strength > 0) next = next.copyWith(lightStrength: strength);
  }
  final w = _snap(warmth), ct = _snap(contrast), sa = _snap(saturation);
  if (w != 0 || ct != 0 || sa != 0) next = next.copyWith(colourAdjustStrength: 1);
  final applied = next.appliedStyle;
  if (applied != null) {
    next = next.copyWith(appliedStyle: applied.copyWith(colourWarmth: w, colourContrast: ct, colourSaturation: sa));
  }

  // Which measures stay outside the tolerance.
  final reasons = <String>[];
  final finals = [for (final c in lit) lookAfterColourAdjust(c, warmth: w, contrast: ct, saturation: sa)];
  bool beyond(double? ref, double? Function(ClipLook) pick, double tolerance, {bool relativeTolerance = false}) {
    if (ref == null) return false;
    final allowed = relativeTolerance ? tolerance * ref.abs() : tolerance;
    for (final c in finals) {
      final v = pick(c);
      if (v != null && (v - ref).abs() > allowed) return true;
    }
    return false;
  }

  final far = [
    if (beyond(refB, (c) => c.brightness, kBrightnessTolerance)) 'brightness',
    if (beyond(d.contrast, (c) => c.contrast, kContrastTolerance, relativeTolerance: true)) 'contrast',
    if (beyond(d.saturation, (c) => c.saturation, kSaturationTolerance, relativeTolerance: true)) 'saturation',
    if (beyond(refW, (c) => c.warmth, kWarmthTolerance)) 'warmth',
  ];
  if (far.isNotEmpty) {
    reasons.add('The ${far.join(', ')} of your clips stays apart from the reference\u2019s. $kSkinToneNote');
  }

  final unmeasured = [
    if (d.contrast != null && !clips.any((c) => c.contrast != null)) 'contrast',
    if (d.saturation != null && !clips.any((c) => c.saturation != null)) 'saturation',
  ];
  if (unmeasured.isNotEmpty) {
    reasons.add(
      'The ${unmeasured.join(' and ')} of your clips was not measured, so ${unmeasured.length == 1 ? 'it is' : 'they are'} left as it is.',
    );
  }

  if (reasons.isEmpty) return ColourResult(next, d.status, const [], w, ct, sa);
  return ColourResult(next, DimensionStatus.partlyMatched(reasons.join(' ')), reasons, w, ct, sa);
}

/// A Colour_Look result that changes nothing; the same [old] instance, so a Not_Measured
/// dimension is visibly untouched.
ColourResult _unchanged(EditSettings old, DimensionStatus status) => ColourResult(old, status);

// ---------------------------------------------------------------------------
// Composition: applyStyle, removeStyle and the dimension switches
// (Requirements 15.1, 15.5, 15.6, 16.2, 16.3, 16.5, 16.6, 17.2 to 17.4)
// ---------------------------------------------------------------------------

/// The output preset a project starts with.
const String kDefaultOutputPreset = 'reels';

/// What [applyStyle] needs to know about the project besides the settings. Everything is optional:
/// a dimension that lacks its input is applied as far as it can be (no clips: Colour_Look is left
/// as it is; no [buildPlan]: no Structure and no planned transitions).
@immutable
class StyleInputs {
  const StyleInputs({
    this.items = const [],
    this.firstClipShape,
    this.editDurationS,
    this.clipStartS = const {},
    this.clips = const [],
    this.noHookReason = kNoHookCaptionReason,
    this.results = const {},
    this.clipOrder = const [],
    this.buildPlan,
    this.priorities,
    this.prioritiesMissingReason,
    this.hook,
    this.boundaries = const [],
    this.userTransitions = UserTransitions.empty,
  });

  /// Every suggestion item of the project (captions, pictures, cuts), without the `cut.trim` and
  /// `zoom.step` items of a style (those are left out whatever is passed).
  final List<EditItem> items;

  /// Shape class of the first video clip (see [classifyShape]), for the Format dimension.
  final String? firstClipShape;

  /// The edit's length for the picture count; when null it is measured with [buildPlan], else 0.
  final double? editDurationS;
  final Map<String, double> clipStartS;

  /// Look of each clip, for Colour_Look.
  final List<ClipLook> clips;
  final String noHookReason;

  /// For Structure: clip results, clip order, the plan builder, Line_Priorities (null when missing),
  /// why they are missing, and the editorial AI pass's hook span.
  final Map<String, ClipResult> results;
  final List<String> clipOrder;
  final StructurePlanBuilder? buildPlan;
  final Map<int, double>? priorities;
  final String? prioritiesMissingReason;
  final Map<String, dynamic>? hook;

  /// The transition mix, kinds and duration the user chose, to apply over the reference's. Empty on
  /// a first apply; a re-apply and a dimension switch pass the previous record's.
  final UserTransitions userTransitions;

  /// Shot_Boundaries for Transitions when there is no [buildPlan] to read them from.
  final List<ShotBoundary> boundaries;
}

/// The outcome of [applyStyle] and [setStyleDimension].
@immutable
class StyleApplication {
  const StyleApplication({
    required this.settings,
    required this.preset,
    required this.statuses,
    required this.notes,
    this.structureItems = const [],
    this.leadSpans = const [],
  });

  /// The new settings. [EditSettings.appliedStyle] holds the record: the structure plan, the
  /// Hook_Caption duration (`hookDurationS`), the picture on-screen time (`pictureOnScreenS`) and
  /// the snapshots [removeStyle] needs.
  final EditSettings settings;

  /// The project's output preset after the style. The caller stores it through the project's
  /// preset setter when it differs from the one it passed in.
  final String preset;

  /// The Dimension_Status of every dimension by key, with the reasons in [notes].
  final Map<String, DimensionStatus> statuses;
  final Map<String, List<String>> notes;

  /// The `cut.trim` and `zoom.step` items of the plan, to add to the project's items for
  /// `buildRenderPlan`.
  final List<EditItem> structureItems;

  /// `buildRenderPlan`'s `leadSpans` (the Hook_Line move).
  final List<LeadSpan> leadSpans;
}

/// The outcome of [removeStyle].
@immutable
class StyleRemoval {
  const StyleRemoval(this.settings, this.preset);

  final EditSettings settings;

  /// The project's output preset after the removal.
  final String preset;
}

const Object _absent = Object();

bool _deepEq(Object? a, Object? b) {
  if (a is num && b is num) return a == b;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !_deepEq(a[k], b[k])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEq(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

Object? _at(Map<String, dynamic> m, String k) => m.containsKey(k) ? m[k] : _absent;

/// Settings fields that hold one entry per item: merged entry by entry, so one switch the user set
/// does not hold back the others.
const _perEntryKeys = {'overrides', 'image_picks'};

/// Field-wise 3-way merge of settings JSON. A field the user left as the style set it
/// (`current == base`) takes the [target]'s value; a field the user changed keeps the current one.
Map<String, dynamic> _merge3(Map<String, dynamic> base, Map<String, dynamic> current, Map<String, dynamic> target) {
  final out = <String, dynamic>{};
  for (final k in {...current.keys, ...target.keys}) {
    final b = _at(base, k), c = _at(current, k), t = _at(target, k);
    if (_perEntryKeys.contains(k)) {
      out[k] = _merge3(
        ((b is Map ? b : const {})).cast<String, dynamic>(),
        ((c is Map ? c : const {})).cast<String, dynamic>(),
        ((t is Map ? t : const {})).cast<String, dynamic>(),
      );
      continue;
    }
    final pick = _deepEq(b, c) ? t : c;
    if (!identical(pick, _absent)) out[k] = pick;
  }
  return out;
}

Map<String, dynamic> _settingsJson(EditSettings s) => s.toJson()..remove('applied_style');

/// Removes the style: every setting the style changed and the user has not changed since goes back
/// to its Pre_Style_Settings value, every field the user changed since is kept (Requirement 17.3),
/// and the structure plan, transitions, Hook_Caption duration and picture time go with the record
/// (they live in [EditSettings.appliedStyle]). The output preset follows the same rule: it goes
/// back to its pre-style value unless the user changed it since. [preset] is the project's current
/// output preset; the caller stores the returned one through the preset setter.
///
/// Right after [applyStyle] this returns exactly the settings and preset that were passed to it
/// (Requirement 17.5). Without an applied style it returns its input.
StyleRemoval removeStyle(EditSettings current, {required String preset}) {
  final a = current.appliedStyle;
  if (a == null) return StyleRemoval(current, preset);
  final merged =
      a.appliedSettings.isEmpty
          ? {...a.preStyleSettings}
          : _merge3(a.appliedSettings, _settingsJson(current), a.preStyleSettings);
  merged['applied_style'] = null;
  final applied = a.appliedPreset, pre = a.prePreset;
  final restoredPreset = applied != null && pre != null && preset == applied ? pre : preset;
  return StyleRemoval(EditSettings.fromJson(merged), restoredPreset);
}

/// Applies [profile] to [old] as one new settings value, so the caller makes one undo step.
///
/// Every dimension in [onDimensions] that was measured is applied by its own function; a
/// Not_Measured dimension changes nothing (Requirement 15.6) and is left out of the stored set.
/// The per-item switches the user set before applying are kept (Requirement 15.5). When [old]
/// already has a style it is replaced: the earlier one is removed first (see [removeStyle]), so the
/// result starts from the earlier Pre_Style_Settings (Requirement 17.4), and applying the same
/// profile twice gives the same settings as once (Requirement 17.6).
///
/// [preset] is the project's output preset; the Format dimension may change it and the new value
/// is [StyleApplication.preset]. The record stored in [EditSettings.appliedStyle] keeps the
/// Pre_Style_Settings, the settings as applied, the structure plan, the Hook_Caption duration and
/// the picture on-screen time.
StyleApplication applyStyle(
  StyleProfile profile,
  EditSettings old, {
  required Set<String> onDimensions,
  String preset = kDefaultOutputPreset,
  StyleInputs inputs = const StyleInputs(),
}) {
  var base = old;
  var basePreset = preset;
  if (old.appliedStyle != null) {
    final r = removeStyle(old, preset: preset);
    base = r.settings;
    basePreset = r.preset;
  }
  return _derive(
    profile,
    base,
    basePreset,
    _measuredOnly(profile, onDimensions),
    inputs,
    pre: base.toJson(),
    prePreset: basePreset,
  );
}

Set<String> _measuredOnly(StyleProfile profile, Set<String> keys) => {
  for (final k in keys)
    if (profile.dimensions[k] case final d? when !d.status.isNotMeasured) k,
};

/// Switches one dimension of an applied style off or on as one new settings value. Off puts the
/// dimension's settings back to their Pre_Style_Settings values; on sets them from [profile]
/// again. Fields the user changed since the style was applied are kept. Off then on gives back the
/// same settings (Requirement 17.7). Without an applied style, or for a Not_Measured dimension, or
/// when nothing changes, the settings come back as they were.
StyleApplication setStyleDimension(
  StyleProfile profile,
  EditSettings current,
  String dimension, {
  required bool on,
  String preset = kDefaultOutputPreset,
  StyleInputs inputs = const StyleInputs(),
}) {
  final a = current.appliedStyle;
  final d = profile.dimensions[dimension];
  final unchanged = StyleApplication(
    settings: current,
    preset: preset,
    statuses: {for (final e in profile.dimensions.entries) e.key: e.value.status},
    notes: const {},
    structureItems: structureItems(a?.structure ?? StructurePlan.empty),
  );
  if (a == null || d == null || d.status.isNotMeasured) return unchanged;
  final nextOn = {...a.onDimensions};
  if (on ? !nextOn.add(dimension) : !nextOn.remove(dimension)) return unchanged;

  // The same derivation as a fresh apply, from the settings with the style taken off.
  final removal = removeStyle(current, preset: preset);
  final fresh = _derive(
    profile,
    removal.settings,
    removal.preset,
    nextOn,
    inputs,
    pre: a.preStyleSettings,
    prePreset: a.prePreset ?? removal.preset,
  );
  final fa = fresh.settings.appliedStyle!;

  // What the user changed since stays; everything else takes the new derivation.
  final freshJson = _settingsJson(fresh.settings);
  final merged = a.appliedSettings.isEmpty ? freshJson : _merge3(a.appliedSettings, _settingsJson(current), freshJson);
  merged['applied_style'] = null;

  final carried = carryStructureSwitches(a.structure, fa.structure);
  final appliedPreset = a.appliedPreset;
  final outPreset = appliedPreset != null && preset != appliedPreset ? preset : fresh.preset;
  final settings = EditSettings.fromJson(merged).copyWith(appliedStyle: fa.copyWith(structure: carried));
  return StyleApplication(
    settings: settings,
    preset: outPreset,
    statuses: fresh.statuses,
    notes: fresh.notes,
    structureItems: structureItems(carried),
    leadSpans: carried.hookMoveOn == fa.structure.hookMoveOn ? fresh.leadSpans : const [],
  );
}

/// [app], a new derivation of the applied style, with the per-item switches of [was] (the structure
/// plan it replaces) carried over: see [carryStructureSwitches].
StyleApplication withCarriedSwitches(StyleApplication app, StructurePlan was) {
  final a = app.settings.appliedStyle;
  if (a == null) return app;
  final carried = carryStructureSwitches(was, a.structure);
  if (carried == a.structure) return app;
  return StyleApplication(
    settings: app.settings.copyWith(appliedStyle: a.copyWith(structure: carried)),
    preset: app.preset,
    statuses: app.statuses,
    notes: app.notes,
    structureItems: structureItems(carried),
    leadSpans: carried.hookMoveOn == a.structure.hookMoveOn ? app.leadSpans : const [],
  );
}

/// [fresh], a new derivation of the style, with the per-item switches the user set in [was] (the
/// structure plan before) carried over, matched by id: a transition, trim or framing change that
/// was switched off stays off. The Hook_Line move stays off when the user switched it off for the
/// same line (the planner always sets the move on together with the line, so a plan that names a
/// line with the move off is the user's choice). It cannot be carried over a Structure switch-off:
/// the dimension off leaves no line in the plan, so switching Structure on again moves the hook.
StructurePlan carryStructureSwitches(StructurePlan was, StructurePlan fresh) {
  bool offBefore(Iterable<({String id, bool on})> items, String id) => items.any((i) => i.id == id && !i.on);
  final keepHookOff =
      fresh.hookMoveOn && was.hookLineId != null && !was.hookMoveOn && was.hookLineId == fresh.hookLineId;
  return fresh.copyWith(
    hookMoveOn: keepHookOff ? false : fresh.hookMoveOn,
    trims: [
      for (final t in fresh.trims)
        offBefore([for (final o in was.trims) (id: o.id, on: o.on)], t.id) ? t.copyWith(on: false) : t,
    ],
    framingChanges: [
      for (final f in fresh.framingChanges)
        offBefore([for (final o in was.framingChanges) (id: o.id, on: o.on)], f.id) ? f.copyWith(on: false) : f,
    ],
    transitions: [
      for (final t in fresh.transitions)
        offBefore([for (final o in was.transitions) (id: o.id, on: o.on)], t.id) ? t.copyWith(on: false) : t,
    ],
  );
}

StyleApplication _derive(
  StyleProfile profile,
  EditSettings base,
  String basePreset,
  Set<String> on,
  StyleInputs inputs, {
  required Map<String, dynamic> pre,
  required String prePreset,
}) {
  final statuses = {for (final e in profile.dimensions.entries) e.key: e.value.status};
  final notes = <String, List<String>>{};
  void record(String key, DimensionResult r) {
    statuses[key] = r.status;
    if (r.notes.isEmpty) {
      notes.remove(key);
    } else {
      notes[key] = r.notes;
    }
  }

  final items = [
    for (final i in inputs.items)
      if (i.kind != 'cut.trim' && i.kind != 'zoom.step') i,
  ];
  final build = inputs.buildPlan;
  var next = base;
  var preset = basePreset;
  double? hookDurationS, pictureOnScreenS;

  if (on.contains('format')) {
    final r = applyFormat(profile, preset, firstClipShape: inputs.firstClipShape);
    preset = r.preset;
    record('format', DimensionResult(next, r.status, r.notes));
  }
  if (on.contains('pacing')) {
    final r = applyPacing(profile, next);
    next = r.settings;
    record('pacing', r);
  }
  if (on.contains('zoom_framing')) {
    final r = applyZoomFraming(profile, next, preset: preset);
    next = r.settings;
    record('zoom_framing', r);
  }
  if (on.contains('subtitle_look')) {
    final r = applySubtitleLook(profile, next);
    next = r.settings;
    record('subtitle_look', r);
  }
  if (on.contains('headline')) {
    final r = applyHeadline(profile, next, captionItems: items, noHookReason: inputs.noHookReason);
    next = r.settings;
    hookDurationS = r.hookDurationS;
    record('headline', r);
  }
  if (on.contains('pictures')) {
    final duration = inputs.editDurationS ?? build?.call(next, items, const []).durationS ?? 0;
    final r = applyPictures(profile, next, imageItems: items, editDurationS: duration, clipStartS: inputs.clipStartS);
    next = r.settings;
    pictureOnScreenS = r.onScreenS;
    record('pictures', r);
  }
  // A switch the user set by hand always wins over the style (Requirement 15.5).
  next = next.copyWith(overrides: {...next.overrides, ...base.overrides});
  if (on.contains('music')) {
    final r = applyMusic(profile, next);
    next = r.settings;
    record('music', r);
  }

  // The colour adjustment is stored in the record, so the record exists before Colour_Look runs.
  next = next.copyWith(
    appliedStyle: AppliedStyle(
      profileName: profile.name,
      onDimensions: on,
      preStyleSettings: pre,
      profileJson: StyleProfilePrinter.print(profile),
    ),
  );
  if (on.contains('colour_look')) {
    final r = applyColourLook(profile, next, clips: inputs.clips);
    next = r.settings;
    record('colour_look', r);
  }

  var plan = StructurePlan.empty;
  var structureOut = const <EditItem>[];
  var lead = const <LeadSpan>[];
  final structureOn = on.contains('structure');
  if (build != null && (structureOn || (on.contains('pacing') && on.contains('zoom_framing')))) {
    final r = planStructure(
      profile: profile,
      settings: next,
      onDimensions: on,
      results: inputs.results,
      clipOrder: inputs.clipOrder,
      items: items,
      buildPlan: build,
      priorities: inputs.priorities,
      prioritiesMissingReason: inputs.prioritiesMissingReason,
      hook: inputs.hook,
    );
    next = r.settings;
    plan = r.structure;
    structureOut = r.items;
    lead = r.leadSpans;
    if (structureOn) record('structure', r);
    final avg = r.framing?.avgShotAfterS;
    if (on.contains('pacing') && avg != null) {
      record('pacing', applyPacing(profile, next, styledAvgShotLengthS: avg));
    }
  }

  if (on.contains('transitions')) {
    final boundaries =
        build == null
            ? inputs.boundaries
            : shotBoundaries(build(next, [...items, ...structureOut], lead).timeline.segments);
    final r = applyTransitions(profile, next, boundaries, structure: plan, user: inputs.userTransitions);
    next = r.settings;
    plan = r.structure;
    record('transitions', r);
  }

  final applied = next.appliedStyle!;
  final snapshot = _settingsJson(next);
  final record0 = applied.copyWith(
    structure: plan,
    appliedSettings: snapshot,
    prePreset: prePreset,
    appliedPreset: preset,
    hookDurationS: hookDurationS,
    pictureOnScreenS: pictureOnScreenS,
    userTransitions: inputs.userTransitions,
  );
  return StyleApplication(
    settings: next.copyWith(appliedStyle: record0),
    preset: preset,
    statuses: statuses,
    notes: notes,
    structureItems: structureOut,
    leadSpans: lead,
  );
}
