// On a real device: a video tile and a GIF over the edit, and the volume settings.
// Run with scripts\run-media-test.ps1 (it pushes the test files and checks the audio on the host).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_engine/media_engine.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';

const _dir = '/data/user/0/dev.storyforge.storyforge_mobile/files/b1';

Future<(int, int, int)> _sample(String jpg, double fx, double fy) async {
  final img = (await (await ui.instantiateImageCodec(await File(jpg).readAsBytes())).getNextFrame()).image;
  final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final o =
      (((img.height * fy).round().clamp(0, img.height - 1)) * img.width +
          (img.width * fx).round().clamp(0, img.width - 1)) *
      4;
  return (data.getUint8(o), data.getUint8(o + 1), data.getUint8(o + 2));
}

bool _red((int, int, int) c) => c.$1 > 170 && c.$2 < 90 && c.$3 < 90;
bool _blue((int, int, int) c) => c.$3 > 150 && c.$1 < 90 && c.$2 < 120;
bool _green((int, int, int) c) => c.$2 > 130 && c.$1 < 100 && c.$3 < 100;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  (WidgetsBinding.instance as LiveTestWidgetsFlutterBinding).framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('video tile, GIF and volumes', (tester) async {
    final ready = File('$_dir/ready');
    for (var i = 0; i < 180 && !ready.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    expect(ready.existsSync(), isTrue, reason: 'files were not copied in');
    final engine = MediaEngine();

    final main = await engine.probe('$_dir/long.mp4');
    final red = await engine.probe('$_dir/red.mp4');
    // ignore: avoid_print
    print('PROBE red ${red.width}x${red.height} ${red.durationMs} ms audio ${red.hasAudio}');
    final clip = PlanClip(
      id: 'c1',
      uri: '$_dir/long.mp4',
      durationS: main.durationMs / 1000,
      width: main.width,
      height: main.height,
      rotation: main.rotation,
      fps: main.fps,
      hasAudio: main.hasAudio,
    );

    RenderPlan build({required double voice, required bool muted}) => buildRenderPlan(
      projectId: 'm',
      clips: [clip],
      suggestions: [
        PlanSuggestion(id: 'end', kind: 'cut.silence', clipId: 'c1', start: 14, end: clip.durationS, status: 'on'),
      ],
      settings: PlanSettings(voiceVolume: voice, switches: const {'cuts': true}),
      media: [
        PlanMedia(
          id: 'um:red',
          kind: 'video',
          path: '$_dir/red.mp4',
          clipId: 'c1',
          srcStart: 2,
          duration: 4,
          layout: 'card',
          x: 0.5,
          y: 0.75,
          scale: 1,
          srcW: red.width,
          srcH: red.height,
          volume: 1,
          muted: muted,
          hasAudio: red.hasAudio,
          srcDuration: red.durationMs / 1000,
        ),
        const PlanMedia(
          id: 'um:gif',
          kind: 'gif',
          path: '$_dir/bg.gif',
          clipId: 'c1',
          srcStart: 8,
          duration: 4,
          layout: 'full',
          x: 0.5,
          y: 0.5,
          scale: 1,
          srcW: 320,
          srcH: 240,
        ),
      ],
    );

    // ---- Preview with a video layer: plays without errors ----
    final planA = build(voice: 0, muted: false);
    final errors = <String>[];
    final states = <PreviewState>[];
    final s1 = engine.previewErrors.listen(errors.add);
    final s2 = engine.previewState.listen(states.add);
    final texture = await engine.createPreview();
    await engine.setPlan(jsonEncode(planA.json), keepPosition: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Center(child: AspectRatio(aspectRatio: 9 / 16, child: Texture(textureId: texture))),
        ),
      ),
    );
    await engine.seekTo(3000);
    await engine.play();
    await Future<void>.delayed(const Duration(seconds: 3));
    await engine.pause();
    final played = states.where((s) => s.playing).map((s) => s.positionMs).toList();
    // ignore: avoid_print
    print('PREVIEW errors $errors positions ${played.isEmpty ? -1 : played.last} duration ${states.last.durationMs}');
    expect(errors, isEmpty);
    expect(played, isNotEmpty);
    await s1.cancel();
    await s2.cancel();
    await engine.disposePreview();

    // ---- Export A: speech muted (volume 0), overlay video with its sound ----
    final outA = '$_dir/out/mA.mp4';
    await engine.exportPlan(jsonEncode(planA.json), outA);
    final thumbs = await engine.thumbnails(outA, outDir: '$_dir/out/mA_thumbs', count: 14, maxSize: 540);
    // Output is 1080x1920: the tile is 648x364 px around (0.5, 0.75).
    final centre = await _sample(thumbs[3], 0.5, 0.75); // 3.5 s
    final inside = await _sample(thumbs[3], 0.74, 0.75); // 0.24 of the width right of centre: inside
    final outside = await _sample(thumbs[3], 0.88, 0.75); // 0.38: outside the tile
    final above = await _sample(thumbs[3], 0.5, 0.3);
    final before = await _sample(thumbs[0], 0.5, 0.75); // 0.5 s: not yet
    final after = await _sample(thumbs[7], 0.5, 0.75); // 7.5 s: gone
    final gifBlue = await _sample(thumbs[8], 0.5, 0.5); // 8.5 s
    final gifGreen = await _sample(thumbs[9], 0.5, 0.5); // 9.5 s
    // ignore: avoid_print
    print(
      'PIXELS centre $centre inside $inside outside $outside above $above before $before after $after gif $gifBlue $gifGreen',
    );
    expect(_red(centre), isTrue, reason: 'the video tile is at its place');
    expect(_red(inside), isTrue, reason: 'the tile is as wide as designed');
    expect(_red(outside), isFalse, reason: 'and no wider');
    expect(_red(above), isFalse, reason: 'the edit shows around it');
    expect(_red(before), isFalse);
    expect(_red(after), isFalse);
    expect(_blue(gifBlue), isTrue, reason: 'GIF first frames are blue');
    expect(_green(gifGreen), isTrue, reason: 'GIF later frames are green: it animates');

    // ---- Export B: the same, overlay muted ----
    await engine.exportPlan(jsonEncode(build(voice: 0, muted: true).json), '$_dir/out/mB.mp4');
    // ignore: avoid_print
    print('EXPORTS_DONE');

    // `flutter test` uninstalls the app when it ends: wait for the runner to pull the files.
    final pulled = File('$_dir/pulled');
    for (var i = 0; i < 120 && !pulled.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }, timeout: const Timeout(Duration(minutes: 12)));
}
