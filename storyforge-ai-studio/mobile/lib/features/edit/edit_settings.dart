import 'package:flutter/foundation.dart';

/// How much silence is kept around speech.
enum Pace {
  natural('Natural', keepS: 0.35, minPauseS: 0.7, minConfidence: 0.8),
  tight('Tight', keepS: 0.20, minPauseS: 0.45, minConfidence: 0.8),
  veryTight('Very tight', keepS: 0.10, minPauseS: 0.3, minConfidence: 0.0);

  const Pace(this.label, {required this.keepS, required this.minPauseS, required this.minConfidence});

  final String label;

  /// Silence left in place where a pause is cut (split before and after).
  final double keepS;

  /// Pauses shorter than this stay.
  final double minPauseS;

  /// Pauses with sound in them (confidence 0.5) are only cut at Very tight.
  final double minConfidence;
}

enum VoiceMode {
  off('Original'),
  clean('Clean'),
  studio('Studio');

  const VoiceMode(this.label);
  final String label;
}

enum LightPreset {
  off('Off'),
  auto('Auto'),
  ring('Ring light'),
  softLeft('Soft light'),
  softRight('Soft light (right)');

  const LightPreset(this.label);
  final String label;

  String get planName => switch (this) {
    off => 'off',
    auto => 'auto',
    ring => 'ring',
    softLeft => 'soft_left',
    softRight => 'soft_right',
  };
}

enum SubtitleStyle {
  boldWhite('Bold white'),
  highlight('Yellow highlight'),
  boxed('Boxed'),
  minimal('Minimal');

  const SubtitleStyle(this.label);
  final String label;
}

/// Everything the user chose for one project. Immutable: every change makes a new value,
/// which is what undo/redo stores.
@immutable
class EditSettings {
  const EditSettings({
    this.cuts = true,
    this.cutSilence = true,
    this.cutFillers = true,
    this.cutRetakes = false,
    this.cutOfftopic = false,
    this.pace = Pace.natural,
    this.subtitles = true,
    this.subtitleStyle = SubtitleStyle.highlight,
    this.subtitleY = 0.72,
    this.subtitleScale = 1.0,
    this.captions = false,
    this.images = false,
    this.music = false,
    this.musicTrack,
    this.musicVolume = 0.25,
    this.voice = VoiceMode.clean,
    this.light = LightPreset.auto,
    this.lightStrength = 0.6,
    this.autoZoom = true,
    this.reframe = true,
    this.overrides = const {},
    this.subtitleEdits = const {},
  });

