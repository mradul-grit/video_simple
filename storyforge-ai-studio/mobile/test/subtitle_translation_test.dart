import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/api_client.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/subtitle_translation.dart';
import 'package:storyforge_mobile/features/projects/clip_importer.dart';

void main() {
  late Directory root;
  late List<({String? source, String target, List<String> texts})> calls;
  late bool failing;

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        projectsDirProvider.overrideWithValue(() async => root),
        subtitleTranslateProvider.overrideWithValue((source, target, lines) async {
          calls.add((source: source, target: target, texts: [for (final l in lines) l.text]));
          if (failing) throw ApiException('Translation is busy. Try again shortly.');
          return {for (final l in lines) l.i: '$target:${l.text}'};
        }),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('sf_second_');
    calls = [];
    failing = false;
  });
  tearDown(() => root.deleteSync(recursive: true));

  const lines = {'s1': (text: 'Make more money', seconds: 1.2), 's2': (text: 'every day', seconds: 0.8)};

  test('translates once per language and remembers it after a restart', () async {
    final c = container();
    final sub = c.listen(subtitleTranslationProvider('p1'), (_, _) {});
    final ctl = c.read(subtitleTranslationProvider('p1').notifier);
    await ctl.ensure('hi', 'en', lines);
    await ctl.ensure('hi', 'en', lines);
    expect(calls, hasLength(1));
    expect(calls.single.source, 'en');
    expect(calls.single.texts, ['Make more money', 'every day']);
    final st = c.read(subtitleTranslationProvider('p1'));
    expect(st.lineFor('hi', 's1', 'Make more money'), 'hi:Make more money');
    expect(st.lineFor('hi', 's1', 'Something else'), isNull, reason: 'made from other text');
    expect(st.lineFor('es', 's1', 'Make more money'), isNull);
    sub.close();

    final again = container();
    final sub2 = again.listen(subtitleTranslationProvider('p1'), (_, _) {});
    await again.read(subtitleTranslationProvider('p1').notifier).ensure('hi', 'en', lines);
    expect(calls, hasLength(1), reason: 'read from the project folder');
    expect(again.read(subtitleTranslationProvider('p1')).lineFor('hi', 's2', 'every day'), 'hi:every day');
    sub2.close();
  });

  test('an edited subtitle gets a new line; the others are kept', () async {
    final c = container();
    final sub = c.listen(subtitleTranslationProvider('p1'), (_, _) {});
    final ctl = c.read(subtitleTranslationProvider('p1').notifier);
    await ctl.ensure('hi', 'en', lines);
    await ctl.ensure('hi', 'en', {...lines, 's2': (text: 'every single day', seconds: 0.8)});
    expect(calls.last.texts, ['every single day']);
    final st = c.read(subtitleTranslationProvider('p1'));
    expect(st.lineFor('hi', 's2', 'every single day'), 'hi:every single day');
    expect(st.lineFor('hi', 's1', 'Make more money'), 'hi:Make more money');
    sub.close();
  });

  test('a failure is shown and only retried when asked', () async {
    final c = container();
    final sub = c.listen(subtitleTranslationProvider('p1'), (_, _) {});
    final ctl = c.read(subtitleTranslationProvider('p1').notifier);
    failing = true;
    await ctl.ensure('fr', null, lines);
    expect(c.read(subtitleTranslationProvider('p1')).errors['fr'], contains('busy'));
    await ctl.ensure('fr', null, lines);
    expect(calls, hasLength(1), reason: 'no automatic retry loop');
    failing = false;
    await ctl.ensure('fr', null, lines, retry: true);
    final st = c.read(subtitleTranslationProvider('p1'));
    expect(st.errors, isEmpty);
    expect(st.loading, isEmpty);
    expect(st.lineFor('fr', 's1', 'Make more money'), 'fr:Make more money');
    sub.close();
  });

  test('long projects go in batches the server accepts', () async {
    final c = container();
    final sub = c.listen(subtitleTranslationProvider('p1'), (_, _) {});
    final many = {for (var i = 0; i < subtitleTranslateBatch + 5; i++) 's$i': (text: 'line $i', seconds: 1.0)};
    await c.read(subtitleTranslationProvider('p1').notifier).ensure('de', 'en', many);
    expect(calls.map((x) => x.texts.length), [subtitleTranslateBatch, 5]);
    expect(c.read(subtitleTranslationProvider('p1')).lines['de'], hasLength(subtitleTranslateBatch + 5));
    sub.close();
  });

  test('the chosen language survives a save and load', () {
    final s = const EditSettings(subtitleStyle: SubtitleStyle.bilingual).withSecondLanguage('hi');
    expect(EditSettings.fromJson(s.toJson()).subtitleSecondLanguage, 'hi');
    expect(s.withSecondLanguage(null).subtitleSecondLanguage, isNull);
  });
}
