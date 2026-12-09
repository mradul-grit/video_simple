/// Turns the phone's measurement of a reference video into a [StyleProfile] (Requirements 2, 4 to
/// 14). The native side measures numbers and categories; the decisions about what counts as
/// matched, partly matched or not measured, and the plain-language reasons, are made here so they
/// can be tested without a phone.
///
/// Privacy (Requirements 3.5 and 3.9): the Uri and file name are registered with
/// [CrashReporter.addSensitive] for the length of the analysis and are never logged, never put in
/// a message, and never stored in the profile. The style name is chosen by the caller.
library;

import 'dart:math' as math;

import 'package:flutter/services.dart' show PlatformException;
import 'package:media_engine/media_engine.dart';

import '../../core/crash_reporter.dart';
import '../edit/edit_settings.dart' show Pace;
import 'style_profile.dart';
import 'subtitle_matcher.dart';

// ---------------------------------------------------------------------------
// Thresholds and limits (Requirements 2, 4 to 12). Named so the tests and the applier agree.
// ---------------------------------------------------------------------------

/// Fewer Shot_Boundaries than this and the Transitions dimension is Not_Measured (Requirement 2.14).
const int kMinShotBoundaries = 4;

/// Punch_In_Strength the applier can reach (Requirement 5.6). Outside it, Zoom is Partly_Matched.
const double kMinPunchInStrength = 1.05;
const double kMaxPunchInStrength = 1.40;

/// Words shown at once that the subtitle chunker supports (Requirement 6.13).
const int kMinWordsPerChunk = 1;
const int kMaxWordsPerChunk = 6;

/// Where the subtitle centre may sit (Requirement 6.15), as fractions of the frame.
const double kMinSubtitleX = 0.2;
const double kMaxSubtitleX = 0.8;
const double kMinSubtitleY = 0.1;
const double kMaxSubtitleY = 0.95;

/// Ducking depth the applier can set, in dB (Requirement 9.5).
const double kMinDuckDepthDb = 3;
const double kMaxDuckDepthDb = 30;

/// Longest and shortest reference the analysis accepts, in seconds (Requirements 2.3 and 2.4).
const double kMaxReferenceDurationS = 180;
const double kMinReferenceDurationS = 5;

/// Style name used when the caller gives none. Never derived from the file name.
const String kDefaultStyleName = 'My style';

// ---------------------------------------------------------------------------
// Plain_Language_Line reasons
// ---------------------------------------------------------------------------

const String kReasonNoSound = 'the video has no sound';
const String kReasonNoSpeech = 'no speech was found';
const String kReasonNoFace = "no speaker's face was found";
const String kReasonTooFewCuts = 'the video has too few cuts to tell';
const String kReasonScript = 'subtitles in this script cannot be read yet';
const String kReasonNoPicture = 'no picture could be read from the video';
const String kReasonNoLength = 'the length of the video could not be read';

/// Not_Matched_Item kinds, in the order the profile lists them (Requirement 14).
const String kNotMatchedOtherTransitions = 'other_transitions';
const String kNotMatchedAnimatedText = 'animated_text';
const String kNotMatchedFont = 'font';
const String kNotMatchedMovingFootage = 'moving_footage';
const String kNotMatchedCameraMove = 'camera_move';
const String kNotMatchedLayout = 'split_screen';
const String kNotMatchedSoundEffect = 'sound_effect';

/// The fixed order of Not_Matched_Items, whatever order the phone reported them in.
const List<String> kNotMatchedOrder = [
  kNotMatchedOtherTransitions,
  kNotMatchedAnimatedText,
  kNotMatchedFont,
  kNotMatchedMovingFootage,
  kNotMatchedCameraMove,
  kNotMatchedLayout,
  kNotMatchedSoundEffect,
];

// ---------------------------------------------------------------------------
// Subtitle matcher hook (task 3.3)
// ---------------------------------------------------------------------------

/// What the nearest-Subtitle_Style matcher returns: the style's name (a `SubtitleStyle` enum name)
/// and any extra Not_Matched_Items, such as the font that clearly differs (Requirement 6.18).
class SubtitleMatch {
  const SubtitleMatch({required this.styleCategory, this.notMatched = const []});

