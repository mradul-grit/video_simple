import 'package:flutter/foundation.dart';

import '../style/style_profile.dart';
import 'user_media.dart';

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

/// On-phone picture enhancement (cleaner and sharper), live in the preview and the export.
enum EnhanceLevel {
  off('Off'),
  natural('Natural'),
  strong('Strong');

  const EnhanceLevel(this.label);
  final String label;
}

/// Export size. [auto] keeps the format's own size (1080x1920, or the clip's size for "Video");
/// the others set the short side.
enum OutputQuality {
  auto('Standard', 0),
  p1080('1080p', 1080),
  p1440('2K', 1440),
  p2160('4K', 2160);

  const OutputQuality(this.label, this.shortSide);
  final String label;
  final int shortSide;
}

/// Subtitle styles. The first four keep their names, so saved projects load unchanged; the
/// default stays [highlight]. How each looks: presetLook() in subtitle_look.dart.
enum SubtitleStyle {
  boldWhite('Bold white', 'White, no highlight'),
  highlight('Yellow highlight', 'The spoken word turns yellow'),
  boxed('Boxed', 'White on a dark box'),
  minimal('Minimal', 'Light and quiet'),
  hormozi('Hormozi', 'Heavy caps, 3 words, green pop'),
  minimalClean('Minimal Clean', 'Small text on a soft bar'),
  karaoke('Karaoke Word-by-Word', 'Fills in as you speak'),
  mrBeast('MrBeast', 'Big outlined caps, 2 words'),
  cinematic('Cinematic', 'Thin spaced caps'),
  kinetic('Kinetic Typography', 'One big word at a time'),
  keywordHighlight('Keyword Highlight', 'Key words stay coloured'),
  bubbleBox('Bubble Box', 'Dark text in a white bubble'),
  typewriter('Typewriter', 'Letters type out'),
  speakerBased('Speaker-Based', 'A colour and name per speaker'),
  bounce('Bounce Captions', 'Words bounce in'),
  emoji('Emoji-Enhanced', 'An emoji for key words'),
  gradient('Gradient', 'Warm colour fade'),
  threeD('3D Captions', 'Extruded 3D letters'),
  bilingual('Bilingual', 'A translated second line');

  const SubtitleStyle(this.label, this.hint);
  final String label;

  /// One line saying how it looks, shown under the name in the picker.
  final String hint;
}

/// The picture chosen for one image moment. No [candidateId] and no [ownPath] means the first
/// free picture found for it.
@immutable
class ImagePick {
  const ImagePick({this.candidateId, this.ownPath, this.layout = ImageLayout.full, this.x, this.y, this.scale});

  factory ImagePick.fromJson(Map<String, dynamic> j) => ImagePick(
    candidateId: j['candidate'] as String?,
    ownPath: j['own'] as String?,
    layout: ImageLayout.values.firstWhere((l) => l.name == j['layout'], orElse: () => ImageLayout.full),
    x: (j['x'] as num?)?.toDouble(),
    y: (j['y'] as num?)?.toDouble(),
    scale: (j['scale'] as num?)?.toDouble(),
  );

  final String? candidateId;

  /// A photo from the user's gallery, copied into the project.
  final String? ownPath;
  final ImageLayout layout;

  /// Where the user placed the picture: its centre as fractions of the frame, and its size
  /// (1 = as laid out). Null = the layout's default.
  final double? x;
  final double? y;
  final double? scale;

  bool get moved => x != null || y != null || scale != null;
  double get centreX => x ?? 0.5;
  double get centreY => y ?? layout.defaultY;
  double get size => scale ?? 1;

  /// Another layout starts from that layout's own position.
  ImagePick copyWith({ImageLayout? layout}) =>
      layout == null || layout == this.layout
          ? this
          : ImagePick(candidateId: candidateId, ownPath: ownPath, layout: layout);

