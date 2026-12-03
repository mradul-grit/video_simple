// B4 check on a real device: three joined clips with cuts are previewed (Media3 CompositionPlayer
// into a Flutter texture) and exported (Media3 Transformer, hardware encoder).
// Needs files/b1/{short,long}.mp4 in the app's internal storage: run scripts/b4-run.ps1.
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_engine/media_engine.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';

const _dir = '/data/user/0/dev.storyforge.storyforge_mobile/files/b1';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Draw frames continuously, like the real app; by default the test binding only draws on pump.
  (WidgetsBinding.instance as LiveTestWidgetsFlutterBinding).framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('plan engine: preview and export of 3 joined clips with cuts', (tester) async {
    final ready = File('$_dir/ready');
    for (var i = 0; i < 180 && !ready.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    expect(ready.existsSync(), isTrue, reason: 'clips were not copied in');
    await File('$_dir/short.mp4').copy('$_dir/short2.mp4');

    final engine = MediaEngine();
    final uris = ['$_dir/long.mp4', '$_dir/short.mp4', '$_dir/short2.mp4'];
    final clips = <PlanClip>[];
    for (var i = 0; i < uris.length; i++) {
      final info = await engine.probe(uris[i]);
      clips.add(
        PlanClip(
          id: 'c${i + 1}',
          uri: uris[i],
          durationS: info.durationMs / 1000,
          width: info.width,
          height: info.height,
          rotation: info.rotation,
          fps: info.fps,
          hasAudio: info.hasAudio,
          isHdr: info.isHdr,
        ),
      );
    }
    // long: keep 0-10 and 12-20 (cut 10-12 and everything after 20 s); short: cut 1.0-1.5.
    final plan = buildRenderPlan(
      projectId: 'b4',
      clips: clips,
      suggestions: [
        PlanSuggestion(id: 's1', kind: 'cut.silence', clipId: 'c1', start: 10, end: 12),
        PlanSuggestion(id: 's2', kind: 'cut.silence', clipId: 'c1', start: 20, end: clips[0].durationS),
        const PlanSuggestion(id: 's3', kind: 'cut.filler', clipId: 'c2', start: 1.0, end: 1.5),
      ],
      settings: const PlanSettings(switches: {'cuts': true}),
    );
    final expectedMs = (plan.durationS * 1000).round();
    // ignore: avoid_print
    print('PLAN segments ${plan.timeline.segments.length}, ${plan.durationS.toStringAsFixed(3)} s');

    // ---- Preview ----
    final states = <PreviewState>[];
    final errors = <String>[];
    final s1 = engine.previewState.listen(states.add);
    final s2 = engine.previewErrors.listen(errors.add);
    final texture = await engine.createPreview();
    await engine.setPlan(jsonEncode(plan.json), keepPosition: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Center(child: AspectRatio(aspectRatio: 9 / 16, child: Texture(textureId: texture))),
        ),
      ),
    );
    await engine.play();
    await Future<void>.delayed(const Duration(seconds: 4));
    // ignore: avoid_print
    print('PREVIEW_PLAYING');
    await Future<void>.delayed(const Duration(seconds: 4));
    final played = states.where((s) => s.playing).map((s) => s.positionMs).toList();
    // ignore: avoid_print
    print(
      'PREVIEW states ${states.length}, duration ${states.last.durationMs} ms, '
      'max position ${played.isEmpty ? -1 : played.reduce((a, b) => a > b ? a : b)} ms, errors $errors',
    );
    expect(errors, isEmpty);
    expect(states.last.durationMs, closeTo(expectedMs, 5));
    expect(played, isNotEmpty);
    expect(played.reduce((a, b) => a > b ? a : b), greaterThan(5000));

    await engine.seekTo(26000); // inside the third clip
    await Future<void>.delayed(const Duration(seconds: 2));
    // ignore: avoid_print
    print('PREVIEW after seek ${states.last.positionMs} ms ended ${states.last.ended}');
    expect(states.last.positionMs, greaterThanOrEqualTo(26000));
    await engine.pause();
    await s1.cancel();
    await s2.cancel();
    await engine.disposePreview();

    // ---- Export ----
    final out = '$_dir/out/export.mp4';
    var last = 0.0;
    final sw = Stopwatch()..start();
    await engine.exportPlan(jsonEncode(plan.json), out, onProgress: (p) => last = p);
    sw.stop();
    final bytes = File(out).lengthSync();
    // ignore: avoid_print
    print(
      'EXPORT ${sw.elapsedMilliseconds} ms, $bytes bytes, last progress $last, expected ${plan.durationS.toStringAsFixed(3)} s',
    );
    expect(bytes, greaterThan(100000));

    // `flutter test` uninstalls the app when it ends, so give the runner time to pull the file.
    // ignore: avoid_print
    print('EXPORT_DONE');
    final pulled = File('$_dir/pulled');
    for (var i = 0; i < 120 && !pulled.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