  final String styleCategory;
  final List<NotMatchedItem> notMatched;
}

/// Picks the nearest preset for the measured subtitle features (`subtitle_matcher.dart`, task 3.3).
/// It sees the measured features of the profile's Subtitle_Look record only. Until it is passed to
/// [StyleAnalyzer] or [styleProfileFromMeasurement], `styleCategory` stays null.
typedef SubtitleMatcher = SubtitleMatch Function(SubtitleLookStyle measured);

// ---------------------------------------------------------------------------
// Result
// ---------------------------------------------------------------------------

/// The outcome of checking and analysing a reference. A sealed result, so the screen never needs a
/// try/catch around the analysis.
sealed class ReferenceCheckResult {
  const ReferenceCheckResult();
}

/// The reference was measured. [profile] has at least one measured dimension.
class ReferenceOk extends ReferenceCheckResult {
  const ReferenceOk(this.profile);

  final StyleProfile profile;
}

/// The reference cannot be used. [message] is a Plain_Language_Line with no Uri or file name.
class ReferenceProblem extends ReferenceCheckResult {
  const ReferenceProblem({required this.code, required this.message, this.retryable = false, this.reasons = const []});

  static const unreadable = 'UNREADABLE';
  static const noVideoTrack = 'NO_VIDEO_TRACK';
  static const outOfMemory = 'OUT_OF_MEMORY';
  static const tooWarm = 'TOO_WARM';
  static const tempLimit = 'TEMP_LIMIT';
  static const failed = 'FAILED';

  /// Every dimension came back Not_Measured (Requirement 2.11).
  static const nothingMeasured = 'NOTHING_MEASURED';

  final String code;
  final String message;

  /// True when "Try again" can help (the phone was warm or short of memory, or a one-off failure).
  final bool retryable;

  /// For [nothingMeasured]: the reason of each dimension.
  final List<String> reasons;
}

/// The user tapped Cancel. The project is unchanged.
class ReferenceCancelled extends ReferenceCheckResult {
  const ReferenceCancelled();
}

/// Maps a native error code (`REF_*` or `CANCELLED`) to a result. Unknown codes are a plain failure.
ReferenceCheckResult mapReferenceError(String? code) {
  switch (code) {
    case 'CANCELLED':
      return const ReferenceCancelled();
    case 'REF_UNREADABLE':
      return const ReferenceProblem(
        code: ReferenceProblem.unreadable,
        message: 'This video cannot be read. Pick another video.',
      );
    case 'REF_NO_VIDEO_TRACK':
      return const ReferenceProblem(
        code: ReferenceProblem.noVideoTrack,
        message: 'This file has no picture. Pick another video.',
      );
    case 'REF_OUT_OF_MEMORY':
      return const ReferenceProblem(
        code: ReferenceProblem.outOfMemory,
        message: 'The phone ran out of memory. Close other apps and try again.',
        retryable: true,
      );
    case 'REF_TOO_WARM':
      return const ReferenceProblem(
        code: ReferenceProblem.tooWarm,
        message: 'The phone is too warm. Let it cool down, then try again.',
        retryable: true,
      );
    case 'REF_TEMP_LIMIT':
      return const ReferenceProblem(
        code: ReferenceProblem.tempLimit,
        message: 'The analysis needs more temporary space than allowed. Pick a shorter video.',
      );
    default:
      // REF_FAILED and anything unexpected: no detail, so no Uri can leak through a message.
      return const ReferenceProblem(
        code: ReferenceProblem.failed,
        message: 'This video cannot be analysed. Try again or pick another video.',
        retryable: true,
      );
  }
}

// ---------------------------------------------------------------------------
// StyleAnalyzer
// ---------------------------------------------------------------------------

/// Calls the phone's analysis once and builds the [StyleProfile].
class StyleAnalyzer {
  StyleAnalyzer({required MediaEngine engine, this.subtitleMatcher = nearestSubtitleStyle, DateTime Function()? now})
    : _engine = engine,
      _now = now ?? DateTime.now;

  final MediaEngine _engine;

  /// The nearest Subtitle_Style search. Defaults to [nearestSubtitleStyle]; null leaves
  /// `styleCategory` empty.
  final SubtitleMatcher? subtitleMatcher;
  final DateTime Function() _now;