  ImagePick placed({required double x, required double y, required double scale}) =>
      ImagePick(candidateId: candidateId, ownPath: ownPath, layout: layout, x: x, y: y, scale: scale);

  ImagePick resetPlacement() => ImagePick(candidateId: candidateId, ownPath: ownPath, layout: layout);

  Map<String, dynamic> toJson() => {
    'candidate': candidateId,
    'own': ownPath,
    'layout': layout.name,
    if (x != null) 'x': x,
    if (y != null) 'y': y,
    if (scale != null) 'scale': scale,
  };

  @override
  String toString() => 'ImagePick($candidateId, $ownPath, ${layout.name}, $x, $y, $scale)';
}

enum ImageLayout {
  full('Full screen', maxS: 3.5, minS: 2.5, defaultY: 0.5, minScale: 1, maxScale: 3),
  card('Card', maxS: 5, minS: 3, defaultY: 0.36, minScale: 0.35, maxScale: 1.8);

  const ImageLayout(
    this.label, {
    required this.maxS,
    required this.minS,
    required this.defaultY,
    required this.minScale,
    required this.maxScale,
  });
  final String label;

  /// Default centre height: the middle for full screen; a card sits below the captions.
  final double defaultY;

  /// Pinch limits. Full screen never shrinks below the frame, so it never shows edges.
  final double minScale;
  final double maxScale;

  /// How long the picture stays up: the spoken line, within these bounds.
  final double maxS;
  final double minS;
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
    this.subtitleX = 0.5,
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
    this.imagePicks = const {},
    this.dubLanguage,
    this.voiceVolume = 1.0,
    this.userMedia = const [],
    this.enhance = EnhanceLevel.off,
    this.outputQuality = OutputQuality.auto,
    this.aiEnhance = true,
    this.subtitleTextColor,
    this.subtitleHighlightColor,
    this.subtitleBoxColor,
    this.subtitleSpeakers = const {},
    this.subtitleSecondLanguage,
    this.subtitleWordsPerChunk = 3,
    this.subtitleUppercase = false,
    this.punchInStrength = 1.12,
    this.musicDuckDepthDb = 18,
    this.colourAdjustStrength = 0,
    this.transitionsOn = false,
    this.appliedStyle,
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
      subtitleX: (j['subtitle_x'] as num?)?.toDouble() ?? d.subtitleX,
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
      dubLanguage: j['dub_language'] as String?,
      voiceVolume: (j['voice_volume'] as num?)?.toDouble() ?? d.voiceVolume,
      userMedia: [for (final m in (j['user_media'] as List? ?? const [])) UserMedia.fromJson((m as Map).cast())],
      enhance: pick(EnhanceLevel.values, j['enhance'], d.enhance),
      outputQuality: pick(OutputQuality.values, j['output_quality'], d.outputQuality),
      aiEnhance: j['ai_enhance'] as bool? ?? d.aiEnhance,
      subtitleTextColor: (j['subtitle_text_color'] as num?)?.toInt(),
      subtitleHighlightColor: (j['subtitle_highlight_color'] as num?)?.toInt(),
      subtitleBoxColor: (j['subtitle_box_color'] as num?)?.toInt(),
      subtitleSpeakers: ((j['subtitle_speakers'] as Map?) ?? const {}).map(
        (k, v) => MapEntry(k as String, v as String),
      ),
      subtitleSecondLanguage: j['subtitle_second_language'] as String?,
      subtitleWordsPerChunk: (j['subtitle_words_per_chunk'] as num?)?.toInt() ?? d.subtitleWordsPerChunk,
      subtitleUppercase: j['subtitle_uppercase'] as bool? ?? d.subtitleUppercase,
      punchInStrength: (j['punch_in_strength'] as num?)?.toDouble() ?? d.punchInStrength,
      musicDuckDepthDb: (j['music_duck_depth_db'] as num?)?.toDouble() ?? d.musicDuckDepthDb,
      colourAdjustStrength: (j['colour_adjust_strength'] as num?)?.toDouble() ?? d.colourAdjustStrength,
      transitionsOn: j['transitions_on'] as bool? ?? d.transitionsOn,
      appliedStyle: j['applied_style'] is Map ? AppliedStyle.fromJson((j['applied_style'] as Map).cast()) : null,
      imagePicks: ((j['image_picks'] as Map?) ?? const {}).map(
        (k, v) => MapEntry(k as String, ImagePick.fromJson((v as Map).cast())),
      ),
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

