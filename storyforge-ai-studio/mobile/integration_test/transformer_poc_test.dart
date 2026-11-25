// Media3 Transformer proof of concept: export the same edit decisions as the server renderer,
// on the device. Run with:
//   flutter drive --driver=test_driver/integration_test.dart --target=integration_test/transformer_poc_test.dart
// The host serves the sync clip on 127.0.0.1:8765 (reached as 10.0.2.2 from the emulator).
// The result file is read back from the app cache with `adb exec-out run-as`.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:storyforge_mobile/features/editor/caption_layout.dart';

const clipUrl = String.fromEnvironment('SF_POC_CLIP_URL', defaultValue: 'http://10.0.2.2:8765/sync_clip.mp4');

/// The edit, identical to what the server renderer gets (scripts/transformer_poc_compare.py).
const ranges = [
  [0.0, 4.0],
  [6.0, 10.0],
];
const captionText = 'Device export matches the server';
const captionStart = 1.5; // output seconds (inside the first range, so equal to source time)
const captionEnd = 3.5;
const captionScale = 1.25;
const captionY = 0.22;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('storyforge/transformer_poc');

  testWidgets('on-device export with Media3 Transformer', (tester) async {
    final client = HttpClient();
    final input = File('${Directory.systemTemp.path}/sync_clip.mp4');
    try {
      final res = await (await client.getUrl(Uri.parse(clipUrl))).close();
      expect(res.statusCode, 200);
      await res.pipe(input.openWrite());
    } finally {
      client.close();
    }

    final caps = await channel.invokeMethod<Map>('capabilities');
    // ignore: avoid_print
    print('POC_CAPABILITIES=${jsonEncode(caps)}');

    final lines = layoutCaption(captionText, scale: captionScale);
    final geo = captionGeometry(scale: captionScale, positionY: captionY, lines: lines.length);
    // ignore: avoid_print
    print('POC_LINES=${jsonEncode(lines)}');

    final output = '${Directory.systemTemp.path}/poc_export.mp4';
    final results = <Map>[];
    for (var run = 1; run <= 3; run++) {
      final r = await channel.invokeMethod<Map>('export', {
        'input': input.path,
        'output': output.replaceFirst('.mp4', '_$run.mp4'),
        'ranges': ranges,
        'captions': [
          {
            'start': captionStart,
            'end': captionEnd,
            'lines': lines,
            'size': geo.size,
            'first_y': geo.firstY,
            'step': geo.step,
          },
        ],
      });
      results.add({...?r, 'run': run});
      // ignore: avoid_print
      print('POC_EXPORT=${jsonEncode({...?r, 'run': run})}');
    }
    expect(results.every((r) => r['ok'] == true), isTrue, reason: '$results');
  });
}