  /// Analyses [uri]. [fileName] (when known) and the Uri are hidden from crash reports for the
  /// length of the call. [styleName] is the name of the saved style; it is never taken from the
  /// file. [onStage] gets the stage in plain words and the fraction within it. Never throws.
  Future<ReferenceCheckResult> run(
    String uri, {
    String? fileName,
    String styleName = kDefaultStyleName,
    String? taskId,
    void Function(String stage, double progress)? onStage,
  }) async {
    CrashReporter.addSensitive([uri, if (fileName != null) fileName]);
    try {
      final StyleMeasurement m;
      try {
        m = await _engine.analyzeReference(uri, taskId: taskId, onStage: onStage);
      } on PlatformException catch (e) {
        return mapReferenceError(e.code);
      } on Object {
        return mapReferenceError(null);
      }
      final profile = styleProfileFromMeasurement(
        m,
        name: styleName,
        analyzedAt: _now(),
        subtitleMatcher: subtitleMatcher,
      );
      if (profile.allNotMeasured) return nothingMeasured(profile);
      return ReferenceOk(profile);
    } finally {
      CrashReporter.clearSensitive();
    }
  }

  /// The problem shown when no dimension could be measured (Requirement 2.11). The project stays
  /// as it was: the caller writes nothing.
  static ReferenceProblem nothingMeasured(StyleProfile profile) {
    final reasons = <String>[];
    for (final d in profile.dimensions.values) {
      final r = d.status.reason;
      if (r != null && r.isNotEmpty && !reasons.contains(r)) reasons.add(r);
    }
    final why = reasons.isEmpty ? '' : ' (${reasons.join('; ')})';
    return ReferenceProblem(
      code: ReferenceProblem.nothingMeasured,
      message: 'This video cannot be used as a reference$why. Your project is unchanged.',
      reasons: reasons,
    );
  }
}

// ---------------------------------------------------------------------------
// Measurement to profile
// ---------------------------------------------------------------------------

/// Builds the profile from one measurement (the design's `StyleProfile.fromMeasurement`). Pure.
StyleProfile styleProfileFromMeasurement(
  StyleMeasurement m, {
  required String name,
  required DateTime analyzedAt,
  SubtitleMatcher? subtitleMatcher,
}) {
  // Without a single readable frame the picture dimensions cannot be measured.
  final colourMeasured = m.brightness != 0 || m.contrast != 0 || m.saturation != 0 || m.warmth != 0;
  final hasPicture = m.shotCount >= 1 || colourMeasured;
  final hasLength = m.durationS > 0 && m.durationS.isFinite;

  var subtitle = _subtitle(m, hasPicture);
  final notMatched = <NotMatchedItem>[..._notMatched(m, subtitle, hasPicture)];
  if (subtitleMatcher != null && subtitle.hasSubtitles == true) {
    final match = subtitleMatcher(subtitle);
    subtitle = _withCategory(subtitle, match.styleCategory);
    for (final extra in match.notMatched) {
      if (!notMatched.any((n) => n.kind == extra.kind)) notMatched.add(extra);
    }
  }

  return StyleProfile(
    name: name,
    analyzedAt: analyzedAt.toUtc(),
    pacing: _pacing(m, hasPicture),
    zoomFraming: _zoom(m, hasPicture),
    subtitleLook: subtitle,
    headline: _headline(m, hasPicture),
    pictures: _pictures(m, hasPicture),
    music: _music(m),
    colourLook: _colour(m, hasPicture),
    format: _format(m, hasLength),
    transitions: _transitions(m, hasPicture),
    structure:
        hasLength
            ? const StructureStyle(status: DimensionStatus.matched())
            : const StructureStyle(status: DimensionStatus.notMeasured(kReasonNoLength)),
    notMatched: _inFixedOrder(notMatched),
  );
}

// ---- helpers ----

String _s(double v) => v.toStringAsFixed(1);

/// Share of the font size that the recogniser's text box covers: about 0.69 for Latin (cap
/// height) and about 1.18 for Devanagari (matras and the headline bar), measured on the device.
const double kLatinGlyphBoxOverFont = 0.69;
const double kDevanagariGlyphBoxOverFont = 1.18;

