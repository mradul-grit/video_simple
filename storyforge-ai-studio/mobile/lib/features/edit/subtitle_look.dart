import 'edit_settings.dart';

/// Fonts bundled in the media_engine package (free licences, see packages/media_engine/fonts).
enum SubtitleFont {
  system(null),
  montserratBlack('SfMontserratBlack'),
  luckiestGuy('SfLuckiestGuy'),
  bebasNeue('SfBebasNeue'),
  courierPrime('SfCourierPrime');

  const SubtitleFont(this.family);

  /// Flutter font family in package `media_engine`; null = the system font (covers Devanagari).
  final String? family;
}

/// Which words get the highlight colour.
enum SubtitleHighlight {
  none,

  /// The word being spoken.
  spoken,

  /// Every word spoken so far in the line (karaoke fill).
  karaoke,

  /// Important words, all the time (picked on the phone, see subtitle_extras.dart).
  keywords,
}

/// How words move.
enum SubtitleEffect {
  none,

  /// The spoken word is drawn a little bigger.
  pop,

  /// Words appear as they are spoken, with a short overshoot.
  bounce,

  /// Letters appear as they are spoken.
  typewriter,
}

/// What sits behind the text.
enum SubtitleBox { none, block, bubble }

/// Everything needed to draw a subtitle. Both renderers (the Flutter preview in
/// subtitle_overlay.dart and SubtitleOverlay.kt in the export) draw from these values, so the
/// preview and the video match. Sizes are fractions of the font size; colours are ARGB.
class SubtitleLook {
  const SubtitleLook({
    this.font = SubtitleFont.system,
    this.weight = 800,
    this.uppercase = false,
    this.sizeScale = 1.0,
    this.letterSpacing = 0,
    this.text = 0xFFFFFFFF,
    this.highlight = 0xFFFFD43B,
    this.highlightMode = SubtitleHighlight.spoken,
    this.outline,
    this.outlineWidth = 0.0,
    this.shadow = true,
    this.box = SubtitleBox.none,
    this.boxColor = 0xB8000000,
    this.gradientEnd,
    this.depth = 0,
    this.depthColor = 0xFF1A1A1A,
    this.effect = SubtitleEffect.none,
    this.window = 0,
    this.emoji = false,
    this.speaker = false,
    this.bilingual = false,
    this.secondColor = 0xFFFFD43B,
    this.latinOnlyCaps = false,
  });

  final SubtitleFont font;

  /// Weight of the system font (bundled fonts have one weight).
  final int weight;
  final bool uppercase;

  /// Capitals apply to Latin letters only (set when an applied style decides the capitals).
  final bool latinOnlyCaps;

  /// Size relative to the normal subtitle size.
  final double sizeScale;

  /// Extra space between letters, as a fraction of the font size.
  final double letterSpacing;
  final int text;
  final int highlight;
  final SubtitleHighlight highlightMode;

  /// Outline colour (null = no outline) and its width as a fraction of the font size.
  final int? outline;
  final double outlineWidth;
  final bool shadow;
  final SubtitleBox box;
  final int boxColor;

  /// Text colour fades from [text] at the top to this at the bottom (null = flat colour).
  final int? gradientEnd;

  /// Layers of extruded copies for a 3D look (0 = flat).
  final int depth;
  final int depthColor;
  final SubtitleEffect effect;

  /// Words shown at once around the spoken word (0 = the whole line).
  final int window;
  final bool emoji;
  final bool speaker;
  final bool bilingual;

  /// Colour of the translated second line.
  final int secondColor;

  /// The colour the "back" control changes: outline, box, or 3D depth, whichever the style has.
  String get backSlot =>
      outline != null ? 'outline' : (box != SubtitleBox.none ? 'box' : (depth > 0 ? 'depth' : 'none'));

  SubtitleLook withColors({int? text, int? highlight, int? back}) => SubtitleLook(
    font: font,
    weight: weight,
    uppercase: uppercase,
    sizeScale: sizeScale,
    letterSpacing: letterSpacing,
    text: text ?? this.text,
    highlight: highlight ?? this.highlight,
    highlightMode: highlightMode,
    outline: back != null && backSlot == 'outline' ? back : outline,
    outlineWidth: outlineWidth,
    shadow: shadow,
    box: box,
    boxColor: back != null && backSlot == 'box' ? back : boxColor,
    gradientEnd: gradientEnd,
    depth: depth,
    depthColor: back != null && backSlot == 'depth' ? back : depthColor,
    effect: effect,
    window: window,
    emoji: emoji,
    speaker: speaker,
    bilingual: bilingual,
    secondColor: secondColor,
    latinOnlyCaps: latinOnlyCaps,
  );

