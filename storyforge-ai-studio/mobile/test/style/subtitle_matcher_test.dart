import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/subtitle_look.dart';
import 'package:storyforge_mobile/features/style/style_profile.dart';
import 'package:storyforge_mobile/features/style/subtitle_matcher.dart';

SubtitleLookStyle measuredFrom(SubtitleLook l, {bool speaker = false, bool emoji = false, bool two = false}) =>
    SubtitleLookStyle(
      status: const DimensionStatus.matched(),
      hasSubtitles: true,
      box: l.box.name,
      hasOutline: l.outline != null,
      highlightMode: l.highlightMode.name,
      effect: l.effect.name,
      hasGradient: l.gradientEnd != null,
      hasDepth: l.depth > 0,
      uppercase: l.uppercase,
      hasSpeakerName: speaker,
      hasEmoji: emoji,
      hasTwoLanguageLines: two,
      fontClass: l.font.name,
    );

void main() {
  test('a preset\'s own features map back to it or an earlier identical one', () {
    for (final s in SubtitleStyle.values) {
      final look = presetLook(s);
      final got = SubtitleStyle.values.byName(
        nearestSubtitleStyle(
          measuredFrom(look, speaker: look.speaker, emoji: look.emoji, two: look.bilingual),
        ).styleCategory,
      );
      expect(got.index, lessThanOrEqualTo(s.index), reason: s.name);
      expect(subtitleMismatchCount(measuredFrom(look), presetLook(got)), 0, reason: s.name);
    }
  });

  test('gated styles are not chosen without their signal', () {
    for (final s in [SubtitleStyle.speakerBased, SubtitleStyle.emoji, SubtitleStyle.bilingual]) {
      final got = nearestSubtitleStyle(measuredFrom(presetLook(s))).styleCategory;
      expect(got, isNot(s.name));
    }
  });

  test('a clearly different font adds the font item; the preset font does not', () {
    final hormozi = presetLook(SubtitleStyle.hormozi);
    expect(nearestSubtitleStyle(measuredFrom(hormozi)).notMatched, isEmpty);
    final other = SubtitleLookStyle(
      status: const DimensionStatus.matched(),
      hasSubtitles: true,
      box: 'none',
      hasOutline: true,
      highlightMode: 'spoken',
      effect: 'pop',
      hasGradient: false,
      hasDepth: false,
      uppercase: true,
      fontClass: 'courierPrime',
    );
    final m = nearestSubtitleStyle(other);
    expect(m.styleCategory, 'hormozi');
    expect(m.notMatched.single.kind, 'font');
  });
}