/// Line-box height ratio of the standard subtitle (see `kStandardSubtitleHeightFrac`).
const double kSubtitleLineHeightRatio = 1.15;

/// Converts the measured glyph-box height (fraction of the frame height) to the profile's
/// `textHeightFrac`, which is the line box: font size times 1.15.
double? lineBoxHeightFrac(double? glyphHeight, String? script) {
  final g = _num(glyphHeight, 0, 1);
  if (g == null) return null;
  final ratio = script == 'devanagari' ? kDevanagariGlyphBoxOverFont : kLatinGlyphBoxOverFont;
  return (g / ratio * kSubtitleLineHeightRatio).clamp(0, 1).toDouble();
}

double? _num(double? v, double min, double max) {
  if (v == null || !v.isFinite) return null;
  return v.clamp(min, max).toDouble();
}

/// Phone colours may arrive sign-extended; the profile holds 0 to 0xFFFFFFFF.
int? _argb(int? v) => v == null ? null : v & 0xFFFFFFFF;

double? _median(List<double> values) {
  if (values.isEmpty) return null;
  final s = [...values]..sort();
  final mid = s.length ~/ 2;
  return s.length.isOdd ? s[mid] : (s[mid - 1] + s[mid]) / 2;
}

/// The Pace whose kept silence is nearest to the measured Kept_Pause (Requirement 4.3). Ties go to
/// the slower pace.
String _nearestPace(double keptPauseS) {
  var best = Pace.natural;
  var bestGap = double.infinity;
  for (final p in Pace.values) {
    final gap = (p.keepS - keptPauseS).abs();
    if (gap < bestGap) {
      best = p;
      bestGap = gap;
    }
  }
  return best.name;
}

PacingStyle _pacing(StyleMeasurement m, bool hasPicture) {
  if (!hasPicture || m.shotCount < 1 || !m.avgShotLengthS.isFinite || m.avgShotLengthS <= 0) {
    return const PacingStyle(status: DimensionStatus.notMeasured(kReasonNoPicture));
  }
  final avg = _num(m.avgShotLengthS, 0, 3600);
  // The Kept_Pause needs sound and speech (Requirements 2.6 and 2.7).
  final String? why = m.noAudioTrack ? kReasonNoSound : (m.noSpeechFound ? kReasonNoSpeech : null);
  final pause = why == null ? _num(m.medianKeptPauseS, 0, 3600) : null;
  if (why != null || pause == null) {
    return PacingStyle(
      status: DimensionStatus.partlyMatched(
        why == null
            ? 'the length of the pauses could not be measured'
            : 'the length of the pauses could not be measured: $why',
      ),
      avgShotLengthS: avg,
    );
  }
  return PacingStyle(
    status: const DimensionStatus.matched(),
    avgShotLengthS: avg,
    medianKeptPauseS: pause,
    pace: _nearestPace(pause),
  );
}

ZoomFramingStyle _zoom(StyleMeasurement m, bool hasPicture) {
  if (!hasPicture) return const ZoomFramingStyle(status: DimensionStatus.notMeasured(kReasonNoPicture));
  if (m.noFaceFound) return const ZoomFramingStyle(status: DimensionStatus.notMeasured(kReasonNoFace));
  final strength = _num(m.punchInStrength, 1, 10);
  final rate = _num(m.punchInRate, 0, 1000);
  final framing = m.framingClass == 'fit' ? 'fit' : 'fill';
  DimensionStatus status = const DimensionStatus.matched();
  if (strength != null && (strength < kMinPunchInStrength || strength > kMaxPunchInStrength)) {
    final applied = strength.clamp(kMinPunchInStrength, kMaxPunchInStrength).toDouble();
    status = DimensionStatus.partlyMatched(
      'the reference zooms ${strength.toStringAsFixed(2)}x and StoryForge can zoom '
      '${kMinPunchInStrength.toStringAsFixed(2)}x to ${kMaxPunchInStrength.toStringAsFixed(2)}x, '
      'so ${applied.toStringAsFixed(2)}x is used',
    );
  }
  return ZoomFramingStyle(
    status: status,
    punchInRate: rate ?? 0.0,
    punchInStrength: strength,
    framingClass: framing,
    faceX: _num(m.faceX, 0, 1),
    faceY: _num(m.faceY, 0, 1),
  );
}

