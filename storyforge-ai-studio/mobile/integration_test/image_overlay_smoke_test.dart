// B12 check on a real device: pictures over the video, full screen and as a card, in the live
// preview and burned into the export. Run with:
//   scripts\run-device-test.ps1 -Test integration_test/image_overlay_smoke_test.dart -Shot IMG_FULL,IMG_CARD,EXPORT_FRAMES
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_engine/media_engine.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';

const _dir = '/data/user/0/dev.storyforge.storyforge_mobile/files/b1';

Future<void> _png(String path, int w, int h, Color color) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = color);
  // A white stripe, so the slow zoom is visible in screenshots.
  c.drawRect(Rect.fromLTWH(0, h * 0.45, w.toDouble(), h * 0.1), Paint()..color = Colors.white);
  final img = await rec.endRecording().toImage(w, h);
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  await File(path).writeAsBytes(bytes!.buffer.asUint8List());
}

/// Mean colour of a small square around (fx, fy), fractions of the frame.
Future<(int, int, int)> _sample(String jpg, double fx, double fy) async {
  final codec = await ui.instantiateImageCodec(await File(jpg).readAsBytes());
  final img = (await codec.getNextFrame()).image;
  final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final cx = (img.width * fx).round(), cy = (img.height * fy).round();
  var r = 0, g = 0, b = 0, n = 0;
  for (var y = cy - 3; y <= cy + 3; y++) {
    for (var x = cx - 3; x <= cx + 3; x++) {
      final o = (y * img.width + x) * 4;
      r += data.getUint8(o);
      g += data.getUint8(o + 1);
      b += data.getUint8(o + 2);
      n++;
    }
  }
  return (r ~/ n, g ~/ n, b ~/ n);
}

Future<void> _shot(String marker) async {
  // ignore: avoid_print
  print(marker);
  final f = File('$_dir/shot_$marker');
  for (var i = 0; i < 60 && !f.existsSync(); i++) {
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  (WidgetsBinding.instance as LiveTestWidgetsFlutterBinding).framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('pictures: full screen and card, preview and export', (tester) async {
    final ready = File('$_dir/ready');
    for (var i = 0; i < 180 && !ready.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    expect(ready.existsSync(), isTrue, reason: 'clips were not copied in');

    await _png('$_dir/red.png', 1200, 900, const Color(0xFFE53935));
    await _png('$_dir/blue.png', 1000, 800, const Color(0xFF1E5BE5));

    final engine = MediaEngine();
    final info = await engine.probe('$_dir/long.mp4');
    final clip = PlanClip(
      id: 'c1',
      uri: '$_dir/long.mp4',
      durationS: info.durationMs / 1000,
      width: info.width,
      height: info.height,
      rotation: info.rotation,
      fps: info.fps,
      hasAudio: info.hasAudio,
      isHdr: info.isHdr,
    );
    final plan = buildRenderPlan(
      projectId: 'b12',
      clips: [clip],
      suggestions: [
        PlanSuggestion(id: 'end', kind: 'cut.silence', clipId: 'c1', start: 14, end: clip.durationS, status: 'on'),
        const PlanSuggestion(
          id: 'img_full',
          kind: 'image',
          clipId: 'c1',
          start: 1,
          end: 6,
          status: 'on',
          payload: {'path': '$_dir/red.png', 'layout': 'full'},
        ),
        const PlanSuggestion(
          id: 'img_card',
          kind: 'image',
          clipId: 'c1',
          start: 7,
          end: 12,
          status: 'on',
          // Dragged to the lower left and pinched smaller.
          payload: {'path': '$_dir/blue.png', 'layout': 'card', 'x': 0.3, 'y': 0.62, 'scale': 0.6},
        ),
        const PlanSuggestion(
          id: 'sub',
          kind: 'subtitle',
          clipId: 'c1',
          start: 7,
          end: 12,
          status: 'on',
          // Subtitles dragged to the top right.
          payload: {'text': 'MOVED HERE', 'style': 'boxed', 'x': 0.72, 'y': 0.16, 'scale': 1.2},
        ),
      ],
      settings: const PlanSettings(switches: {'subtitles': true}),
    );
    // ignore: avoid_print
    print('PLAN ${plan.durationS} s, images ${((plan.json['overlays']! as Map)['images'] as List).length}');

    // ---- Preview ----
    final errors = <String>[];
    final sub = engine.previewErrors.listen(errors.add);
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
    await Future<void>.delayed(const Duration(milliseconds: 3500));
    await engine.pause();
    await _shot('IMG_FULL');
    await engine.seekTo(9500);
    await engine.play();
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await engine.pause();
    await _shot('IMG_CARD');
    // ignore: avoid_print
    print('PREVIEW errors $errors');
    expect(errors, isEmpty);
    await sub.cancel();
    await engine.disposePreview();

    // ---- Export ----
    final out = '$_dir/out/b12.mp4';
    final sw = Stopwatch()..start();
    await engine.exportPlan(jsonEncode(plan.json), out);
    sw.stop();
    final thumbs = await engine.thumbnails(out, outDir: '$_dir/out/thumbs', count: 14, maxSize: 540);
    final before = await _sample(thumbs[0], 0.5, 0.3); // 0.5 s: no picture yet
    final full = await _sample(thumbs[3], 0.25, 0.25); // 3.5 s: red covers the frame
    final cardCentre = await _sample(thumbs[9], 0.3, 0.55); // 9.5 s: the card where it was dragged (above its stripe)
    final cardBelow = await _sample(thumbs[9], 0.5, 0.30); // its default place: now the video
    final subtitle = await _sample(thumbs[9], 0.72, 0.16 - 0.035); // the boxed subtitle's dark box
    final subtitleDefault = await _sample(thumbs[9], 0.5, 0.72);
    // ignore: avoid_print
    print(
      'EXPORT ${sw.elapsedMilliseconds} ms; before $before full $full card $cardCentre default $cardBelow '
      'subtitle $subtitle default $subtitleDefault',
    );
    bool red((int, int, int) c) => c.$1 > 170 && c.$2 < 90 && c.$3 < 90;
    bool blue((int, int, int) c) => c.$3 > 170 && c.$1 < 90;
    expect(red(before), isFalse);
    expect(red(full), isTrue, reason: 'full-screen picture in the export');
    expect(blue(cardCentre), isTrue, reason: 'card picture in the export');
    expect(blue(cardBelow), isFalse, reason: 'the card moved away from its default place');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Row(
            children: [
              for (final i in [3, 9])
                Expanded(child: Image.memory(Uint8List.fromList(File(thumbs[i]).readAsBytesSync()))),
            ],
          ),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    await _shot('EXPORT_FRAMES');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
