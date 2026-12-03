// On a real device: on-phone enhancement (off / natural / strong) and big exports.
// Run with scripts\run-enhance-test.ps1: it pushes real footage, then pulls the exports and
// measures noise, detail and flicker on the computer.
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
  (WidgetsBinding.instance as LiveTestWidgetsFlutterBinding).framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('enhance off / natural / strong, and 2K/4K', (tester) async {
    final ready = File('$_dir/ready');
    for (var i = 0; i < 180 && !ready.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    expect(ready.existsSync(), isTrue, reason: 'files were not copied in');
    final engine = MediaEngine();
    final profile = await engine.deviceProfile();
    // ignore: avoid_print
    print(
      'DEVICE ${profile.model} ram ${profile.ramMb} MB lowRam ${profile.lowRam} sdk ${profile.sdk} '
      '2k ${profile.encodes2k} 4k ${profile.encodes4k} net ${profile.network}',
    );

    Future<PlanClip> clip(String name) async {
      final i = await engine.probe('$_dir/$name.mp4');
      return PlanClip(
        id: name,
        uri: '$_dir/$name.mp4',
        durationS: i.durationMs / 1000,
        width: i.width,
        height: i.height,
        rotation: i.rotation,
        fps: i.fps,
        hasAudio: i.hasAudio,
      );
    }

    RenderPlan plan(PlanClip c, String enhance, {int w = 1080, int h = 1920}) => buildRenderPlan(
      projectId: 'e',
      clips: [c],
      suggestions: const [],
      settings: PlanSettings(width: w, height: h, enhance: enhance, lightPreset: 'off'),
    );

    // ---- Preview with enhancement: the shaders compile and run on this GPU ----
    final real = await clip('real');
    final errors = <String>[];
    final states = <PreviewState>[];
    final s1 = engine.previewErrors.listen(errors.add);
    final s2 = engine.previewState.listen(states.add);
    final texture = await engine.createPreview();
    await engine.setPlan(jsonEncode(plan(real, 'strong').json), keepPosition: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Center(child: AspectRatio(aspectRatio: 9 / 16, child: Texture(textureId: texture))),
        ),
      ),
    );
    await engine.play();
    await Future<void>.delayed(const Duration(seconds: 3));
    await engine.seekTo(1000); // a seek resets the temporal filter
    await Future<void>.delayed(const Duration(seconds: 2));
    await engine.pause();
    final played = states.where((s) => s.playing).map((s) => s.positionMs).toList();
    // ignore: avoid_print
    print('PREVIEW errors $errors last ${played.isEmpty ? -1 : played.last}');
    expect(errors, isEmpty);
    expect(played, isNotEmpty);
    await s1.cancel();
    await s2.cancel();
    await engine.disposePreview();

    // ---- Exports, timed ----
    final synth = await clip('synth');
    for (final c in [real, synth]) {
      for (final level in ['off', 'natural', 'strong']) {
        final sw = Stopwatch()..start();
        await engine.exportPlan(jsonEncode(plan(c, level).json), '$_dir/out/${c.id}_$level.mp4');
        // ignore: avoid_print
        print('EXPORT ${c.id} $level 1080x1920 ${sw.elapsedMilliseconds} ms for ${c.durationS.toStringAsFixed(1)} s');
      }
    }
    for (final (w, h, ok) in [(1440, 2560, profile.encodes2k), (2160, 3840, profile.encodes4k)]) {
      if (!ok) continue;
      final sw = Stopwatch()..start();
      await engine.exportPlan(jsonEncode(plan(real, 'strong', w: w, h: h).json), '$_dir/out/real_strong_$h.mp4');
      // ignore: avoid_print
      print('EXPORT real strong ${w}x$h ${sw.elapsedMilliseconds} ms');
    }
    // ignore: avoid_print
    print('EXPORTS_DONE');

    final pulled = File('$_dir/pulled');
    for (var i = 0; i < 180 && !pulled.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