SubtitleLookStyle _subtitle(StyleMeasurement m, bool hasPicture) {
  if (!hasPicture) return const SubtitleLookStyle(status: DimensionStatus.notMeasured(kReasonNoPicture));
  if (m.subtitleScript == 'other') {
    return const SubtitleLookStyle(status: DimensionStatus.notMeasured(kReasonScript));
  }
  if (!m.hasSubtitles) {
    return const SubtitleLookStyle(status: DimensionStatus.matched(), hasSubtitles: false);
  }
  final rawWords = m.subtitleWordsPerChunk;
  final words = rawWords?.clamp(kMinWordsPerChunk, kMaxWordsPerChunk).toInt();
  final cx = _num(m.subtitleCentreX, 0, 1);
  final cy = _num(m.subtitleCentreY, 0, 1);
  final reasons = <String>[];
  if (rawWords != null && words != rawWords) {
    reasons.add(
      'the reference shows $rawWords words at once and StoryForge shows $kMinWordsPerChunk to $kMaxWordsPerChunk, so $words is used',
    );
  }
  if (cx != null && (cx < kMinSubtitleX || cx > kMaxSubtitleX)) {
    final used = cx.clamp(kMinSubtitleX, kMaxSubtitleX).toDouble();
    reasons.add('the reference puts subtitles at ${_s(cx * 100)}% of the width and StoryForge uses ${_s(used * 100)}%');
  }
  if (cy != null && (cy < kMinSubtitleY || cy > kMaxSubtitleY)) {
    final used = cy.clamp(kMinSubtitleY, kMaxSubtitleY).toDouble();
    reasons.add(
      'the reference puts subtitles at ${_s(cy * 100)}% of the height and StoryForge uses ${_s(used * 100)}%',
    );
  }
  return SubtitleLookStyle(
    status: reasons.isEmpty ? const DimensionStatus.matched() : DimensionStatus.partlyMatched(reasons.join('; ')),
    hasSubtitles: true,
    wordsPerChunk: words,
    textColor: _argb(m.subtitleTextColor),
    highlightColor: _argb(m.subtitleHighlightColor),
    boxColor: _argb(m.subtitleBackColor),
    centreX: cx,
    centreY: cy,
    textHeightFrac: lineBoxHeightFrac(m.subtitleTextHeightFrac, m.subtitleScript),
    uppercase: m.subtitleUppercase,
    script: m.subtitleScript,
    box: m.subtitleBox,
    hasOutline: m.subtitleHasOutline,
    highlightMode: m.subtitleHighlightMode,
    effect: m.subtitleEffect,
    hasGradient: m.subtitleHasGradient,
    hasDepth: m.subtitleHas3dDepth,
    hasSpeakerName: m.subtitleHasSpeakerName,
    hasEmoji: m.subtitleHasEmoji,
    hasTwoLanguageLines: m.subtitleTwoLanguageLines,
    fontClass: m.subtitleFontClass,
  );
}

SubtitleLookStyle _withCategory(SubtitleLookStyle s, String category) => SubtitleLookStyle(
  status: s.status,
  hasSubtitles: s.hasSubtitles,
  styleCategory: category,
  wordsPerChunk: s.wordsPerChunk,
  textColor: s.textColor,
  highlightColor: s.highlightColor,
  boxColor: s.boxColor,
  centreX: s.centreX,
  centreY: s.centreY,
  textHeightFrac: s.textHeightFrac,
  uppercase: s.uppercase,
  script: s.script,
  box: s.box,
  hasOutline: s.hasOutline,
  highlightMode: s.highlightMode,
  effect: s.effect,
  hasGradient: s.hasGradient,
  hasDepth: s.hasDepth,
  hasSpeakerName: s.hasSpeakerName,
  hasEmoji: s.hasEmoji,
  hasTwoLanguageLines: s.hasTwoLanguageLines,
  fontClass: s.fontClass,
);

