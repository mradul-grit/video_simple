// Style accuracy on a real device (task 14.4, Requirement 23). Runs the real StyleAnalyzer
// (MediaEngine.analyzeReference + styleProfileFromMeasurement) on every synthetic reference that
// scripts\run-style-accuracy.ps1 pushed, and writes one result JSON per reference. The comparison
// with known.json happens on the PC (scripts\compare_style_accuracy.py), not here, so a changed
// tolerance never needs a new build.
//
// Files live in the app's own folder on shared storage, not in files/b1: the run script installs a
// release-signed build over the owner's app, and run-as does not work on non-debuggable builds.
//   <dir>/waiting                    written here once the app has created its folder
//   <dir>/ready                      touched by the script once the fixtures are pushed
//   <dir>/style_fixtures/<name>/ref.mp4 and known.json
//   <dir>/style_results/<name>.json  written here; <dir>/style_results/_done.json when all are done
//   <dir>/pulled                     touched by the script once it has pulled the results
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_engine/media_engine.dart';
import 'package:path_provider/path_provider.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart' show SubtitleStyle;
import 'package:storyforge_mobile/features/edit/subtitle_look.dart' show presetLook;
import 'package:storyforge_mobile/features/style/style_analyzer.dart';

const _dir = '/storage/emulated/0/Android/data/dev.storyforge.storyforge_mobile/files/b1';

/// One reference gets this long before it counts as failed. The next one still runs.
const _perFixtureTimeout = Duration(minutes: 5);

/// Calls the real engine and keeps the raw measurement, so the report can show each Shot_Boundary's
/// kind (the profile only holds rates).
class _CapturingEngine extends MediaEngine {
  StyleMeasurement? last;

  @override
  Future<StyleMeasurement> analyzeReference(
    String uri, {
    String? taskId,
    void Function(double)? onProgress,
    void Function(String stage, double progress)? onStage,
  }) async {
    last = null;
    final m = await super.analyzeReference(uri, taskId: taskId, onProgress: onProgress, onStage: onStage);
    last = m;
    return m;
  }
}

Map<String, Object?> _measurementJson(StyleMeasurement m) => {
  'duration_s': m.durationS,
  'shape_class': m.shapeClass,
  'shot_count': m.shotCount,
  'avg_shot_length_s': m.avgShotLengthS,
  'median_kept_pause_s': m.medianKeptPauseS,
  'no_face_found': m.noFaceFound,
  'no_speech_found': m.noSpeechFound,
  'no_audio_track': m.noAudioTrack,
  'too_few_shot_boundaries': m.tooFewShotBoundaries,
  'not_matched_kinds': [for (final k in m.notMatchedKinds) k.toString()],
  'has_music': m.hasMusic,
  'music_level_db': m.musicLevelDb,
  'music_duck_class': m.musicDuckClass,
  'music_duck_depth_db': m.musicDuckDepthDb,
  'subtitle_text_height_frac': m.subtitleTextHeightFrac,
  'transitions': [
    for (final t in m.transitions) {'boundary_time_s': t.boundaryTimeS, 'kind': t.kind, 'duration_s': t.durationS},
  ],
};

/// The measurable features of a Subtitle_Style preset (Requirement 23.8: the chosen style may be
/// another style with the same features as the known one).
Map<String, Object?> _features(SubtitleStyle s) {
  final l = presetLook(s);
  return {
    'box': l.box.name,
    'has_outline': l.outline != null,
    'highlight_mode': l.highlightMode.name,
    'effect': l.effect.name,
    'has_gradient': l.gradientEnd != null,
    'has_depth': l.depth > 0,
    'uppercase': l.uppercase,
  };
}

SubtitleStyle? _styleByName(Object? name) {
  for (final s in SubtitleStyle.values) {
    if (s.name == name) return s;
  }
  return null;
}

