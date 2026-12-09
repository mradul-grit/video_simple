import 'package:flutter_test/flutter_test.dart';
import 'package:media_engine/media_engine.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/subtitle_look.dart';
import 'package:storyforge_mobile/features/style/style_analyzer.dart';
import 'package:storyforge_mobile/features/style/subtitle_matcher.dart';

import '../fakes.dart';

/// A reference with subtitles shaped like the Hormozi preset and a headline, so the profile is
/// measured. [fontClass] is the measured font family class.
StyleMeasurement _withSubtitles(String fontClass) {
  final base = fakeStyleMeasurement(tooFewShotBoundaries: true);
  final look = presetLook(SubtitleStyle.hormozi);
  return StyleMeasurement(
    durationS: base.durationS,
    shapeClass: base.shapeClass,
    shotCount: 5,
    avgShotLengthS: 3,
    framingClass: base.framingClass,
    hasSubtitles: true,
    hasHeadline: true,
    hasKeyPointText: false,
    pictureRatePerMin: 0,
    hasMusic: false,
    brightness: 0.5,
    contrast: 0.5,
    saturation: 0.5,
    warmth: 0,
    notMatchedKinds: const [],
    noFaceFound: true,
    noSpeechFound: true,
    noAudioTrack: true,
    tooFewShotBoundaries: true,
    transitions: const [],
    subtitleBox: look.box.name,
    subtitleHasOutline: look.outline != null,
    subtitleHighlightMode: look.highlightMode.name,
    subtitleEffect: look.effect.name,
    subtitleHasGradient: look.gradientEnd != null,
    subtitleHas3dDepth: look.depth > 0,
    subtitleUppercase: look.uppercase,
    subtitleFontClass: fontClass,
    subtitleScript: 'latin',
  );
}

List<String> _kinds(StyleMeasurement m) =>
    styleProfileFromMeasurement(
      m,
      name: 'x',
      analyzedAt: DateTime.utc(2026),
      subtitleMatcher: nearestSubtitleStyle,
    ).notMatched.map((n) => n.kind).toList();

void main() {
  lineBoxHeightTests();
  test('the font item appears once when the reference font clearly differs, and not when it matches', () {
    final preset = presetLook(SubtitleStyle.hormozi).font.name;
    expect(_kinds(_withSubtitles(preset)), isNot(contains(kNotMatchedFont)));
    expect(_kinds(_withSubtitles('courierPrime')).where((k) => k == kNotMatchedFont), hasLength(1));
  });

  test('without a matcher the analyzer adds no font item of its own', () {
    final p = styleProfileFromMeasurement(_withSubtitles('courierPrime'), name: 'x', analyzedAt: DateTime.utc(2026));
    expect(p.notMatched.map((n) => n.kind), isNot(contains(kNotMatchedFont)));
  });
}

void lineBoxHeightTests() {
  group('lineBoxHeightFrac', () {
    test('turns a Latin glyph height into the line box (font size x 1.15)', () {
      // A drawn font size of 0.0448 measures about 0.031 as glyph height.
      expect(lineBoxHeightFrac(0.031, 'latin'), closeTo(0.0448 * 1.15, 0.0448 * 1.15 * 0.1));
    });

    test('uses the larger Devanagari glyph box ratio', () {
      expect(lineBoxHeightFrac(0.053, 'devanagari'), closeTo(0.0448 * 1.15, 0.0448 * 1.15 * 0.1));
    });

    test('keeps null and clamps into 0..1', () {
      expect(lineBoxHeightFrac(null, 'latin'), isNull);
      expect(lineBoxHeightFrac(double.nan, 'latin'), isNull);
      expect(lineBoxHeightFrac(0.9, 'latin'), 1.0);
    });
  });
}