HeadlineStyle _headline(StyleMeasurement m, bool hasPicture) {
  if (!hasPicture) return const HeadlineStyle(status: DimensionStatus.notMeasured(kReasonNoPicture));
  return HeadlineStyle(
    status: const DimensionStatus.matched(),
    hasHeadline: m.hasHeadline,
    durationS: m.hasHeadline ? _num(m.headlineDurationS, 0, 3600) : null,
    hasKeyPointText: m.hasKeyPointText,
  );
}

PicturesStyle _pictures(StyleMeasurement m, bool hasPicture) {
  if (!hasPicture) return const PicturesStyle(status: DimensionStatus.notMeasured(kReasonNoPicture));
  final rate = _num(m.pictureRatePerMin, 0, 1000) ?? 0.0;
  return PicturesStyle(
    status: const DimensionStatus.matched(),
    ratePerMin: rate,
    medianOnScreenS: rate > 0 ? _num(m.medianPictureOnScreenS, 0, 3600) : null,
    layout: rate > 0 && (m.pictureLayout == 'full' || m.pictureLayout == 'card') ? m.pictureLayout : null,
  );
}

MusicStyle _music(StyleMeasurement m) {
  if (m.noAudioTrack) return const MusicStyle(status: DimensionStatus.notMeasured(kReasonNoSound));
  if (!m.hasMusic) return const MusicStyle(status: DimensionStatus.matched(), hasMusic: false);
  final level = _num(m.musicLevelDb, -120, 60);
  if (m.noSpeechFound) {
    // Level and ducking are both relative to speech.
    return const MusicStyle(
      status: DimensionStatus.partlyMatched('the music level and ducking could not be measured: $kReasonNoSpeech'),
      hasMusic: true,
    );
  }
  final ducked = m.musicDuckClass == 'ducked';
  final depth = ducked ? _num(m.musicDuckDepthDb, 0, 120) : null;
  DimensionStatus status = const DimensionStatus.matched();
  if (depth != null && (depth < kMinDuckDepthDb || depth > kMaxDuckDepthDb)) {
    final used = depth.clamp(kMinDuckDepthDb, kMaxDuckDepthDb).toDouble();
    status = DimensionStatus.partlyMatched(
      'the reference lowers its music by ${_s(depth)} dB and StoryForge can lower it '
      '${kMinDuckDepthDb.toStringAsFixed(0)} to ${kMaxDuckDepthDb.toStringAsFixed(0)} dB, so ${_s(used)} dB is used',
    );
  }
  return MusicStyle(
    status: status,
    hasMusic: true,
    levelDb: level,
    duckClass: m.musicDuckClass == 'ducked' || m.musicDuckClass == 'steady' ? m.musicDuckClass : null,
    duckDepthDb: depth,
  );
}

ColourLookStyle _colour(StyleMeasurement m, bool hasPicture) {
  final measured = m.brightness != 0 || m.contrast != 0 || m.saturation != 0 || m.warmth != 0;
  if (!hasPicture || !measured) return const ColourLookStyle(status: DimensionStatus.notMeasured(kReasonNoPicture));
  return ColourLookStyle(
    status: const DimensionStatus.matched(),
    brightness: _num(m.brightness, 0, 1),
    contrast: _num(m.contrast, 0, 1),
    saturation: _num(m.saturation, 0, 1),
    warmth: _num(m.warmth, -1, 1),
  );
}

/// The phone's shape names to the profile's (`landscape` is `horizontal`, `portrait` is `portrait45`).
String _shape(String native) => switch (native) {
  'vertical' => 'vertical',
  'square' => 'square',
  'landscape' => 'horizontal',
  'portrait' => 'portrait45',
  _ => 'other',
};

FormatStyle _format(StyleMeasurement m, bool hasLength) {
  if (!hasLength) return const FormatStyle(status: DimensionStatus.notMeasured(kReasonNoLength));
  return FormatStyle(
    status: const DimensionStatus.matched(),
    shapeClass: _shape(m.shapeClass),
    durationS: _num(m.durationS, 0, 86400),
  );
}