  /// The look with the words shown at once and the capitals decided by an applied style.
  /// A preset that shows the whole line (window 0) keeps doing so: the chunk is already
  /// [words] long. Capitals then touch Latin letters only.
  SubtitleLook withStyleChunking({required int words, required bool uppercase}) => SubtitleLook(
    font: font,
    weight: weight,
    uppercase: uppercase,
    sizeScale: sizeScale,
    letterSpacing: letterSpacing,
    text: text,
    highlight: highlight,
    highlightMode: highlightMode,
    outline: outline,
    outlineWidth: outlineWidth,
    shadow: shadow,
    box: box,
    boxColor: boxColor,
    gradientEnd: gradientEnd,
    depth: depth,
    depthColor: depthColor,
    effect: effect,
    window: window > 0 ? words.clamp(1, 6) : 0,
    emoji: emoji,
    speaker: speaker,
    bilingual: bilingual,
    secondColor: secondColor,
    latinOnlyCaps: true,
  );

  /// [s] in capitals as this look wants them.
  String caps(String s) => !uppercase ? s : (latinOnlyCaps ? _latinUpper(s) : s.toUpperCase());

  /// The plan's `subtitle_look` (manifest v2), read by Plan.kt. Keys in a fixed order.
  Map<String, Object?> toJson() => {
    'font': font.name,
    'weight': weight,
    'uppercase': uppercase,
    'size': sizeScale,
    'letter_spacing': letterSpacing,
    'text': text,
    'highlight': highlight,
    'highlight_mode': highlightMode.name,
    'outline': outline,
    'outline_width': outlineWidth,
    'shadow': shadow,
    'box': box.name,
    'box_color': boxColor,
    'gradient_end': gradientEnd,
    'depth': depth,
    'depth_color': depthColor,
    'effect': effect.name,
    'window': window,
    'emoji': emoji,
    'speaker': speaker,
    'bilingual': bilingual,
    'second_color': secondColor,
    if (latinOnlyCaps) 'uppercase_latin_only': true,
  };

  @override
  bool operator ==(Object other) => other is SubtitleLook && other.toJson().toString() == toJson().toString();

  @override
  int get hashCode => toJson().toString().hashCode;
}

