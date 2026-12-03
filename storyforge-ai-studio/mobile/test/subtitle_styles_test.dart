import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/subtitle_extras.dart';
import 'package:storyforge_mobile/features/edit/subtitle_look.dart';
import 'package:storyforge_mobile/features/edit/subtitle_overlay.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';

/// "make more money fast" spoken at 0-0.4, 0.5-0.9, 1.0-1.4, 1.5-1.9 s.
const _chunk = TimedChunk(0, 2, 'make more money fast', [
  ('make', 0.0, 0.4),
  ('more', 0.5, 0.9),
  ('money', 1.0, 1.4),
  ('fast', 1.5, 1.9),
]);

String _show(List<SubtitlePart> parts) =>
    parts.where((p) => p.text != ' ').map((p) => '${p.text}:${p.kind.name[0]}${p.scale == 1 ? '' : p.scale}').join(' ');

void main() {
  group('styles', () {
    test('every style has a look; the default and the old four are unchanged', () {
      for (final s in SubtitleStyle.values) {
        expect(presetLook(s), isA<SubtitleLook>(), reason: s.name);
        expect(s.label, isNotEmpty);
        expect(s.hint, isNotEmpty);
      }
      expect(SubtitleStyle.values, hasLength(19));
      expect(const EditSettings().subtitleStyle, SubtitleStyle.highlight);
      final h = presetLook(SubtitleStyle.highlight);
      expect(
        (h.font, h.weight, h.text, h.highlight, h.highlightMode, h.shadow),
        (SubtitleFont.system, 800, 0xFFFFFFFF, 0xFFFFD43B, SubtitleHighlight.spoken, true),
      );
      expect(presetLook(SubtitleStyle.boldWhite).highlightMode, SubtitleHighlight.none);
      expect(presetLook(SubtitleStyle.boxed).box, SubtitleBox.block);
      expect(presetLook(SubtitleStyle.minimal).weight, 600);
    });

    test('a project saved before the new styles loads exactly as before', () {
      final old = EditSettings.fromJson({'subtitle_style': 'boxed', 'subtitles': true});
      expect(old.subtitleStyle, SubtitleStyle.boxed);
      expect((old.subtitleTextColor, old.subtitleHighlightColor, old.subtitleBoxColor), (null, null, null));
      expect(old.subtitleSpeakers, isEmpty);
      expect(old.subtitleSecondLanguage, isNull);
      expect(resolveLook(old), presetLook(SubtitleStyle.boxed));
    });

    test('colours, speakers and second language survive a save and load', () {
      final s = const EditSettings()
          .copyWith(subtitleStyle: SubtitleStyle.hormozi, subtitleSpeakers: {'c1': 'Priya'})
          .withSubtitleColors(text: 0xFF00FF00, highlight: 0xFFFF0000, box: 0xFF0000FF)
          .withSecondLanguage('hi');
      final back = EditSettings.fromJson(s.toJson());
      expect(back.toJson(), s.toJson());
      expect(back.subtitleTextColor, 0xFF00FF00);
      expect(back.subtitleSpeakers, {'c1': 'Priya'});
      expect(back.subtitleSecondLanguage, 'hi');
      // Other changes keep the colours (copyWith must carry them).
      expect(back.copyWith(subtitleScale: 1.2).subtitleBoxColor, 0xFF0000FF);
      final reset = back.withSubtitleColors(reset: true);
      expect((reset.subtitleTextColor, reset.subtitleHighlightColor, reset.subtitleBoxColor), (null, null, null));
      expect(back.withSecondLanguage(null).subtitleSecondLanguage, isNull);
    });

    test('the "back" colour goes to the outline, the box or the 3D depth', () {
      EditSettings with3(SubtitleStyle st) =>
          const EditSettings().copyWith(subtitleStyle: st).withSubtitleColors(box: 0xFF123456);
      expect(resolveLook(with3(SubtitleStyle.hormozi)).outline, 0xFF123456);
      expect(resolveLook(with3(SubtitleStyle.bubbleBox)).boxColor, 0xFF123456);
      expect(resolveLook(with3(SubtitleStyle.threeD)).depthColor, 0xFF123456);
      expect(presetLook(SubtitleStyle.highlight).backSlot, 'none');
    });

    test('the look goes into the plan for the export', () {
      final look = presetLook(SubtitleStyle.mrBeast).toJson();
      final plan = buildRenderPlan(
        projectId: 'p',
        clips: const [PlanClip(id: 'c1', uri: '/v.mp4', durationS: 4, width: 1080, height: 1920)],
        suggestions: const [],
        settings: PlanSettings(subtitleLook: look),
      );
      expect(plan.json['subtitle_look'], look);
      expect((look['font'], look['window'], look['outline']), ('luckiestGuy', 2, 0xFF000000));
    });
  });

  group('key words and emoji', () {
    test('numbers first, then emoji words, then long words; common words never', () {
      expect(keywordIndices('I made 5000 dollars from my business'.split(' ')), [2, 6]);
      expect(keywordIndices('this is the one i want'.split(' ')), isEmpty);
      expect(keywordIndices('tum kya kar rahe ho'.split(' ')), isEmpty);
      expect(keywordIndices('learn marketing'.split(' '), max: 1), [0]);
    });

    test('the first word with an emoji picks it; plurals and punctuation still match', () {
      expect(emojiFor('save your Money!'.split(' ')), '💰');
      expect(emojiFor('my two friends'.split(' ')), '🤝');
      expect(emojiFor('nothing here'.split(' ')), isNull);
    });
  });

  group('what each word shows', () {
    test('spoken highlight follows the voice', () {
      final look = presetLook(SubtitleStyle.highlight);
      expect(_show(subtitleParts(_chunk, 1.1, look)), 'make:t more:t money:h fast:t');
      // A word stays highlighted 0.08 s after it ends, then nothing until the next one starts.
      expect(_show(subtitleParts(_chunk, 0.95, look)), 'make:t more:h money:t fast:t');
      expect(_show(subtitleParts(_chunk, 0.99, look)), 'make:t more:t money:t fast:t');
    });

    test('karaoke fills every word spoken so far', () {
      expect(_show(subtitleParts(_chunk, 1.1, presetLook(SubtitleStyle.karaoke))), 'make:h more:h money:h fast:t');
    });

    test('a window of 3 shows the group with the spoken word, in capitals', () {
      final look = presetLook(SubtitleStyle.hormozi);
      expect(_show(subtitleParts(_chunk, 0.2, look)), 'MAKE:h1.18 MORE:t MONEY:t');
      expect(_show(subtitleParts(_chunk, 1.6, look)), 'FAST:h1.18');
      // Between words the last spoken word's group stays up.
      expect(_show(subtitleParts(_chunk, 1.49, look)), 'MAKE:t MORE:t MONEY:t');
    });

    test('bounce states', () {
      final look = presetLook(SubtitleStyle.bounce);
      final at = subtitleParts(_chunk, 0.52, look).where((p) => p.text != ' ').toList();
      expect([for (final p in at) p.kind], [PartKind.text, PartKind.highlight, PartKind.hidden]);
      expect([for (final p in at) p.scale], [1.0, 1.25, 1.0]);
      expect(subtitleParts(_chunk, 0.62, look).firstWhere((p) => p.text == 'MORE').scale, 1.1);
      expect(subtitleParts(_chunk, 0.8, look).firstWhere((p) => p.text == 'MORE').scale, 1.0);
      // Hidden words keep their letters (so the line does not move), just invisible.
      expect(at.last.text, 'MONEY');
    });

    test('typewriter reveals letters as the word is spoken', () {
      final look = presetLook(SubtitleStyle.typewriter);
      final mid = subtitleParts(_chunk, 1.2, look);
      final money = mid.indexWhere((p) => p.text.startsWith('mon'));
      expect(mid[money].text, 'mon');
      expect(mid[money + 1].text, 'ey');
      expect(mid[money + 1].kind, PartKind.hidden);
      expect(mid.last.kind, PartKind.hidden, reason: '"fast" not spoken yet');
    });

    test('key words stay coloured; a corrected line still shows them, without timing', () {
      const fixed = TimedChunk(0, 2, 'make more cash today', [('make', 0.0, 0.4)], keys: [2]);
      expect(
        _show(subtitleParts(fixed, 0.1, presetLook(SubtitleStyle.keywordHighlight))),
        'make:t more:t cash:h today:t',
      );
    });
  });
}