  /// Horizontal centre of the subtitle block, as a fraction of the frame width.
  final double subtitleX;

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

  /// Picture and layout per image moment (moment id -> pick).
  final Map<String, ImagePick> imagePicks;

  /// The language the video is dubbed into with the user's AI voice; null = original speech.
  final String? dubLanguage;

  /// Volume of the speech and the video's own sound: 0 = silent, 1 = as recorded, up to 2.
  final double voiceVolume;

  /// Pictures, GIFs and videos the user added over the edit.
  final List<UserMedia> userMedia;

  /// On-phone enhancement of the clips' pictures.
  final EnhanceLevel enhance;

  /// Export size (capped by what the phone's encoder can do).
  final OutputQuality outputQuality;

  /// Use the AI-sharpened pictures of clips that have one (false shows the originals).
  final bool aiEnhance;

  /// The user's subtitle colours (ARGB); null = the style's own colour.
  final int? subtitleTextColor;
  final int? subtitleHighlightColor;

  /// Outline, box or 3D colour, whichever the style has.
  final int? subtitleBoxColor;

  /// Speaker name per clip id, for the Speaker-Based style.
  final Map<String, String> subtitleSpeakers;

  /// Language code of the translated second line (Bilingual style); null = not chosen.
  final String? subtitleSecondLanguage;

  /// Words shown at once in a subtitle chunk.
  final int subtitleWordsPerChunk;

  /// Show Latin letters in capitals.
  final bool subtitleUppercase;

  /// Zoom factor of an auto punch-in (1.12 = today's look).
  final double punchInStrength;

  /// How far the music drops under speech, in dB.
  final double musicDuckDepthDb;

  /// 0 = no colour adjustment; 1 = the full adjustment of the applied style.
  final double colourAdjustStrength;

  /// Draw transitions at the planned boundaries; false = hard cuts.
  final bool transitionsOn;

  /// The matched reference style and the settings from before it, null when none.
  final AppliedStyle? appliedStyle;

  /// [language] null switches back to the original speech.
  EditSettings withDub(String? language) => EditSettings.fromJson({...toJson(), 'dub_language': language});

  /// Sets or clears (null) the subtitle colours; [reset] clears all three.
  EditSettings withSubtitleColors({int? text, int? highlight, int? box, bool reset = false}) => EditSettings.fromJson({
    ...toJson(),
    'subtitle_text_color': reset ? null : (text ?? subtitleTextColor),
    'subtitle_highlight_color': reset ? null : (highlight ?? subtitleHighlightColor),
    'subtitle_box_color': reset ? null : (box ?? subtitleBoxColor),
  });

  /// [language] null removes the second line.
  EditSettings withSecondLanguage(String? language) =>
      EditSettings.fromJson({...toJson(), 'subtitle_second_language': language});

