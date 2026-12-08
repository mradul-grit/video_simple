import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/suggestions.dart' show EditItem;
import 'package:storyforge_mobile/features/projects/output_format.dart' show originalPreset;
import 'package:storyforge_mobile/features/style/style_applier.dart';
import 'package:storyforge_mobile/features/style/style_profile.dart';

const _matched = DimensionStatus.matched();

StyleProfile _profile() => StyleProfile(
  name: 'ref',
  analyzedAt: DateTime.utc(2025),
  pacing: const PacingStyle(status: _matched, medianKeptPauseS: 0.1, avgShotLengthS: 2),
  zoomFraming: const ZoomFramingStyle(status: _matched, punchInRate: 3, punchInStrength: 1.2, framingClass: 'fit'),
  subtitleLook: const SubtitleLookStyle(
    status: _matched,
    hasSubtitles: true,
    styleCategory: 'highlight',
    wordsPerChunk: 2,
  ),
  headline: const HeadlineStyle(status: _matched, hasHeadline: true, durationS: 9, hasKeyPointText: false),
  pictures: const PicturesStyle(status: _matched, ratePerMin: 6, medianOnScreenS: 4, layout: 'card'),
  music: const MusicStyle(status: _matched, hasMusic: true, levelDb: -12, duckClass: 'ducked', duckDepthDb: 10),
  format: const FormatStyle(status: _matched, shapeClass: 'horizontal', durationS: 30),
);

EditItem _item(String id, String kind, {bool hook = false, double start = 0}) => EditItem(
  id: id,
  kind: kind,
  clipId: 'c1',
  start: start,
  end: start + 1,
  label: id,
  payload: {if (hook) 'hook': true},
);

final _all = {...kStyleDimensionKeys};

void main() {
  final items = [
    _item('hook', 'caption', hook: true),
    _item('img1', 'image', start: 1),
    _item('img2', 'image', start: 30),
  ];
  const old = EditSettings();

  test('apply then remove gives back the settings and the preset', () {
    final a = applyStyle(
      _profile(),
      old,
      onDimensions: _all,
      preset: 'reels',
      inputs: StyleInputs(items: items, editDurationS: 60, firstClipShape: kShapeHorizontal),
    );
    expect(a.settings.appliedStyle, isNotNull);
    expect(a.preset, originalPreset);
    expect(a.settings.pace, isNot(old.pace));
    final back = removeStyle(a.settings, preset: a.preset);
    expect(back.settings, old);
    expect(back.preset, 'reels');
    expect(back.settings.appliedStyle, isNull);
  });

  test('applying twice equals applying once; a second style replaces the first', () {
    final inputs = StyleInputs(items: items, editDurationS: 60);
    final once = applyStyle(_profile(), old, onDimensions: _all, inputs: inputs);
    final twice = applyStyle(_profile(), once.settings, onDimensions: _all, preset: once.preset, inputs: inputs);
    expect(twice.settings, once.settings);
    expect(twice.preset, once.preset);
    final other = applyStyle(_profile(), once.settings, onDimensions: {'pacing'}, preset: once.preset, inputs: inputs);
    expect(other.settings.music, old.music);
    expect(other.settings.appliedStyle!.preStyleSettings, once.settings.appliedStyle!.preStyleSettings);
  });

  test('keeps the user\u2019s switches and leaves Not_Measured dimensions alone', () {
    final userSet = old.copyWith(overrides: {'img1': false, 'hook': false});
    final a = applyStyle(
      StyleProfile(
        name: 'x',
        analyzedAt: DateTime.utc(2025),
        pictures: const PicturesStyle(status: _matched, ratePerMin: 60, layout: 'full'),
      ),
      userSet,
      onDimensions: _all,
      inputs: StyleInputs(items: items, editDurationS: 120),
    );
    expect(a.settings.overrides['img1'], false);
    expect(a.settings.overrides['hook'], false);
    expect(a.settings.appliedStyle!.onDimensions, {'pictures'});
    expect(a.settings.pace, old.pace);
    expect(a.settings.music, old.music);
  });

  test('a dimension switched off goes back to its pre-style values and on again restores it', () {
    final inputs = StyleInputs(items: items, editDurationS: 60);
    final a = applyStyle(_profile(), old, onDimensions: _all, inputs: inputs);
    final off = setStyleDimension(_profile(), a.settings, 'music', on: false, preset: a.preset, inputs: inputs);
    expect(off.settings.music, old.music);
    expect(off.settings.musicVolume, old.musicVolume);
    expect(off.settings.pace, a.settings.pace);
    expect(off.settings.appliedStyle!.onDimensions, isNot(contains('music')));
    final on = setStyleDimension(_profile(), off.settings, 'music', on: true, preset: off.preset, inputs: inputs);
    expect(on.settings, a.settings);
    // Pictures: the on-screen time leaves with the dimension.
    expect(a.settings.appliedStyle!.pictureOnScreenS, 4);
    expect(a.settings.appliedStyle!.hookDurationS, 6);
    final noPics = setStyleDimension(_profile(), a.settings, 'pictures', on: false, inputs: inputs);
    expect(noPics.settings.appliedStyle!.pictureOnScreenS, isNull);
  });

  test('remove keeps what the user changed after applying, and a preset they changed', () {
    final a = applyStyle(_profile(), old, onDimensions: _all, inputs: StyleInputs(items: items, editDurationS: 60));
    final edited = a.settings.copyWith(subtitleX: 0.3, voiceVolume: 1.5);
    final back = removeStyle(edited, preset: 'shorts');
    expect(back.settings.subtitleX, 0.3);
    expect(back.settings.voiceVolume, 1.5);
    expect(back.settings.music, old.music);
    expect(back.preset, 'shorts');
  });

  test('the applied style survives JSON', () {
    final a = applyStyle(_profile(), old, onDimensions: _all, inputs: StyleInputs(items: items, editDurationS: 60));
    final json = jsonDecode(jsonEncode(a.settings.toJson())) as Map<String, dynamic>;
    final again = EditSettings.fromJson(json);
    expect(again, a.settings);
    expect(removeStyle(again, preset: a.preset).settings, old);
  });
}
