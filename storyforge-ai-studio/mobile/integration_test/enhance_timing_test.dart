// On a real device: with the AI picture the edit shows the same frames as with the original at
// every cut, including cuts exactly on a frame time, in the export and in the live preview.
// Run with scripts\run-enhance-timing.ps1: it pushes the clip and an AI picture made from it
// (by the cloud test), then checks the exports frame by frame on the computer.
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

  testWidgets('AI picture: same frames as the original at every cut', (tester) async {
    final ready = File('$_dir/ready');
    for (var i = 0; i < 300 && !ready.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    expect(ready.existsSync(), isTrue, reason: 'files were not copied in');
    final engine = MediaEngine();
    final info = await engine.probe('$_dir/wa.mp4');
    final aiInfo = await engine.probe('$_dir/ai.mp4');
    // The same cut the AI picture was made from (the key frame before 2.3 s).
    final cut = await engine.cutVideoTrack('$_dir/wa.mp4', startMs: 2300, endMs: 3000, outPath: '$_dir/out/cut.mp4');
    // ignore: avoid_print
    print('CUT start ${cut.startUs} us (${cut.startMs} ms), ${cut.frames} frames; AI ${aiInfo.durationMs} ms');

    RenderPlan plan(double from, double to, {bool ai = false, double? offsetS}) => buildRenderPlan(
      projectId: 't',
      clips: [
        PlanClip(
          id: 'c1',
          uri: '$_dir/wa.mp4',
          durationS: info.durationMs / 1000,
          width: info.width,
          height: info.height,
          rotation: info.rotation,
          fps: info.fps,
          hasAudio: info.hasAudio,
          videoUri: ai ? '$_dir/ai.mp4' : null,
          videoOffsetS: offsetS ?? cut.startUs / 1e6,
          videoDurationS: aiInfo.durationMs / 1000,
        ),
      ],
      suggestions: [
        PlanSuggestion(id: 'a', kind: 'cut.silence', clipId: 'c1', start: 0, end: from, status: 'on'),
        PlanSuggestion(
          id: 'b',
          kind: 'cut.silence',
          clipId: 'c1',
          start: to,
          end: info.durationMs / 1000,
          status: 'on',
        ),
      ],
      settings: const PlanSettings(switches: {'cuts': true}, lightPreset: 'off'),
    );

    // ---- Live preview with the AI picture: plays without errors ----
    final errors = <String>[];
    final states = <PreviewState>[];
    final s1 = engine.previewErrors.listen(errors.add);
    final s2 = engine.previewState.listen(states.add);
    final texture = await engine.createPreview();
    await engine.setPlan(jsonEncode(plan(2.4, 2.9, ai: true).json), keepPosition: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Center(child: AspectRatio(aspectRatio: 9 / 16, child: Texture(textureId: texture))),
        ),
      ),
    );
    await engine.play();
    await Future<void>.delayed(const Duration(seconds: 2));
    await engine.seekTo(100);
    await engine.play();
    await Future<void>.delayed(const Duration(seconds: 1));
    await engine.pause();
    final positions = states.map((s) => s.positionMs).toList();
    // ignore: avoid_print
    print(
      'PREVIEW errors $errors positions ${positions.isEmpty ? '-' : '${positions.first}..${positions.reduce((a, b) => a > b ? a : b)}'} duration ${states.isEmpty ? -1 : states.last.durationMs}',
    );
    expect(errors, isEmpty);
    expect(states.any((s) => s.positionMs > 200), isTrue, reason: 'the preview played');
    await s1.cancel();
    await s2.cancel();
    await engine.disposePreview();

    // ---- Exports: the same edit with the original and with the AI picture ----
    // 2.35 s is between frames; 2.4 / 2.9 / 2.5 / 2.8 s are exactly on frames 72 / 87 / 75 / 84;
    // 2.433 / 2.833 s are a third of a millisecond before frames 73 / 85.
    for (final (label, from, to) in const [
      ('between', 2.35, 2.95),
      ('onframe', 2.4, 2.9),
      ('onframe2', 2.5, 2.8),
      ('justafter', 2.433, 2.833),
    ]) {
      await engine.exportPlan(jsonEncode(plan(from, to).json), '$_dir/out/orig_$label.mp4');
      await engine.exportPlan(jsonEncode(plan(from, to, ai: true).json), '$_dir/out/ai_$label.mp4');
    }
    // Control: the earlier millisecond offset drops a frame a third of a millisecond after a cut.
    await engine.exportPlan(jsonEncode(plan(2.433, 2.833).json), '$_dir/out/orig_justafter-msoffset.mp4');
    await engine.exportPlan(
      jsonEncode(plan(2.433, 2.833, ai: true, offsetS: cut.startMs / 1000).json),
      '$_dir/out/ai_justafter-msoffset.mp4',
    );
    // ignore: avoid_print
    print('TIMING_DONE');

    final pulled = File('$_dir/pulled');
    for (var i = 0; i < 180 && !pulled.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
