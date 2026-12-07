/// Picks the nearest of the 19 [SubtitleStyle] presets for a measured subtitle look
/// (Requirements 6.4, 6.5, 6.12, 6.18).
///
/// The presets are read from [presetLook] on every call, so the matcher stays correct when a
/// preset changes. Nothing here is random or order-dependent beyond [SubtitleStyle.values].
library;

import '../edit/edit_settings.dart' show SubtitleStyle;
import '../edit/subtitle_look.dart';
import 'style_analyzer.dart';
import 'style_profile.dart';

/// The number of measurable features that differ between [measured] and [look] (Requirement 6.4):
/// box, outline, highlight mode, effect, gradient, depth and uppercase. A feature the phone could
/// not measure (null) is not counted for or against any preset.
int subtitleMismatchCount(SubtitleLookStyle measured, SubtitleLook look) {
  var n = 0;
  if (measured.box != null && measured.box != look.box.name) n++;
  if (measured.hasOutline != null && measured.hasOutline != (look.outline != null)) n++;
  if (measured.highlightMode != null && measured.highlightMode != look.highlightMode.name) n++;
  if (measured.effect != null && measured.effect != look.effect.name) n++;
  if (measured.hasGradient != null && measured.hasGradient != (look.gradientEnd != null)) n++;
  if (measured.hasDepth != null && measured.hasDepth != (look.depth > 0)) n++;
  if (measured.uppercase != null && measured.uppercase != look.uppercase) n++;
  return n;
}

/// Whether [style] may be chosen. Speaker-Based, Emoji-Enhanced and Bilingual only when the
/// reference clearly shows speaker names, emojis or two languages (Requirement 6.5).
bool isSubtitleStyleEligible(SubtitleStyle style, SubtitleLookStyle measured) => switch (style) {
  SubtitleStyle.speakerBased => measured.hasSpeakerName == true,
  SubtitleStyle.emoji => measured.hasEmoji == true,
  SubtitleStyle.bilingual => measured.hasTwoLanguageLines == true,
  _ => true,
};

/// The eligible style with the fewest differing features. Ties go to the style declared first in
/// [SubtitleStyle]. When the measured font class clearly differs from the chosen preset's bundled
/// font, the result also carries a Not_Matched font item (Requirement 6.18); the font itself is
/// never changed.
SubtitleMatch nearestSubtitleStyle(SubtitleLookStyle measured) {
  var best = SubtitleStyle.values.first;
  var bestLook = presetLook(best);
  var bestScore = -1;
  for (final style in SubtitleStyle.values) {
    if (!isSubtitleStyleEligible(style, measured)) continue;
    final look = presetLook(style);
    final score = subtitleMismatchCount(measured, look);
    if (bestScore < 0 || score < bestScore) {
      best = style;
      bestLook = look;
      bestScore = score;
    }
  }

  final fontClass = measured.fontClass;
  final differs = fontClass != null && fontClass.isNotEmpty && fontClass != bestLook.font.name;
  return SubtitleMatch(
    styleCategory: best.name,
    notMatched:
        differs
            ? const [
              NotMatchedItem(
                kind: kNotMatchedFont,
                reason: "StoryForge uses its nearest bundled font family, not the reference's exact font.",
              ),
            ]
            : const [],
  );
}