  factory EditSettings.fromJson(Map<String, dynamic> j) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) =>
        values.firstWhere((v) => v.name == name, orElse: () => fallback);
    const d = EditSettings();
    return EditSettings(
      cuts: j['cuts'] as bool? ?? d.cuts,
      cutSilence: j['cut_silence'] as bool? ?? d.cutSilence,
      cutFillers: j['cut_fillers'] as bool? ?? d.cutFillers,
      cutRetakes: j['cut_retakes'] as bool? ?? d.cutRetakes,
      cutOfftopic: j['cut_offtopic'] as bool? ?? d.cutOfftopic,
      pace: pick(Pace.values, j['pace'], d.pace),
      subtitles: j['subtitles'] as bool? ?? d.subtitles,
      subtitleStyle: pick(SubtitleStyle.values, j['subtitle_style'], d.subtitleStyle),
      subtitleY: (j['subtitle_y'] as num?)?.toDouble() ?? d.subtitleY,
      subtitleScale: (j['subtitle_scale'] as num?)?.toDouble() ?? d.subtitleScale,
      captions: j['captions'] as bool? ?? d.captions,
      images: j['images'] as bool? ?? d.images,
      music: j['music'] as bool? ?? d.music,
      musicTrack: j['music_track'] as String?,
      musicVolume: (j['music_volume'] as num?)?.toDouble() ?? d.musicVolume,
      voice: pick(VoiceMode.values, j['voice'], d.voice),
      light: pick(LightPreset.values, j['light'], d.light),
      lightStrength: (j['light_strength'] as num?)?.toDouble() ?? d.lightStrength,
      autoZoom: j['auto_zoom'] as bool? ?? d.autoZoom,
      reframe: j['reframe'] as bool? ?? d.reframe,
      overrides: ((j['overrides'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, v as bool)),
      subtitleEdits: ((j['subtitle_edits'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, v as String)),
    );
  }

  final bool cuts;
  final bool cutSilence;
  final bool cutFillers;

  /// AI suggestions: repeated takes and off-topic asides. Off until the user turns them on.
  final bool cutRetakes;
  final bool cutOfftopic;
  final Pace pace;
  final bool subtitles;
  final SubtitleStyle subtitleStyle;

  /// Vertical centre of the subtitle block, as a fraction of the frame height.
  final double subtitleY;
  final double subtitleScale;
  final bool captions;
  final bool images;
  final bool music;
  final String? musicTrack;
  final double musicVolume;
  final VoiceMode voice;
  final LightPreset light;
  final double lightStrength;
  final bool autoZoom;
  final bool reframe;

  /// Per-item switches that override the category (suggestion id -> on/off).
  final Map<String, bool> overrides;

  /// User corrections of subtitle chunks (chunk id -> text).
  final Map<String, String> subtitleEdits;

  EditSettings copyWith({
    bool? cuts,
    bool? cutSilence,
    bool? cutFillers,
    bool? cutRetakes,
    bool? cutOfftopic,
    Pace? pace,
    bool? subtitles,
    SubtitleStyle? subtitleStyle,
    double? subtitleY,
    double? subtitleScale,
    bool? captions,
    bool? images,
    bool? music,
    String? musicTrack,
    double? musicVolume,
    VoiceMode? voice,
    LightPreset? light,
    double? lightStrength,
    bool? autoZoom,
    bool? reframe,
    Map<String, bool>? overrides,
    Map<String, String>? subtitleEdits,
  }) => EditSettings(
    cuts: cuts ?? this.cuts,
    cutSilence: cutSilence ?? this.cutSilence,
    cutFillers: cutFillers ?? this.cutFillers,
    cutRetakes: cutRetakes ?? this.cutRetakes,
    cutOfftopic: cutOfftopic ?? this.cutOfftopic,
    pace: pace ?? this.pace,
    subtitles: subtitles ?? this.subtitles,
    subtitleStyle: subtitleStyle ?? this.subtitleStyle,
    subtitleY: subtitleY ?? this.subtitleY,
    subtitleScale: subtitleScale ?? this.subtitleScale,
    captions: captions ?? this.captions,
    images: images ?? this.images,
    music: music ?? this.music,
    musicTrack: musicTrack ?? this.musicTrack,
    musicVolume: musicVolume ?? this.musicVolume,
    voice: voice ?? this.voice,
    light: light ?? this.light,
    lightStrength: lightStrength ?? this.lightStrength,
    autoZoom: autoZoom ?? this.autoZoom,
    reframe: reframe ?? this.reframe,
    overrides: overrides ?? this.overrides,
    subtitleEdits: subtitleEdits ?? this.subtitleEdits,
  );

  /// Flip one item: back to "follow the category" if it already differed.
  EditSettings toggleItem(String id, {required bool currentlyOn, required bool categoryOn}) {
    final next = {...overrides};
    final want = !currentlyOn;
    if (want == categoryOn) {
      next.remove(id);
    } else {
      next[id] = want;
    }
    return copyWith(overrides: next);
  }

  Map<String, dynamic> toJson() => {
    'cuts': cuts,
    'cut_silence': cutSilence,
    'cut_fillers': cutFillers,
    'cut_retakes': cutRetakes,
    'cut_offtopic': cutOfftopic,
    'pace': pace.name,
    'subtitles': subtitles,
    'subtitle_style': subtitleStyle.name,
    'subtitle_y': subtitleY,
    'subtitle_scale': subtitleScale,
    'captions': captions,
    'images': images,
    'music': music,
    'music_track': musicTrack,
    'music_volume': musicVolume,
    'voice': voice.name,
    'light': light.name,
    'light_strength': lightStrength,
    'auto_zoom': autoZoom,
    'reframe': reframe,
    'overrides': overrides,
    'subtitle_edits': subtitleEdits,
  };

  @override
  bool operator ==(Object other) => other is EditSettings && mapEquals(toJson().map((k, v) => MapEntry(k, '$v')), other.toJson().map((k, v) => MapEntry(k, '$v')));

  @override
  int get hashCode => Object.hashAll(toJson().values.map((v) => '$v'));
}

/// Bounded undo/redo over settings snapshots.
class SettingsHistory {
  SettingsHistory(EditSettings initial) : _items = [initial];

  static const max = 100;
  final List<EditSettings> _items;
  int _index = 0;

  EditSettings get current => _items[_index];
  bool get canUndo => _index > 0;
  bool get canRedo => _index < _items.length - 1;

  void push(EditSettings s) {
    if (s == current) return;
    _items.removeRange(_index + 1, _items.length);
    _items.add(s);
    if (_items.length > max) _items.removeAt(0);
    _index = _items.length - 1;
  }

  EditSettings undo() => _items[canUndo ? --_index : _index];
  EditSettings redo() => _items[canRedo ? ++_index : _index];
}