  EditSettings copyWith({
    bool? cuts,
    bool? cutSilence,
    bool? cutFillers,
    bool? cutRetakes,
    bool? cutOfftopic,
    Pace? pace,
    bool? subtitles,
    SubtitleStyle? subtitleStyle,
    double? subtitleX,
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
    Map<String, ImagePick>? imagePicks,
    double? voiceVolume,
    List<UserMedia>? userMedia,
    EnhanceLevel? enhance,
    OutputQuality? outputQuality,
    bool? aiEnhance,
    Map<String, String>? subtitleSpeakers,
    int? subtitleWordsPerChunk,
    bool? subtitleUppercase,
    int? subtitleTextColor,
    int? subtitleHighlightColor,
    int? subtitleBoxColor,
    bool clearSubtitleColors = false,
    double? punchInStrength,
    double? musicDuckDepthDb,
    double? colourAdjustStrength,
    bool? transitionsOn,
    AppliedStyle? appliedStyle,
    bool clearAppliedStyle = false,
  }) => EditSettings(
    subtitleWordsPerChunk: subtitleWordsPerChunk ?? this.subtitleWordsPerChunk,
    subtitleUppercase: subtitleUppercase ?? this.subtitleUppercase,
    punchInStrength: punchInStrength ?? this.punchInStrength,
    musicDuckDepthDb: musicDuckDepthDb ?? this.musicDuckDepthDb,
    colourAdjustStrength: colourAdjustStrength ?? this.colourAdjustStrength,
    transitionsOn: transitionsOn ?? this.transitionsOn,
    appliedStyle: clearAppliedStyle ? null : (appliedStyle ?? this.appliedStyle),
    enhance: enhance ?? this.enhance,
    outputQuality: outputQuality ?? this.outputQuality,
    aiEnhance: aiEnhance ?? this.aiEnhance,
    subtitleTextColor: clearSubtitleColors ? null : (subtitleTextColor ?? this.subtitleTextColor),
    subtitleHighlightColor: clearSubtitleColors ? null : (subtitleHighlightColor ?? this.subtitleHighlightColor),
    subtitleBoxColor: clearSubtitleColors ? null : (subtitleBoxColor ?? this.subtitleBoxColor),
    subtitleSpeakers: subtitleSpeakers ?? this.subtitleSpeakers,
    subtitleSecondLanguage: subtitleSecondLanguage,
    dubLanguage: dubLanguage,
    voiceVolume: voiceVolume ?? this.voiceVolume,
    userMedia: userMedia ?? this.userMedia,
    cuts: cuts ?? this.cuts,
    cutSilence: cutSilence ?? this.cutSilence,
    cutFillers: cutFillers ?? this.cutFillers,
    cutRetakes: cutRetakes ?? this.cutRetakes,
    cutOfftopic: cutOfftopic ?? this.cutOfftopic,
    pace: pace ?? this.pace,
    subtitles: subtitles ?? this.subtitles,
    subtitleStyle: subtitleStyle ?? this.subtitleStyle,
    subtitleX: subtitleX ?? this.subtitleX,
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
    imagePicks: imagePicks ?? this.imagePicks,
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
    'subtitle_x': subtitleX,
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
    'image_picks': {for (final e in imagePicks.entries) e.key: e.value.toJson()},
    'dub_language': dubLanguage,
    'voice_volume': voiceVolume,
    'user_media': [for (final m in userMedia) m.toJson()],
    'enhance': enhance.name,
    'output_quality': outputQuality.name,
    'ai_enhance': aiEnhance,
    'subtitle_text_color': subtitleTextColor,
    'subtitle_highlight_color': subtitleHighlightColor,
    'subtitle_box_color': subtitleBoxColor,
    'subtitle_speakers': subtitleSpeakers,
    'subtitle_second_language': subtitleSecondLanguage,
    'subtitle_words_per_chunk': subtitleWordsPerChunk,
    'subtitle_uppercase': subtitleUppercase,
    'punch_in_strength': punchInStrength,
    'music_duck_depth_db': musicDuckDepthDb,
    'colour_adjust_strength': colourAdjustStrength,
    'transitions_on': transitionsOn,
    'applied_style': appliedStyle?.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is EditSettings &&
      mapEquals(toJson().map((k, v) => MapEntry(k, '$v')), other.toJson().map((k, v) => MapEntry(k, '$v')));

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

  /// Overwrites the newest entry (a continuing slider drag).
  void replaceCurrent(EditSettings s) {
    if (_index == 0) return push(s);
    _items[_index] = s;
  }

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