Map<String, Object?> _styleCheck(String? chosen, Map<String, dynamic> known) {
  final target = (known['subtitle_look'] as Map?)?['target_style'];
  final c = _styleByName(chosen);
  final t = _styleByName(target);
  return {
    'chosen': chosen,
    'target': target,
    'chosen_features': c == null ? null : _features(c),
    'target_features': t == null ? null : _features(t),
  };
}

Map<String, dynamic> _readKnown(File f) {
  try {
    final j = jsonDecode(f.readAsStringSync());
    return j is Map ? j.cast<String, dynamic>() : <String, dynamic>{};
  } on Object {
    return <String, dynamic>{};
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('style accuracy: analyzer on synthetic references', (tester) async {
    // The app must create its own external folder: one made by adb belongs to "shell" and the app
    // cannot read it. "waiting" tells the script it may push now.
    final ext = await getExternalStorageDirectory();
    expect(ext?.path, '/storage/emulated/0/Android/data/dev.storyforge.storyforge_mobile/files');
    Directory(_dir).createSync(recursive: true);
    File('$_dir/waiting').writeAsStringSync('1');
    final ready = File('$_dir/ready');
    for (var i = 0; i < 1200 && !ready.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    expect(ready.existsSync(), isTrue, reason: 'the fixtures were not pushed');
    final pulledMarker = File('$_dir/pulled');
    if (pulledMarker.existsSync()) pulledMarker.deleteSync();

    final out = Directory('$_dir/style_results')..createSync(recursive: true);
    for (final f in out.listSync()) {
      if (f is File) f.deleteSync();
    }

    final names = [
      for (final d in Directory('$_dir/style_fixtures').listSync().whereType<Directory>())
        if (File('${d.path}/ref.mp4').existsSync()) d.path.split('/').last,
    ]..sort();
    // ignore: avoid_print
    print('STYLE_ACCURACY_START ${names.length} fixtures');

    final engine = _CapturingEngine();
    final analyzer = StyleAnalyzer(engine: engine);
    var okCount = 0;
    var badCount = 0;

    for (final name in names) {
      final result = <String, Object?>{'name': name};
      final sw = Stopwatch()..start();
      try {
        final known = _readKnown(File('$_dir/style_fixtures/$name/known.json'));
        final r = await analyzer.run('$_dir/style_fixtures/$name/ref.mp4', styleName: name).timeout(_perFixtureTimeout);
        sw.stop();
        result['analysis_ms'] = sw.elapsedMilliseconds;
        final m = engine.last;
        if (m != null) result['measurement'] = _measurementJson(m);
        switch (r) {
          case ReferenceOk(:final profile):
            result['outcome'] = 'ok';
            result['profile'] = profile.toJson();
            result['style_check'] = _styleCheck(profile.subtitleLook.styleCategory, known);
            okCount++;
          case ReferenceProblem(:final code, :final message):
            result['outcome'] = 'problem';
            result['problem_code'] = code;
            result['message'] = message;
            badCount++;
          case ReferenceCancelled():
            result['outcome'] = 'cancelled';
            badCount++;
        }
      } on Object catch (e) {
        sw.stop();
        result['analysis_ms'] = sw.elapsedMilliseconds;
        result['outcome'] = 'error';
        // The error type only: messages could carry the path.
        result['message'] = e.runtimeType.toString();
        badCount++;
      }
      File('${out.path}/$name.json').writeAsStringSync(jsonEncode(result));
      // ignore: avoid_print
      print('STYLE_ACCURACY_ONE $name ${result['outcome']} ${sw.elapsedMilliseconds} ms');
    }

    File(
      '${out.path}/_done.json',
    ).writeAsStringSync(jsonEncode({'count': names.length, 'ok': okCount, 'bad': badCount}));
    // ignore: avoid_print
    print('STYLE_ACCURACY_READY ${names.length} fixtures, $okCount analysed, $badCount not');

    // The script pulls the files, then touches "pulled".
    for (var i = 0; i < 900 && !pulledMarker.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    // One bad fixture never fails the run: the report says which ones failed.
  }, timeout: const Timeout(Duration(minutes: 90)));
}
