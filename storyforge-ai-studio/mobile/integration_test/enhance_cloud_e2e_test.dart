// On a real device against the dev stack (adb reverse tcp:8000 tcp:8000): the phone cuts a real
// clip's picture, the server sharpens it with the real model, the phone downloads it and exports
// the edit with the AI picture and the original sound. Run with scripts\run-enhance-e2e.ps1,
// which checks frame alignment (sync) on the computer.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_engine/media_engine.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';
import 'package:storyforge_mobile/features/enhance/enhance_api.dart';

const _dir = '/data/user/0/dev.storyforge.storyforge_mobile/files/b1';
const _base = 'http://127.0.0.1:8000';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('cut -> cloud AI -> download -> export in sync', (tester) async {
    final ready = File('$_dir/ready');
    for (var i = 0; i < 300 && !ready.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    expect(ready.existsSync(), isTrue, reason: 'clip was not copied in');
    final engine = MediaEngine();
    final info = await engine.probe('$_dir/wa.mp4');

    // 1. Lossless, sound-free cut of the part "used" (2.3..3.0 s).
    final cut = await engine.cutVideoTrack('$_dir/wa.mp4', startMs: 2300, endMs: 3000, outPath: '$_dir/out/cut.mp4');
    // ignore: avoid_print
    print('CUT start ${cut.startUs} us, ${cut.durationMs} ms, ${cut.frames} frames, ${cut.bytes} bytes');
    expect(cut.startMs, lessThanOrEqualTo(2300));
    expect(cut.frames, greaterThan(5));

    // 2. Server: real model on the dev GPU service (CPU here: slow).
    final dio = Dio();
    final token =
        (await dio.post(
              '$_base/api/v1/auth/dev-login',
              data: {'email': 'e2e-enhance@example.com'},
            )).data['access_token']
            as String;
    final api = EnhanceApi(baseUrl: _base, token: () => token);
    final job = await api.create(
      projectId: 'e2e',
      clipId: 'c1',
      durationS: cut.durationMs / 1000 + 0.1,
      videoBytes: cut.bytes,
      outW: 1080,
      outH: 1920,
      strength: 'natural',
    );
    await api.upload(job.uploadUrl!, cut.path);
    await api.start(job.id);
    final sw = Stopwatch()..start();
    var j = await api.get(job.id);
    while (!j.isDone && sw.elapsed < const Duration(minutes: 45)) {
      await Future<void>.delayed(const Duration(seconds: 10));
      j = await api.get(job.id);
    }
    // ignore: avoid_print
    print('JOB ${j.status} in ${sw.elapsed.inSeconds} s: ${j.message}');
    expect(j.status, 'completed');
    final ai = '$_dir/out/ai.mp4';
    await api.download(j.resultUrl!, ai);
    expect(File(ai).lengthSync(), j.resultBytes);
    await api.delete(job.id);

    // 3. The same edit twice: original picture, then the AI picture (sound: the original both times).
    final aiInfo = await engine.probe(ai);
    // ignore: avoid_print
    print('AI ${aiInfo.width}x${aiInfo.height} rot ${aiInfo.rotation} ${aiInfo.durationMs} ms');
    RenderPlan plan({String? videoUri}) => buildRenderPlan(
      projectId: 'e2e',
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
          videoUri: videoUri,
          videoOffsetS: cut.startUs / 1e6,
          videoDurationS: aiInfo.durationMs / 1000,
        ),
      ],
      suggestions: [
        PlanSuggestion(id: 'a', kind: 'cut.silence', clipId: 'c1', start: 0, end: 2.35, status: 'on'),
        PlanSuggestion(
          id: 'b',
          kind: 'cut.silence',
          clipId: 'c1',
          start: 2.95,
          end: info.durationMs / 1000,
          status: 'on',
        ),
      ],
      settings: const PlanSettings(switches: {'cuts': true}, lightPreset: 'off'),
    );
    await engine.exportPlan(jsonEncode(plan().json), '$_dir/out/orig_export.mp4');
    await engine.exportPlan(jsonEncode(plan(videoUri: ai).json), '$_dir/out/ai_export.mp4');
    // ignore: avoid_print
    print('EXPORTS_DONE');
    final pulled = File('$_dir/pulled');
    for (var i = 0; i < 180 && !pulled.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }, timeout: const Timeout(Duration(minutes: 60)));
}
