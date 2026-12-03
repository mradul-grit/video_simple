// B1 smoke check on a real device. scripts/b1-copy-clips.ps1 copies two clips into the app's
// internal files dir (files/b1/{long,short}.mp4) via run-as once the test app is running.
// Run: flutter test integration_test/media_engine_smoke_test.dart -d <device>
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_engine/media_engine.dart';

const _dir = '/data/user/0/dev.storyforge.storyforge_mobile/files/b1';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('probe, extract audio and thumbnails on real clips', (tester) async {
    final engine = MediaEngine();
    // `flutter test` reinstalls the app (wiping this folder), so the runner copies the
    // clips in after launch and then creates `ready`.
    final ready = File('$_dir/ready');
    for (var i = 0; i < 180 && !ready.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    expect(ready.existsSync(), isTrue, reason: 'clips were not copied in');
    for (final name in ['short.mp4', 'long.mp4']) {
      final info = await engine.probe('$_dir/$name');
      // ignore: avoid_print
      print(
        'PROBE $name: ${info.durationMs} ms ${info.width}x${info.height} rot ${info.rotation} '
        'fps ${info.fps.toStringAsFixed(2)} audio ${info.hasAudio} hdr ${info.isHdr} '
        'created ${info.createdAtMs == null ? '-' : DateTime.fromMillisecondsSinceEpoch(info.createdAtMs!).toIso8601String()} '
        'size ${info.sizeBytes}',
      );
      expect(info.durationMs, greaterThan(0));
    }

    final out = '$_dir/out/long.m4a';
    var last = 0.0;
    final sw = Stopwatch()..start();
    await engine.extractAudio('$_dir/long.mp4', out, onProgress: (p) => last = p);
    sw.stop();
    final bytes = await File(out).length();
    // ignore: avoid_print
    print('AUDIO ${sw.elapsedMilliseconds} ms, $bytes bytes, last progress $last');
    expect(bytes, greaterThan(0));

    final thumbs = await engine.thumbnails('$_dir/long.mp4', outDir: '$_dir/out/thumbs', count: 4, maxSize: 320);
    // ignore: avoid_print
    print('THUMBS ${thumbs.length}: ${thumbs.map((t) => File(t).lengthSync()).join(', ')} bytes');
    expect(thumbs, hasLength(4));
  }, timeout: const Timeout(Duration(minutes: 10)));
}