TransitionsStyle _transitions(StyleMeasurement m, bool hasPicture) {
  if (!hasPicture) return const TransitionsStyle(status: DimensionStatus.notMeasured(kReasonNoPicture));
  if (m.tooFewShotBoundaries || m.transitions.length < kMinShotBoundaries) {
    return const TransitionsStyle(status: DimensionStatus.notMeasured(kReasonTooFewCuts));
  }
  final total = m.transitions.length;
  final counts = {for (final k in TransitionKind.values) k: 0};
  final durations = {for (final k in TransitionKind.values) k: <double>[]};
  var hard = 0;
  for (final t in m.transitions) {
    if (t.kind == 'hard_cut') {
      hard++;
      continue;
    }
    final kind = TransitionKind.fromKey(t.kind);
    if (kind == null) continue; // 'other' and anything unknown: counted in other transitions
    counts[kind] = counts[kind]! + 1;
    final d = t.durationS;
    if (d != null && d.isFinite && d >= 0) durations[kind]!.add(d);
  }
  final other = _otherTransitions(m);
  return TransitionsStyle(
    status:
        other == 0
            ? const DimensionStatus.matched()
            : DimensionStatus.partlyMatched(
              '$other of $total transitions are kinds StoryForge cannot draw, so they stay as plain cuts',
            ),
    rates: {for (final k in TransitionKind.values) k: counts[k]! / total},
    hardCutRate: hard / total,
    medianDurationS: {
      for (final k in TransitionKind.values)
        if (_median(durations[k]!) != null) k: math.min(_median(durations[k]!)!, 60.0),
    },
  );
}

/// How many Shot_Boundaries are a transition that is not one of the five kinds.
int _otherTransitions(StyleMeasurement m) {
  var n = 0;
  for (final t in m.transitions) {
    if (t.kind != 'hard_cut' && TransitionKind.fromKey(t.kind) == null) n++;
  }
  return n;
}

List<NotMatchedItem> _notMatched(StyleMeasurement m, SubtitleLookStyle subtitle, bool hasPicture) {
  final items = <NotMatchedItem>[];
  final reported = m.notMatchedKinds.toSet();
  final other = _otherTransitions(m);
  if (other > 0 || reported.contains('transition')) {
    final count = other > 0 ? other : 1;
    items.add(
      NotMatchedItem(
        kind: kNotMatchedOtherTransitions,
        count: count,
        reason: 'StoryForge draws five kinds of transition; the other kinds in the reference stay as plain cuts.',
      ),
    );
  }
  if (reported.contains('animated_text')) {
    items.add(
      const NotMatchedItem(
        kind: kNotMatchedAnimatedText,
        reason: 'StoryForge cannot add moving or animated text and graphics.',
      ),
    );
  }
  // The font item is not added here: only the subtitle matcher knows the chosen preset's font, and
  // Requirement 6.18 adds the item only when the reference's font clearly differs from it.
  if (reported.contains('moving_footage')) {
    items.add(
      const NotMatchedItem(
        kind: kNotMatchedMovingFootage,
        reason: 'StoryForge suggests pictures in place of footage that does not show the speaker.',
      ),
    );
  }
  if (reported.contains('camera_move')) {
    items.add(
      const NotMatchedItem(kind: kNotMatchedCameraMove, reason: 'StoryForge cannot add camera moves within a shot.'),
    );
  }
  if (reported.contains('split_screen')) {
    items.add(
      const NotMatchedItem(
        kind: kNotMatchedLayout,
        reason: 'StoryForge cannot copy split screens or changes of camera angle.',
      ),
    );
  }
  if (reported.contains('sound_effect')) {
    items.add(
      const NotMatchedItem(kind: kNotMatchedSoundEffect, reason: 'StoryForge cannot add sound effects at cuts.'),
    );
  }
  return items;
}

/// Known kinds first in [kNotMatchedOrder]; any others (from the matcher) after them, in the order given.
List<NotMatchedItem> _inFixedOrder(List<NotMatchedItem> items) {
  int rank(NotMatchedItem n) {
    final i = kNotMatchedOrder.indexOf(n.kind);
    return i < 0 ? kNotMatchedOrder.length : i;
  }

  final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])];
  indexed.sort((a, b) {
    final c = rank(a.$2).compareTo(rank(b.$2));
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}
