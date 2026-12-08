import 'dart:convert';

import 'package:flutter/foundation.dart';

/// The JSON schema version this app writes and fully understands.
const int kStyleSchemaVersion = 1;

/// Reason given to a dimension that an older file does not carry.
const String kAddedInLaterVersion = 'added in a later app version';

/// The Style_Dimensions, in the fixed order the printer writes them.
const List<String> kStyleDimensionKeys = [
  'pacing',
  'zoom_framing',
  'subtitle_look',
  'headline',
  'pictures',
  'music',
  'colour_look',
  'format',
  'transitions',
  'structure',
];

/// Why a style could not be read. [code] is one of [invalidJson], [invalidField],
/// [newerAppRequired]; [field] names the offending field when there is one.
@immutable
class ParseError implements Exception {
  const ParseError(this.code, this.message, {this.field});

  static const invalidJson = 'INVALID_JSON';
  static const invalidField = 'INVALID_FIELD';
  static const newerAppRequired = 'NEWER_APP_REQUIRED';

  final String code;
  final String message;
  final String? field;

  @override
  String toString() => 'ParseError($code${field == null ? '' : ', $field'}: $message)';
}

enum DimensionState { matched, partlyMatched, notMeasured }

/// Whether a dimension was measured and how much of it can be matched.
@immutable
class DimensionStatus {
  const DimensionStatus._(this.state, this.reason);

  const DimensionStatus.matched() : this._(DimensionState.matched, null);
  const DimensionStatus.partlyMatched(String reason) : this._(DimensionState.partlyMatched, reason);
  const DimensionStatus.notMeasured(String reason) : this._(DimensionState.notMeasured, reason);

  final DimensionState state;
  final String? reason;

  bool get isMatched => state == DimensionState.matched;
  bool get isPartlyMatched => state == DimensionState.partlyMatched;
  bool get isNotMeasured => state == DimensionState.notMeasured;

  String get _key => switch (state) {
    DimensionState.matched => 'matched',
    DimensionState.partlyMatched => 'partly_matched',
    DimensionState.notMeasured => 'not_measured',
  };

  Map<String, dynamic> toJson() => {'status': _key, if (reason != null) 'reason': reason};

  @override
  bool operator ==(Object other) => other is DimensionStatus && other.state == state && other.reason == reason;

  @override
  int get hashCode => Object.hash(state, reason);

  @override
  String toString() => 'DimensionStatus($_key${reason == null ? '' : ', $reason'})';
}

/// Something in the reference that the app cannot copy, with the plain-language reason.
@immutable
class NotMatchedItem {
  const NotMatchedItem({required this.kind, required this.reason, this.count = 1});

  final String kind;
  final int count;
  final String reason;

  Map<String, dynamic> toJson() => {'kind': kind, 'count': count, 'reason': reason};

  @override
  bool operator ==(Object other) =>
      other is NotMatchedItem && other.kind == kind && other.count == count && other.reason == reason;

  @override
  int get hashCode => Object.hash(kind, count, reason);

  @override
  String toString() => 'NotMatchedItem($kind, $count, $reason)';
}

/// The five transition kinds. A Hard_Cut is the absence of one.
enum TransitionKind {
  crossDissolve('cross_dissolve'),
  fadeColour('fade_colour'),
  zoom('zoom'),
  slidePush('slide_push'),
  flash('flash');

  const TransitionKind(this.key);

  /// The name used in JSON.
  final String key;