/// The look of each style. The first four are the styles the app always had, unchanged.
SubtitleLook presetLook(SubtitleStyle style) => switch (style) {
  SubtitleStyle.highlight => const SubtitleLook(),
  SubtitleStyle.boldWhite => const SubtitleLook(highlightMode: SubtitleHighlight.none),
  SubtitleStyle.boxed => const SubtitleLook(
    highlightMode: SubtitleHighlight.none,
    shadow: false,
    box: SubtitleBox.block,
  ),
  SubtitleStyle.minimal => const SubtitleLook(weight: 600, text: 0xF2FFFFFF, highlightMode: SubtitleHighlight.none),
  SubtitleStyle.hormozi => const SubtitleLook(
    font: SubtitleFont.montserratBlack,
    uppercase: true,
    highlight: 0xFF2BE34A,
    outline: 0xFF000000,
    outlineWidth: 0.14,
    effect: SubtitleEffect.pop,
    window: 3,
  ),
  SubtitleStyle.minimalClean => const SubtitleLook(
    weight: 500,
    sizeScale: 0.82,
    text: 0xFFFFFFFF,
    highlightMode: SubtitleHighlight.none,
    box: SubtitleBox.block,
    boxColor: 0x66000000,
    shadow: false,
  ),
  SubtitleStyle.karaoke => const SubtitleLook(
    text: 0x99FFFFFF,
    highlight: 0xFFFFD43B,
    highlightMode: SubtitleHighlight.karaoke,
    outline: 0xCC000000,
    outlineWidth: 0.08,
  ),
  SubtitleStyle.mrBeast => const SubtitleLook(
    font: SubtitleFont.luckiestGuy,
    uppercase: true,
    sizeScale: 1.15,
    highlight: 0xFFFFE600,
    outline: 0xFF000000,
    outlineWidth: 0.16,
    depth: 3,
    effect: SubtitleEffect.pop,
    window: 2,
  ),
  SubtitleStyle.cinematic => const SubtitleLook(
    font: SubtitleFont.bebasNeue,
    uppercase: true,
    sizeScale: 0.85,
    letterSpacing: 0.16,
    text: 0xFFF3EEE3,
    highlightMode: SubtitleHighlight.none,
  ),
  SubtitleStyle.kinetic => const SubtitleLook(
    font: SubtitleFont.montserratBlack,
    uppercase: true,
    sizeScale: 1.5,
    highlight: 0xFFFFFFFF,
    outline: 0xFF000000,
    outlineWidth: 0.12,
    effect: SubtitleEffect.bounce,
    window: 1,
  ),
  SubtitleStyle.keywordHighlight => const SubtitleLook(
    highlightMode: SubtitleHighlight.keywords,
    highlight: 0xFFFFD43B,
  ),
  SubtitleStyle.bubbleBox => const SubtitleLook(
    text: 0xFF141414,
    highlight: 0xFFE8590C,
    shadow: false,
    box: SubtitleBox.bubble,
    boxColor: 0xFFFFFFFF,
  ),
  SubtitleStyle.typewriter => const SubtitleLook(
    font: SubtitleFont.courierPrime,
    highlightMode: SubtitleHighlight.none,
    effect: SubtitleEffect.typewriter,
    box: SubtitleBox.block,
    boxColor: 0xCC000000,
    shadow: false,
  ),
  SubtitleStyle.speakerBased => const SubtitleLook(highlightMode: SubtitleHighlight.none, speaker: true),
  SubtitleStyle.bounce => const SubtitleLook(
    font: SubtitleFont.luckiestGuy,
    uppercase: true,
    highlight: 0xFF4DD4FF,
    outline: 0xFF000000,
    outlineWidth: 0.12,
    effect: SubtitleEffect.bounce,
    window: 3,
  ),
  SubtitleStyle.emoji => const SubtitleLook(emoji: true),
  SubtitleStyle.gradient => const SubtitleLook(
    font: SubtitleFont.montserratBlack,
    uppercase: true,
    text: 0xFFFFE259,
    gradientEnd: 0xFFFF6A3D,
    highlightMode: SubtitleHighlight.none,
    outline: 0xE6000000,
    outlineWidth: 0.1,
  ),
  SubtitleStyle.threeD => const SubtitleLook(
    font: SubtitleFont.luckiestGuy,
    uppercase: true,
    text: 0xFFFFF4D6,
    highlight: 0xFFFFC21A,
    depth: 6,
    depthColor: 0xFF7A2E0E,
    shadow: false,
    window: 3,
  ),
  SubtitleStyle.bilingual => const SubtitleLook(highlightMode: SubtitleHighlight.none, bilingual: true),
};

/// The style with the user's colour choices on top.
///
/// Rule for the two style-driven values: a project with no applied style, or one whose
/// Subtitle_Look dimension is off, draws the preset exactly as before (its own window and
/// capitals; `subtitleWordsPerChunk` only sizes the chunks). With an applied style whose
/// Subtitle_Look is on, `subtitleUppercase` replaces the preset's capitals (Latin letters only)
/// and `subtitleWordsPerChunk` replaces the preset's window (a whole-line preset stays whole-line).
SubtitleLook resolveLook(EditSettings s) {
  final base = presetLook(
    s.subtitleStyle,
  ).withColors(text: s.subtitleTextColor, highlight: s.subtitleHighlightColor, back: s.subtitleBoxColor);
  final a = s.appliedStyle;
  if (a == null || !a.onDimensions.contains('subtitle_look')) return base;
  return base.withStyleChunking(words: s.subtitleWordsPerChunk, uppercase: s.subtitleUppercase);
}

/// Capitals for Latin letters only (A-Z, accented Latin); other scripts are left as they are.
String _latinUpper(String s) {
  final out = StringBuffer();
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    final latin = (r >= 0x41 && r <= 0x24F) || (r >= 0x1E00 && r <= 0x1EFF);
    out.write(latin ? c.toUpperCase() : c);
  }
  return out.toString();
}

/// Colours given to speakers in the order their names first appear.
const speakerPalette = <int>[0xFFFFD43B, 0xFF4DD4FF, 0xFFFF7AB6, 0xFF7CFC8A, 0xFFFFA94D, 0xFFB197FC];

/// Quick colours offered for every colour control (white, yellow, green, cyan, pink, red, orange, purple, black).
const swatchColors = <int>[
  0xFFFFFFFF,
  0xFFFFD43B,
  0xFF2BE34A,
  0xFF4DD4FF,
  0xFFFF7AB6,
  0xFFFF4D4D,
  0xFFFF8A3D,
  0xFFB197FC,
  0xFF000000,
];
