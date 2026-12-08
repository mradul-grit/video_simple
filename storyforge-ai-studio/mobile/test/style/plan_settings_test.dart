import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/subtitle_look.dart';
import 'package:storyforge_mobile/features/edit/suggestions.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';
import 'package:storyforge_mobile/features/style/style_profile.dart';

const _clip = PlanClip(id: 'c1', uri: 'file:///c1.mp4', durationS: 10, width: 1080, height: 1920);

RenderPlan _plan(PlanSettings st) => buildRenderPlan(
  projectId: 'p',
  clips: const [_clip],
  suggestions: const [PlanSuggestion(id: 'cut1', kind: 'cut.silence', clipId: 'c1', start: 2, end: 3)],
  settings: st,
);

EditSettings _styled({int words = 2, bool upper = false, Set<String> on = const {'subtitle_look'}}) =>
    const EditSettings(subtitleStyle: SubtitleStyle.hormozi).copyWith(
      subtitleWordsPerChunk: words,
      subtitleUppercase: upper,
      appliedStyle: AppliedStyle(profileName: 'x', onDimensions: on, preStyleSettings: const {}),
    );

void main() {
  group('plan keys that only appear when they differ', () {
    test('default settings add no new key and keep today\'s values', () {
      final json =
          _plan(const PlanSettings(switches: {'music': true, 'cuts': true}, music: MusicChoice(path: 'm.mp3'))).json;
      expect(json.containsKey('colour_adjust'), isFalse);
      expect((json['music']! as Map)['duck_db'], -18);
      expect(((json['video']! as List)[1] as Map)['zoom'], 1.12);
      expect(json['subtitle_look'], isNull);
    });

    test('colour adjustment appears only when something is non-zero', () {
      expect(
        _plan(const PlanSettings(colourAdjust: (warmth: 0, contrast: 0, saturation: 0))).json,
        isNot(contains('colour_adjust')),
      );
      final json = _plan(const PlanSettings(colourAdjust: (warmth: 0.05, contrast: -0.1, saturation: 0.2))).json;
      expect(json['colour_adjust'], {'warmth': 0.05, 'contrast': -0.1, 'saturation': 0.2});
    });

    test('punch-in strength and duck depth reach the plan', () {
      final json =
          _plan(
            const PlanSettings(
              zoomIn: 1.3,
              switches: {'music': true, 'cuts': true},
              music: MusicChoice(path: 'm.mp3', duckDb: -9),
            ),
          ).json;
      expect(((json['video']! as List)[1] as Map)['zoom'], 1.3);
      expect((json['music']! as Map)['duck_db'], -9);
    });
  });

  group('subtitle words per chunk and capitals', () {
    test('no applied style: the preset look is unchanged, whatever the two fields say', () {
      final s = const EditSettings(
        subtitleStyle: SubtitleStyle.hormozi,
      ).copyWith(subtitleWordsPerChunk: 5, subtitleUppercase: false);
      expect(resolveLook(s), presetLook(SubtitleStyle.hormozi));
      expect(resolveLook(s).toJson().containsKey('uppercase_latin_only'), isFalse);
    });

    test('an applied style with Subtitle_Look off leaves the preset alone', () {
      expect(resolveLook(_styled(on: const {'pacing'})), presetLook(SubtitleStyle.hormozi));
    });

    test('an applied style replaces the preset window and capitals, Latin letters only', () {
      final look = resolveLook(_styled(words: 2, upper: false));
      expect((look.window, look.uppercase, look.latinOnlyCaps), (2, false, true));
      expect(look.toJson()['uppercase_latin_only'], isTrue);
      final caps = resolveLook(_styled(upper: true));
      expect(caps.caps('make नमस्ते é'), 'MAKE नमस्ते É');
    });

    test('a whole-line preset stays whole-line', () {
      final s = _styled().copyWith(subtitleStyle: SubtitleStyle.highlight);
      expect(resolveLook(s).window, 0);
    });

    test('chunk size defaults to 3 words and 18 letters', () {
      expect(const EditSettings().subtitleWordsPerChunk, 3);
      expect(chunkMaxChars(3), 18);
      expect(chunkMaxChars(1), 18);
      expect(chunkMaxChars(6), 36);
    });
  });
}