  static TransitionKind? fromKey(Object? key) {
    for (final k in values) {
      if (k.key == key) return k;
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// Dimension records. Numbers and categories only: no text from the reference.
// ---------------------------------------------------------------------------

/// Base of the dimension records. Equality compares the JSON form, the same stringify
/// approach `EditSettings` uses.
@immutable
abstract class StyleDimension {
  const StyleDimension(this.status);

  final DimensionStatus status;

  /// The dimension's own fields, in fixed order (without the status).
  Map<String, dynamic> fields();

  Map<String, dynamic> toJson() => {...status.toJson(), ...fields()};

  @override
  bool operator ==(Object other) =>
      other is StyleDimension && other.runtimeType == runtimeType && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => Object.hash(runtimeType, jsonEncode(toJson()));

  @override
  String toString() => '$runtimeType(${jsonEncode(toJson())})';
}

class PacingStyle extends StyleDimension {
  const PacingStyle({required DimensionStatus status, this.avgShotLengthS, this.medianKeptPauseS, this.pace})
    : super(status);

  const PacingStyle.notMeasured()
    : avgShotLengthS = null,
      medianKeptPauseS = null,
      pace = null,
      super(const DimensionStatus.notMeasured(kAddedInLaterVersion));

  final double? avgShotLengthS;
  final double? medianKeptPauseS;

  /// `natural`, `tight` or `veryTight` (the `Pace` enum names).
  final String? pace;

  @override
  Map<String, dynamic> fields() => {
    'avg_shot_length_s': avgShotLengthS,
    'median_kept_pause_s': medianKeptPauseS,
    'pace': pace,
  };
}

class ZoomFramingStyle extends StyleDimension {
  const ZoomFramingStyle({
    required DimensionStatus status,
    this.punchInRate,
    this.punchInStrength,
    this.framingClass,
    this.faceX,
    this.faceY,
  }) : super(status);

  const ZoomFramingStyle.notMeasured()
    : punchInRate = null,
      punchInStrength = null,
      framingClass = null,
      faceX = null,
      faceY = null,
      super(const DimensionStatus.notMeasured(kAddedInLaterVersion));

  final double? punchInRate;

  /// Median ratio of the larger to the smaller face height.
  final double? punchInStrength;

  /// `fill` or `fit`.
  final String? framingClass;
  final double? faceX;
  final double? faceY;

  @override
  Map<String, dynamic> fields() => {
    'punch_in_rate': punchInRate,
    'punch_in_strength': punchInStrength,
    'framing_class': framingClass,
    'face_x': faceX,
    'face_y': faceY,
  };
}

class SubtitleLookStyle extends StyleDimension {
  const SubtitleLookStyle({
    required DimensionStatus status,
    this.hasSubtitles,
    this.styleCategory,
    this.wordsPerChunk,
    this.textColor,
    this.highlightColor,
    this.boxColor,
    this.centreX,
    this.centreY,
    this.textHeightFrac,
    this.uppercase,
    this.script,
    this.box,
    this.hasOutline,
    this.highlightMode,
    this.effect,
    this.hasGradient,
    this.hasDepth,
    this.hasSpeakerName,
    this.hasEmoji,
    this.hasTwoLanguageLines,
    this.fontClass,
  }) : super(status);

  const SubtitleLookStyle.notMeasured()
    : hasSubtitles = null,
      styleCategory = null,
      wordsPerChunk = null,
      textColor = null,
      highlightColor = null,
      boxColor = null,
      centreX = null,
      centreY = null,
      textHeightFrac = null,
      uppercase = null,
      script = null,
      box = null,
      hasOutline = null,
      highlightMode = null,
      effect = null,
      hasGradient = null,
      hasDepth = null,
      hasSpeakerName = null,
      hasEmoji = null,
      hasTwoLanguageLines = null,
      fontClass = null,
      super(const DimensionStatus.notMeasured(kAddedInLaterVersion));

  final bool? hasSubtitles;
  final String? styleCategory;

  /// Median words on screen at once, 1 to 6.
  final int? wordsPerChunk;

  /// ARGB colours.
  final int? textColor;
  final int? highlightColor;
  final int? boxColor;
  final double? centreX;
  final double? centreY;
  final double? textHeightFrac;
  final bool? uppercase;

  /// `latin`, `devanagari` or `other`.
  final String? script;

  /// `none`, `block` or `bubble`.
  final String? box;
  final bool? hasOutline;
  final String? highlightMode;
  final String? effect;
  final bool? hasGradient;
  final bool? hasDepth;
  final bool? hasSpeakerName;
  final bool? hasEmoji;
  final bool? hasTwoLanguageLines;
  final String? fontClass;

  @override
  Map<String, dynamic> fields() => {
    'has_subtitles': hasSubtitles,
    'style_category': styleCategory,
    'words_per_chunk': wordsPerChunk,
    'text_color': textColor,
    'highlight_color': highlightColor,
    'box_color': boxColor,
    'centre_x': centreX,
    'centre_y': centreY,
    'text_height_frac': textHeightFrac,
    'uppercase': uppercase,
    'script': script,
    'box': box,
    'has_outline': hasOutline,
    'highlight_mode': highlightMode,
    'effect': effect,
    'has_gradient': hasGradient,
    'has_depth': hasDepth,
    'has_speaker_name': hasSpeakerName,
    'has_emoji': hasEmoji,
    'has_two_language_lines': hasTwoLanguageLines,
    'font_class': fontClass,
  };
}

class HeadlineStyle extends StyleDimension {
  const HeadlineStyle({required DimensionStatus status, this.hasHeadline, this.durationS, this.hasKeyPointText})
    : super(status);

  const HeadlineStyle.notMeasured()
    : hasHeadline = null,
      durationS = null,
      hasKeyPointText = null,
      super(const DimensionStatus.notMeasured(kAddedInLaterVersion));

  final bool? hasHeadline;
  final double? durationS;
  final bool? hasKeyPointText;

  @override
  Map<String, dynamic> fields() => {
    'has_headline': hasHeadline,
    'duration_s': durationS,
    'has_key_point_text': hasKeyPointText,
  };
}

class PicturesStyle extends StyleDimension {
  const PicturesStyle({required DimensionStatus status, this.ratePerMin, this.medianOnScreenS, this.layout})
    : super(status);

  const PicturesStyle.notMeasured()
    : ratePerMin = null,
      medianOnScreenS = null,
      layout = null,
      super(const DimensionStatus.notMeasured(kAddedInLaterVersion));

  final double? ratePerMin;
  final double? medianOnScreenS;

  /// `full` or `card`.
  final String? layout;

  @override
  Map<String, dynamic> fields() => {
    'rate_per_min': ratePerMin,
    'median_on_screen_s': medianOnScreenS,
    'layout': layout,
  };
}

class MusicStyle extends StyleDimension {
  const MusicStyle({required DimensionStatus status, this.hasMusic, this.levelDb, this.duckClass, this.duckDepthDb})
    : super(status);

  const MusicStyle.notMeasured()
    : hasMusic = null,
      levelDb = null,
      duckClass = null,
      duckDepthDb = null,
      super(const DimensionStatus.notMeasured(kAddedInLaterVersion));

  final bool? hasMusic;

  /// Music level relative to speech, in dB.
  final double? levelDb;

  /// `ducked` or `steady`.
  final String? duckClass;
  final double? duckDepthDb;

  @override
  Map<String, dynamic> fields() => {
    'has_music': hasMusic,
    'level_db': levelDb,
    'duck_class': duckClass,
    'duck_depth_db': duckDepthDb,
  };
}

class ColourLookStyle extends StyleDimension {
  const ColourLookStyle({required DimensionStatus status, this.brightness, this.contrast, this.saturation, this.warmth})
    : super(status);

  const ColourLookStyle.notMeasured()
    : brightness = null,
      contrast = null,
      saturation = null,
      warmth = null,
      super(const DimensionStatus.notMeasured(kAddedInLaterVersion));

  /// Brightness, contrast and saturation are 0 to 1; warmth is -1 (cool) to 1 (warm).
  final double? brightness;
  final double? contrast;
  final double? saturation;
  final double? warmth;

  @override
  Map<String, dynamic> fields() => {
    'brightness': brightness,
    'contrast': contrast,
    'saturation': saturation,
    'warmth': warmth,
  };
}

class FormatStyle extends StyleDimension {
  const FormatStyle({required DimensionStatus status, this.shapeClass, this.durationS}) : super(status);

  const FormatStyle.notMeasured()
    : shapeClass = null,
      durationS = null,
      super(const DimensionStatus.notMeasured(kAddedInLaterVersion));

  /// `vertical`, `horizontal`, `square`, `portrait45` or `other`.
  final String? shapeClass;
  final double? durationS;

  @override
  Map<String, dynamic> fields() => {'shape_class': shapeClass, 'duration_s': durationS};
}

class TransitionsStyle extends StyleDimension {
  const TransitionsStyle({
    required DimensionStatus status,
    this.rates = const {},
    this.hardCutRate,
    this.medianDurationS = const {},
  }) : super(status);

  const TransitionsStyle.notMeasured()
    : rates = const {},
      hardCutRate = null,
      medianDurationS = const {},
      super(const DimensionStatus.notMeasured(kAddedInLaterVersion));

  /// Share of Shot_Boundaries per kind (0 to 1). A missing kind counts as 0.
  final Map<TransitionKind, double> rates;

  /// Share of Shot_Boundaries that are Hard_Cuts.
  final double? hardCutRate;

  /// Median Transition_Duration per kind, in seconds. Only kinds that occur.
  final Map<TransitionKind, double> medianDurationS;

  @override
  Map<String, dynamic> fields() => {
    'rates':
        status.isNotMeasured
            ? null
            : {for (final k in TransitionKind.values) k.key: rates[k] ?? 0.0, 'hard_cut': hardCutRate ?? 0.0},
    'median_duration_s':
        status.isNotMeasured
            ? null
            : {
              for (final k in TransitionKind.values)
                if (medianDurationS[k] != null) k.key: medianDurationS[k],
            },
  };
}

class StructureStyle extends StyleDimension {
  const StructureStyle({required DimensionStatus status, this.hasHookLine}) : super(status);

  const StructureStyle.notMeasured()
    : hasHookLine = null,
      super(const DimensionStatus.notMeasured(kAddedInLaterVersion));

  final bool? hasHookLine;

  @override
  Map<String, dynamic> fields() => {'has_hook_line': hasHookLine};
}

// ---------------------------------------------------------------------------
// StyleProfile
// ---------------------------------------------------------------------------

/// What was measured in one reference video: one record per Style_Dimension.
@immutable
class StyleProfile {
  const StyleProfile({
    required this.name,
    required this.analyzedAt,
    this.pacing = const PacingStyle.notMeasured(),
    this.zoomFraming = const ZoomFramingStyle.notMeasured(),
    this.subtitleLook = const SubtitleLookStyle.notMeasured(),
    this.headline = const HeadlineStyle.notMeasured(),
    this.pictures = const PicturesStyle.notMeasured(),
    this.music = const MusicStyle.notMeasured(),
    this.colourLook = const ColourLookStyle.notMeasured(),
    this.format = const FormatStyle.notMeasured(),
    this.transitions = const TransitionsStyle.notMeasured(),
    this.structure = const StructureStyle.notMeasured(),
    this.notMatched = const [],
    this.schemaNotes = const [],
  });

  /// Reads a profile from decoded JSON. Throws [ParseError].
  factory StyleProfile.fromJson(Map<String, dynamic> j) => _parseProfile(j);

  /// Reads a profile from JSON text. Throws [ParseError].
  factory StyleProfile.parse(String text) => StyleProfileParser.parse(text);

  int get schemaVersion => kStyleSchemaVersion;

  final String name;
  final DateTime analyzedAt;
  final PacingStyle pacing;
  final ZoomFramingStyle zoomFraming;
  final SubtitleLookStyle subtitleLook;
  final HeadlineStyle headline;
  final PicturesStyle pictures;
  final MusicStyle music;
  final ColourLookStyle colourLook;
  final FormatStyle format;
  final TransitionsStyle transitions;
  final StructureStyle structure;
  final List<NotMatchedItem> notMatched;
  final List<String> schemaNotes;

  /// Every dimension by its JSON key, in printing order.
  Map<String, StyleDimension> get dimensions => {
    'pacing': pacing,
    'zoom_framing': zoomFraming,
    'subtitle_look': subtitleLook,
    'headline': headline,
    'pictures': pictures,
    'music': music,
    'colour_look': colourLook,
    'format': format,
    'transitions': transitions,
    'structure': structure,
  };

  /// True when no dimension could be measured.
  bool get allNotMeasured => dimensions.values.every((d) => d.status.isNotMeasured);

  StyleProfile copyWith({
    String? name,
    PacingStyle? pacing,
    ZoomFramingStyle? zoomFraming,
    SubtitleLookStyle? subtitleLook,
    HeadlineStyle? headline,
    PicturesStyle? pictures,
    MusicStyle? music,
    ColourLookStyle? colourLook,
    FormatStyle? format,
    TransitionsStyle? transitions,
    StructureStyle? structure,
    List<NotMatchedItem>? notMatched,
    List<String>? schemaNotes,
  }) => StyleProfile(
    name: name ?? this.name,
    analyzedAt: analyzedAt,
    pacing: pacing ?? this.pacing,
    zoomFraming: zoomFraming ?? this.zoomFraming,
    subtitleLook: subtitleLook ?? this.subtitleLook,
    headline: headline ?? this.headline,
    pictures: pictures ?? this.pictures,
    music: music ?? this.music,
    colourLook: colourLook ?? this.colourLook,
    format: format ?? this.format,
    transitions: transitions ?? this.transitions,
    structure: structure ?? this.structure,
    notMatched: notMatched ?? this.notMatched,
    schemaNotes: schemaNotes ?? this.schemaNotes,
  );

  /// Keys in the fixed order of design.md.
  Map<String, dynamic> toJson() => {
    'schema_version': kStyleSchemaVersion,
    'name': name,
    'analyzed_at': analyzedAt.toUtc().toIso8601String(),
    'pacing': pacing.toJson(),
    'zoom_framing': zoomFraming.toJson(),
    'subtitle_look': subtitleLook.toJson(),
    'headline': headline.toJson(),
    'pictures': pictures.toJson(),
    'music': music.toJson(),
    'colour_look': colourLook.toJson(),
    'format': format.toJson(),
    'transitions': transitions.toJson(),
    'structure': structure.toJson(),
    'not_matched': [for (final n in notMatched) n.toJson()],
    'schema_notes': schemaNotes,
  };

  @override
  bool operator ==(Object other) => other is StyleProfile && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;

  @override
  String toString() => 'StyleProfile(${jsonEncode(toJson())})';
}

/// Writes a [StyleProfile] as JSON text with a schema version and keys in a fixed order.
class StyleProfilePrinter {
  const StyleProfilePrinter._();

  static String print(StyleProfile profile) => jsonEncode(profile.toJson());
}

/// Reads JSON text written by [StyleProfilePrinter] (or an older version of it).
class StyleProfileParser {
  const StyleProfileParser._();

  /// Throws [ParseError].
  static StyleProfile parse(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (e) {
      throw ParseError(ParseError.invalidJson, 'The style is not valid JSON (${e.message}).');
    }
    if (decoded is! Map) {
      throw const ParseError(ParseError.invalidJson, 'The style must be a JSON object.');
    }
    return _parseProfile(decoded.cast<String, dynamic>());
  }

  /// The same as [parse], returning the error instead of throwing it.
  static ({StyleProfile? profile, ParseError? error}) tryParse(String text) {
    try {
      return (profile: parse(text), error: null);
    } on ParseError catch (e) {
      return (profile: null, error: e);
    }
  }
}

// ---------------------------------------------------------------------------
// Parser internals
// ---------------------------------------------------------------------------

ParseError _bad(String field, String problem) =>
    ParseError(ParseError.invalidField, 'The value of "$field" $problem.', field: field);

/// Reads typed, range-checked values from one dimension's map. A key that is absent
/// sets [missing]; a null value is a measured "unknown" and is allowed.
class _Reader {
  _Reader(this.path, this.j);

  final String path;
  final Map<String, dynamic> j;
  bool missing = false;

  Object? _raw(String k) {
    if (!j.containsKey(k)) {
      missing = true;
      return null;
    }
    return j[k];
  }

  double? number(String k, double min, double max) {
    final v = _raw(k);
    if (v == null) return null;
    if (v is! num || !v.isFinite) throw _bad('$path.$k', 'must be a number');
    if (v < min || v > max) throw _bad('$path.$k', 'must be between $min and $max');
    return v.toDouble();
  }

  int? integer(String k, int min, int max) {
    final v = _raw(k);
    if (v == null) return null;
    if (v is! num || !v.isFinite || v != v.truncate()) throw _bad('$path.$k', 'must be a whole number');
    if (v < min || v > max) throw _bad('$path.$k', 'must be between $min and $max');
    return v.toInt();
  }

  bool? flag(String k) {
    final v = _raw(k);
    if (v == null) return null;
    if (v is! bool) throw _bad('$path.$k', 'must be true or false');
    return v;
  }

  String? text(String k, {Set<String>? allowed}) {
    final v = _raw(k);
    if (v == null) return null;
    if (v is! String) throw _bad('$path.$k', 'must be text');
    if (allowed != null && !allowed.contains(v)) {
      throw _bad('$path.$k', 'must be one of ${allowed.join(', ')}');
    }
    return v;
  }

  Map<String, dynamic>? map(String k) {
    final v = _raw(k);
    if (v == null) return null;
    if (v is! Map) throw _bad('$path.$k', 'must be an object');
    return v.cast<String, dynamic>();
  }
}

const _argbMax = 0xFFFFFFFF;

DimensionStatus? _readStatus(String key, Map<String, dynamic> j) {
  final s = j['status'];
  if (s == null) return null;
  if (s is! String) throw _bad('$key.status', 'must be text');
  final reason = j['reason'];
  if (reason != null && reason is! String) throw _bad('$key.reason', 'must be text');
  return switch (s) {
    'matched' => const DimensionStatus.matched(),
    'partly_matched' => DimensionStatus.partlyMatched((reason as String?) ?? ''),
    'not_measured' => DimensionStatus.notMeasured((reason as String?) ?? ''),
    _ => throw _bad('$key.status', 'must be matched, partly_matched or not_measured'),
  };
}

/// Reads one dimension. An absent dimension, an absent status or an absent field (a style
/// written by an older app) gives the dimension's not-measured record instead of an error.
T _dimension<T extends StyleDimension>(
  Map<String, dynamic> root,
  String key,
  T Function(String reason) none,
  T Function(DimensionStatus status, _Reader r) build,
) {
  final raw = root[key];
  if (raw == null) return none(kAddedInLaterVersion);
  if (raw is! Map) throw _bad(key, 'must be an object');
  final j = raw.cast<String, dynamic>();
  final status = _readStatus(key, j);
  if (status == null) return none(kAddedInLaterVersion);
  if (status.isNotMeasured) return none(status.reason ?? '');
  final r = _Reader(key, j);
  final built = build(status, r);
  return r.missing ? none(kAddedInLaterVersion) : built;
}

StyleProfile _parseProfile(Map<String, dynamic> j) {
  final version = j['schema_version'];
  if (version is! num || version != version.truncate()) {
    throw _bad('schema_version', 'must be a whole number');
  }
  if (version > kStyleSchemaVersion) {
    throw ParseError(
      ParseError.newerAppRequired,
      'This style was made by a newer version of the app. Update the app to use it.',
      field: 'schema_version',
    );
  }
  if (version < 0) throw _bad('schema_version', 'must not be negative');

  final name = j['name'];
  if (name is! String) throw _bad('name', 'must be text');
  final at = j['analyzed_at'];
  final analyzedAt = at is String ? DateTime.tryParse(at) : null;
  if (analyzedAt == null) throw _bad('analyzed_at', 'must be a date and time');

  final pacing = _dimension<PacingStyle>(
    j,
    'pacing',
    (r) => PacingStyle(status: DimensionStatus.notMeasured(r)),
    (s, r) => PacingStyle(
      status: s,
      avgShotLengthS: r.number('avg_shot_length_s', 0, 3600),
      medianKeptPauseS: r.number('median_kept_pause_s', 0, 3600),
      pace: r.text('pace', allowed: const {'natural', 'tight', 'veryTight'}),
    ),
  );

  final zoom = _dimension<ZoomFramingStyle>(
    j,
    'zoom_framing',
    (r) => ZoomFramingStyle(status: DimensionStatus.notMeasured(r)),
    (s, r) => ZoomFramingStyle(
      status: s,
      punchInRate: r.number('punch_in_rate', 0, 1000),
      punchInStrength: r.number('punch_in_strength', 1, 10),
      framingClass: r.text('framing_class', allowed: const {'fill', 'fit'}),
      faceX: r.number('face_x', 0, 1),
      faceY: r.number('face_y', 0, 1),
    ),
  );

  final subtitle = _dimension<SubtitleLookStyle>(
    j,
    'subtitle_look',
    (r) => SubtitleLookStyle(status: DimensionStatus.notMeasured(r)),
    (s, r) => SubtitleLookStyle(
      status: s,
      hasSubtitles: r.flag('has_subtitles'),
      styleCategory: r.text('style_category'),
      wordsPerChunk: r.integer('words_per_chunk', 1, 6),
      textColor: r.integer('text_color', 0, _argbMax),
      highlightColor: r.integer('highlight_color', 0, _argbMax),
      boxColor: r.integer('box_color', 0, _argbMax),
      centreX: r.number('centre_x', 0, 1),
      centreY: r.number('centre_y', 0, 1),
      textHeightFrac: r.number('text_height_frac', 0, 1),
      uppercase: r.flag('uppercase'),
      script: r.text('script', allowed: const {'latin', 'devanagari', 'other'}),
      box: r.text('box', allowed: const {'none', 'block', 'bubble'}),
      hasOutline: r.flag('has_outline'),
      highlightMode: r.text('highlight_mode'),
      effect: r.text('effect'),
      hasGradient: r.flag('has_gradient'),
      hasDepth: r.flag('has_depth'),
      hasSpeakerName: r.flag('has_speaker_name'),
      hasEmoji: r.flag('has_emoji'),
      hasTwoLanguageLines: r.flag('has_two_language_lines'),
      fontClass: r.text('font_class'),
    ),
  );

  final headline = _dimension<HeadlineStyle>(
    j,
    'headline',
    (r) => HeadlineStyle(status: DimensionStatus.notMeasured(r)),
    (s, r) => HeadlineStyle(
      status: s,
      hasHeadline: r.flag('has_headline'),
      durationS: r.number('duration_s', 0, 3600),
      hasKeyPointText: r.flag('has_key_point_text'),
    ),
  );

  final pictures = _dimension<PicturesStyle>(
    j,
    'pictures',
    (r) => PicturesStyle(status: DimensionStatus.notMeasured(r)),
    (s, r) => PicturesStyle(
      status: s,
      ratePerMin: r.number('rate_per_min', 0, 1000),
      medianOnScreenS: r.number('median_on_screen_s', 0, 3600),
      layout: r.text('layout', allowed: const {'full', 'card'}),
    ),
  );

  final music = _dimension<MusicStyle>(
    j,
    'music',
    (r) => MusicStyle(status: DimensionStatus.notMeasured(r)),
    (s, r) => MusicStyle(
      status: s,
      hasMusic: r.flag('has_music'),
      levelDb: r.number('level_db', -120, 60),
      duckClass: r.text('duck_class', allowed: const {'ducked', 'steady'}),
      duckDepthDb: r.number('duck_depth_db', 0, 120),
    ),
  );

  final colour = _dimension<ColourLookStyle>(
    j,
    'colour_look',
    (r) => ColourLookStyle(status: DimensionStatus.notMeasured(r)),
    (s, r) => ColourLookStyle(
      status: s,
      brightness: r.number('brightness', 0, 1),
      contrast: r.number('contrast', 0, 1),
      saturation: r.number('saturation', 0, 1),
      warmth: r.number('warmth', -1, 1),
    ),
  );

  final format = _dimension<FormatStyle>(
    j,
    'format',
    (r) => FormatStyle(status: DimensionStatus.notMeasured(r)),
    (s, r) => FormatStyle(
      status: s,
      shapeClass: r.text('shape_class', allowed: const {'vertical', 'horizontal', 'square', 'portrait45', 'other'}),
      durationS: r.number('duration_s', 0, 86400),
    ),
  );

  final transitions = _dimension<TransitionsStyle>(
    j,
    'transitions',
    (r) => TransitionsStyle(status: DimensionStatus.notMeasured(r)),
    (s, r) {
      final rawRates = r.map('rates');
      final rawDurations = r.map('median_duration_s');
      final rates = <TransitionKind, double>{};
      double? hardCut;
      if (rawRates != null) {
        final rr = _Reader('transitions.rates', rawRates);
        for (final k in TransitionKind.values) {
          rates[k] = rr.number(k.key, 0, 1) ?? 0.0;
        }
        hardCut = rr.number('hard_cut', 0, 1) ?? 0.0;
      }
      final durations = <TransitionKind, double>{};
      if (rawDurations != null) {
        final dr = _Reader('transitions.median_duration_s', rawDurations);
        for (final k in TransitionKind.values) {
          if (!rawDurations.containsKey(k.key)) continue;
          final v = dr.number(k.key, 0, 60);
          if (v != null) durations[k] = v;
        }
      }
      return TransitionsStyle(status: s, rates: rates, hardCutRate: hardCut, medianDurationS: durations);
    },
  );

  final structure = _dimension<StructureStyle>(
    j,
    'structure',
    (r) => StructureStyle(status: DimensionStatus.notMeasured(r)),
    (s, r) => StructureStyle(status: s, hasHookLine: r.flag('has_hook_line')),
  );

  final notMatched = <NotMatchedItem>[];
  final rawNotMatched = j['not_matched'];
  if (rawNotMatched != null) {
    if (rawNotMatched is! List) throw _bad('not_matched', 'must be a list');
    for (var i = 0; i < rawNotMatched.length; i++) {
      final e = rawNotMatched[i];
      if (e is! Map) throw _bad('not_matched[$i]', 'must be an object');
      final r = _Reader('not_matched[$i]', e.cast<String, dynamic>());
      final kind = r.text('kind');
      final reason = r.text('reason');
      if (kind == null || kind.isEmpty) throw _bad('not_matched[$i].kind', 'must not be empty');
      if (reason == null) throw _bad('not_matched[$i].reason', 'must be text');
      notMatched.add(NotMatchedItem(kind: kind, reason: reason, count: r.integer('count', 0, 1000000) ?? 1));
    }
  }

  final notes = <String>[];
  final rawNotes = j['schema_notes'];
  if (rawNotes != null) {
    if (rawNotes is! List) throw _bad('schema_notes', 'must be a list');
    for (var i = 0; i < rawNotes.length; i++) {
      final n = rawNotes[i];
      if (n is! String) throw _bad('schema_notes[$i]', 'must be text');
      notes.add(n);
    }
  }
  if (version < kStyleSchemaVersion) {
    notes.add('Read from schema version ${version.toInt()}; newer values are not measured.');
  }

  return StyleProfile(
    name: name,
    analyzedAt: analyzedAt.toUtc(),
    pacing: pacing,
    zoomFraming: zoom,
    subtitleLook: subtitle,
    headline: headline,
    pictures: pictures,
    music: music,
    colourLook: colour,
    format: format,
    transitions: transitions,
    structure: structure,
    notMatched: notMatched,
    schemaNotes: notes,
  );
}

// ---------------------------------------------------------------------------
// Structure plan and applied style (stored in EditSettings.appliedStyle)
// ---------------------------------------------------------------------------

/// Whole Transcript_Lines removed to bring the edit closer to the reference's length.
/// Rendered as a switchable `cut.trim` suggestion.
@immutable
class LengthTrim {
  const LengthTrim({
    required this.id,
    required this.clipId,
    required this.lineIndices,
    required this.start,
    required this.end,
    this.on = true,
  });

  factory LengthTrim.fromJson(Map<String, dynamic> j) => LengthTrim(
    id: j['id'] as String? ?? '',
    clipId: j['clip_id'] as String? ?? '',
    lineIndices: [for (final i in (j['line_indices'] as List? ?? const [])) (i as num).toInt()],
    start: (j['start'] as num?)?.toDouble() ?? 0,
    end: (j['end'] as num?)?.toDouble() ?? 0,
    on: j['on'] as bool? ?? true,
  );

  final String id;
  final String clipId;
  final List<int> lineIndices;

  /// Source span in seconds.
  final double start;
  final double end;
  final bool on;

  LengthTrim copyWith({bool? on}) =>
      LengthTrim(id: id, clipId: clipId, lineIndices: lineIndices, start: start, end: end, on: on ?? this.on);

  Map<String, dynamic> toJson() => {
    'id': id,
    'clip_id': clipId,
    'line_indices': lineIndices,
    'start': start,
    'end': end,
    'on': on,
  };

  @override
  bool operator ==(Object other) => other is LengthTrim && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// A Framing_Change the style added: a switch between the wide and the close framing at a
/// Word_Boundary of a clip, with no time removed. Rendered as a switchable `zoom.step` suggestion.
@immutable
class FramingChange {
  const FramingChange({required this.id, required this.clipId, required this.timeS, this.on = true});

  factory FramingChange.fromJson(Map<String, dynamic> j) => FramingChange(
    id: j['id'] as String? ?? '',
    clipId: j['clip_id'] as String? ?? '',
    timeS: (j['time_s'] as num?)?.toDouble() ?? 0,
    on: j['on'] as bool? ?? true,
  );

  final String id;
  final String clipId;

  /// Source time in the clip, in seconds.
  final double timeS;
  final bool on;

  FramingChange copyWith({bool? on}) => FramingChange(id: id, clipId: clipId, timeS: timeS, on: on ?? this.on);

  Map<String, dynamic> toJson() => {'id': id, 'clip_id': clipId, 'time_s': timeS, 'on': on};

  @override
  bool operator ==(Object other) => other is FramingChange && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// One transition at a segment join or Framing_Change, centred on the boundary.
@immutable
class PlanTransition {
  const PlanTransition({
    required this.id,
    required this.boundaryId,
    required this.kind,
    required this.durationS,
    this.on = true,
  });

  factory PlanTransition.fromJson(Map<String, dynamic> j) => PlanTransition(
    id: j['id'] as String? ?? '',
    boundaryId: j['boundary_id'] as String? ?? '',
    kind: TransitionKind.fromKey(j['kind']) ?? TransitionKind.crossDissolve,
    durationS: (j['duration_s'] as num?)?.toDouble() ?? 0.3,
    on: j['on'] as bool? ?? true,
  );

  final String id;

  /// The segment join or Framing_Change this transition sits at.
  final String boundaryId;
  final TransitionKind kind;

  /// 0.1 to 0.6 s, already limited to the shorter adjoining shot.
  final double durationS;
  final bool on;

  PlanTransition copyWith({bool? on, TransitionKind? kind, double? durationS}) => PlanTransition(
    id: id,
    boundaryId: boundaryId,
    kind: kind ?? this.kind,
    durationS: durationS ?? this.durationS,
    on: on ?? this.on,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'boundary_id': boundaryId,
    'kind': kind.key,
    'duration_s': durationS,
    'on': on,
  };

  @override
  bool operator ==(Object other) => other is PlanTransition && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// Structure changes a style makes that settings fields alone cannot hold.
@immutable
class StructurePlan {
  const StructurePlan({
    this.hookMoveOn = false,
    this.hookLineId,
    this.trims = const [],
    this.transitions = const [],
    this.framingChanges = const [],
  });

  factory StructurePlan.fromJson(Map<String, dynamic> j) => StructurePlan(
    hookMoveOn: j['hook_move_on'] as bool? ?? false,
    hookLineId: j['hook_line_id'] as String?,
    trims: [for (final t in (j['trims'] as List? ?? const [])) LengthTrim.fromJson((t as Map).cast())],
    transitions: [for (final t in (j['transitions'] as List? ?? const [])) PlanTransition.fromJson((t as Map).cast())],
    framingChanges: [
      for (final f in (j['framing_changes'] as List? ?? const [])) FramingChange.fromJson((f as Map).cast()),
    ],
  );

  static const empty = StructurePlan();

  final bool hookMoveOn;

  /// The Hook_Line moved to the front, when [hookMoveOn]: `line_<number>`, the number being the
  /// line's place among the project's Transcript_Lines (first line = 1).
  final String? hookLineId;
  final List<LengthTrim> trims;
  final List<PlanTransition> transitions;

  /// Framing_Changes added to meet the reference's shot length.
  final List<FramingChange> framingChanges;

  StructurePlan copyWith({
    bool? hookMoveOn,
    String? hookLineId,
    List<LengthTrim>? trims,
    List<PlanTransition>? transitions,
    List<FramingChange>? framingChanges,
  }) => StructurePlan(
    hookMoveOn: hookMoveOn ?? this.hookMoveOn,
    hookLineId: hookLineId ?? this.hookLineId,
    trims: trims ?? this.trims,
    transitions: transitions ?? this.transitions,
    framingChanges: framingChanges ?? this.framingChanges,
  );

  Map<String, dynamic> toJson() => {
    'hook_move_on': hookMoveOn,
    'hook_line_id': hookLineId,
    'trims': [for (final t in trims) t.toJson()],
    'transitions': [for (final t in transitions) t.toJson()],
    // Written only when there are some, so a style from before Framing_Changes reads and writes the same.
    if (framingChanges.isNotEmpty) 'framing_changes': [for (final f in framingChanges) f.toJson()],
  };

  @override
  bool operator ==(Object other) => other is StructurePlan && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// The record of an applied style, kept in the edit settings so it survives undo, redo
/// and saving. [preStyleSettings] is the `EditSettings.toJson()` snapshot from just before
/// the style was applied.
///
/// What the user chose for the transitions by hand: the share of each kind, a kind per transition
/// and one duration. A re-apply and a dimension switch plan the transitions again and then apply
/// these, so they are kept rather than reset to the reference's values. Empty = nothing chosen.
@immutable
class UserTransitions {
  const UserTransitions({this.mix, this.kinds = const {}, this.durationS});

  factory UserTransitions.fromJson(Map<String, dynamic> j) {
    final rawMix = j['mix'] as Map?;
    final rawKinds = j['kinds'] as Map?;
    return UserTransitions(
      mix:
          rawMix == null
              ? null
              : {
                for (final k in TransitionKind.values)
                  if (rawMix[k.key] is num) k: (rawMix[k.key] as num).toDouble(),
              },
      kinds: {
        for (final e in (rawKinds ?? const {}).entries)
          if (TransitionKind.fromKey(e.value) case final k?) e.key as String: k,
      },
      durationS: (j['duration_s'] as num?)?.toDouble(),
    );
  }

  static const empty = UserTransitions();

  /// Share of each kind over the eligible boundaries (0 to 1, summing to at most 1; the rest is
  /// hard cuts). Null when the user did not set a mix.
  final Map<TransitionKind, double>? mix;

  /// The kind the user picked for a transition, by transition id.
  final Map<String, TransitionKind> kinds;

  /// The one duration the user set for every transition, in seconds.
  final double? durationS;

  bool get isEmpty => mix == null && kinds.isEmpty && durationS == null;

  UserTransitions copyWith({
    Map<TransitionKind, double>? mix,
    Map<String, TransitionKind>? kinds,
    double? durationS,
    bool clearKinds = false,
  }) => UserTransitions(
    mix: mix ?? this.mix,
    kinds: clearKinds ? const {} : (kinds ?? this.kinds),
    durationS: durationS ?? this.durationS,
  );

  Map<String, dynamic> toJson() => {
    if (mix != null) 'mix': {for (final k in TransitionKind.values) k.key: mix![k] ?? 0.0},
    if (kinds.isNotEmpty) 'kinds': {for (final e in kinds.entries) e.key: e.value.key},
    if (durationS != null) 'duration_s': durationS,
  };
}

/// Beyond the settings fields, the style stores here what has no `EditSettings` field of its own:
/// the structure plan (trims, Framing_Changes, transitions and the Hook_Line move; the derived
/// `cut.trim` and `zoom.step` items are rebuilt from it, so dropping the style drops them), the
/// Hook_Caption duration, the picture on-screen time, the colour adjustment and the project's
/// output preset before and after the style.
@immutable
class AppliedStyle {
  const AppliedStyle({
    required this.profileName,
    required this.onDimensions,
    required this.preStyleSettings,
    this.structure = StructurePlan.empty,
    this.colourWarmth = 0,
    this.colourContrast = 0,
    this.colourSaturation = 0,
    this.appliedSettings = const {},
    this.prePreset,
    this.appliedPreset,
    this.hookDurationS,
    this.pictureOnScreenS,
    this.profileJson,
    this.userTransitions = UserTransitions.empty,
  });

  factory AppliedStyle.fromJson(Map<String, dynamic> j) => AppliedStyle(
    profileName: j['profile_name'] as String? ?? '',
    onDimensions: {for (final d in (j['on_dimensions'] as List? ?? const [])) d as String},
    preStyleSettings: ((j['pre_style_settings'] as Map?) ?? const {}).cast<String, dynamic>(),
    structure: StructurePlan.fromJson(((j['structure'] as Map?) ?? const {}).cast<String, dynamic>()),
    colourWarmth: (j['colour_warmth'] as num?)?.toDouble() ?? 0,
    colourContrast: (j['colour_contrast'] as num?)?.toDouble() ?? 0,
    colourSaturation: (j['colour_saturation'] as num?)?.toDouble() ?? 0,
    appliedSettings: ((j['applied_settings'] as Map?) ?? const {}).cast<String, dynamic>(),
    prePreset: j['pre_preset'] as String?,
    appliedPreset: j['applied_preset'] as String?,
    hookDurationS: (j['hook_duration_s'] as num?)?.toDouble(),
    pictureOnScreenS: (j['picture_on_screen_s'] as num?)?.toDouble(),
    profileJson: j['profile_json'] as String?,
    userTransitions:
        j['user_transitions'] is Map
            ? UserTransitions.fromJson((j['user_transitions'] as Map).cast<String, dynamic>())
            : UserTransitions.empty,
  );

  final String profileName;

  /// Keys of the dimensions that are switched on (see [kStyleDimensionKeys]).
  final Set<String> onDimensions;
  final Map<String, dynamic> preStyleSettings;
  final StructurePlan structure;

  /// The full colour change the style asks for: warmth (+-0.10), contrast and saturation as
  /// fractions (+-0.25, +-0.30). EditSettings.colourAdjustStrength scales it. 0 = no change.
  final double colourWarmth;
  final double colourContrast;
  final double colourSaturation;

  /// The `EditSettings.toJson()` of the edit exactly as the style left it (without
  /// `applied_style`). "Remove style" and the dimension switches compare the current settings with
  /// it to tell what the user changed since. Empty on a record that has none.
  final Map<String, dynamic> appliedSettings;

  /// The project's output preset before the style and as the style left it, null when unknown.
  /// The preset is project-level, so the caller restores it through the project's preset setter.
  final String? prePreset;
  final String? appliedPreset;

  /// How long the Hook_Caption stays up from the start of the edit (1.5 to 6 s), null when the
  /// style does not set it.
  final double? hookDurationS;

  /// A picture's time on screen (2.5 to 3.5 s full screen, 3 to 5 s card), null when the style
  /// does not set it.
  final double? pictureOnScreenS;

  /// The style profile this record comes from, as `StyleProfilePrinter.print` text. It lets a
  /// reopened project show the summary and re-derive the style without the reference video. Null
  /// on a record made before it was stored.
  final String? profileJson;

  /// The transition mix, kinds and duration the user chose by hand (see [UserTransitions]).
  final UserTransitions userTransitions;

  AppliedStyle copyWith({
    String? profileName,
    Set<String>? onDimensions,
    Map<String, dynamic>? preStyleSettings,
    StructurePlan? structure,
    double? colourWarmth,
    double? colourContrast,
    double? colourSaturation,
    Map<String, dynamic>? appliedSettings,
    String? prePreset,
    String? appliedPreset,
    double? hookDurationS,
    double? pictureOnScreenS,
    String? profileJson,
    UserTransitions? userTransitions,
    bool clearHookDuration = false,
    bool clearPictureOnScreen = false,
  }) => AppliedStyle(
    profileName: profileName ?? this.profileName,
    onDimensions: onDimensions ?? this.onDimensions,
    preStyleSettings: preStyleSettings ?? this.preStyleSettings,
    structure: structure ?? this.structure,
    colourWarmth: colourWarmth ?? this.colourWarmth,
    colourContrast: colourContrast ?? this.colourContrast,
    colourSaturation: colourSaturation ?? this.colourSaturation,
    appliedSettings: appliedSettings ?? this.appliedSettings,
    prePreset: prePreset ?? this.prePreset,
    appliedPreset: appliedPreset ?? this.appliedPreset,
    hookDurationS: clearHookDuration ? null : (hookDurationS ?? this.hookDurationS),
    pictureOnScreenS: clearPictureOnScreen ? null : (pictureOnScreenS ?? this.pictureOnScreenS),
    profileJson: profileJson ?? this.profileJson,
    userTransitions: userTransitions ?? this.userTransitions,
  );

  Map<String, dynamic> toJson() => {
    'profile_name': profileName,
    'on_dimensions': (onDimensions.toList()..sort()),
    'pre_style_settings': preStyleSettings,
    'structure': structure.toJson(),
    if (colourWarmth != 0) 'colour_warmth': colourWarmth,
    if (colourContrast != 0) 'colour_contrast': colourContrast,
    if (colourSaturation != 0) 'colour_saturation': colourSaturation,
    if (appliedSettings.isNotEmpty) 'applied_settings': appliedSettings,
    if (prePreset != null) 'pre_preset': prePreset,
    if (appliedPreset != null) 'applied_preset': appliedPreset,
    if (hookDurationS != null) 'hook_duration_s': hookDurationS,
    if (pictureOnScreenS != null) 'picture_on_screen_s': pictureOnScreenS,
    if (profileJson != null) 'profile_json': profileJson,
    if (!userTransitions.isEmpty) 'user_transitions': userTransitions.toJson(),
  };

  @override
  bool operator ==(Object other) => other is AppliedStyle && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}
