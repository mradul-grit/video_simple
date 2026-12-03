// On a real device: photos as clips (imported, first in the timeline, with silence under them)
// and the "Video" format, which keeps the clips' own size and shape. Run with:
//   scripts\run-device-test.ps1 -Test integration_test/photos_formats_smoke_test.dart -Shot PHOTO_PREVIEW,PHOTO_EXPORT
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_engine/media_engine.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';
import 'package:storyforge_mobile/features/projects/output_format.dart';

const _dir = '/data/user/0/dev.storyforge.storyforge_mobile/files/b1';

Future<void> _png(String path, int w, int h, Color color) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = color);
  c.drawCircle(Offset(w / 2, h / 2), h / 4, Paint()..color = Colors.white);
  final img = await rec.endRecording().toImage(w, h);
  await File(path).writeAsBytes((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
}

Future<(int, int, int)> _sample(String jpg, double fx, double fy) async {
  final img = (await (await ui.instantiateImageCodec(await File(jpg).readAsBytes())).getNextFrame()).image;
  final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final o = ((img.height * fy).round() * img.width + (img.width * fx).round()) * 4;
  return (data.getUint8(o), data.getUint8(o + 1), data.getUint8(o + 2));
}

Future<void> _shot(String marker) async {
  // ignore: avoid_print
  print(marker);
  final f = File('$_dir/shot_$marker');
  for (var i = 0; i < 60 && !f.existsSync(); i++) {
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}

PlanClip _clip(String id, ClipInfo i) => PlanClip(
  id: id,
  uri: i.uri,
  durationS: i.durationMs / 1000,
  width: i.width,
  height: i.height,
  rotation: i.rotation,
  fps: i.fps,
  hasAudio: i.hasAudio,
  isHdr: i.isHdr,
  isImage: i.isImage ?? false,
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  (WidgetsBinding.instance as LiveTestWidgetsFlutterBinding).framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('photos as clips and the uncropped Video format', (tester) async {
    final ready = File('$_dir/ready');
    for (var i = 0; i < 180 && !ready.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    expect(ready.existsSync(), isTrue, reason: 'clips were not copied in');
    final engine = MediaEngine();

    // ---- Import: a big photo is stored upright and smaller ----
    await _png('$_dir/green_src.png', 3000, 2000, const Color(0xFF2E9E44));
    final photo = await engine.importPhoto('$_dir/green_src.png', '$_dir/photos/green.jpg', maxSize: 2560);
    // ignore: avoid_print
    print('PHOTO ${photo.width}x${photo.height} image ${photo.isImage} ${photo.durationMs} ms ${photo.uri}');
    expect(photo.isImage, isTrue);
    expect(photo.width, 2560);
    expect(photo.height, 1706);
    expect(photo.hasAudio, isFalse);
    final thumb = await engine.thumbnails(photo.uri, outDir: '$_dir/photos/thumb', maxSize: 360);
    expect(thumb, hasLength(1));

    final video = await engine.probe('$_dir/long.mp4');
    final v = _clip('v', video);

    // ---- "Video" format: photo first, then 6 s of video; the export keeps the video's shape ----
    final clips = [_clip('ph', photo), v];
    final size = outputSize('original', [
      for (final c in clips)
        (size: (width: c.displayWidth.round(), height: c.displayHeight.round()), isImage: c.isImage),
    ]);
    final plan = buildRenderPlan(
      projectId: 'fmt',
      clips: clips,
      suggestions: [
        PlanSuggestion(id: 'end', kind: 'cut.silence', clipId: 'v', start: 6, end: v.durationS, status: 'on'),
      ],
      settings: PlanSettings(width: size.width, height: size.height, reframe: false, autoZoom: false),
    );
    // ignore: avoid_print
    print('PLAN ${size.width}x${size.height} (video ${v.displayWidth}x${v.displayHeight}), ${plan.durationS} s');

    final errors = <String>[];
    final sub = engine.previewErrors.listen(errors.add);
    final aspect = size.width / size.height;
    final texture = await engine.createPreview(
      width: aspect >= 1 ? 960 : (960 * aspect).round() ~/ 2 * 2,
      height: aspect >= 1 ? (960 / aspect).round() ~/ 2 * 2 : 960,
    );
    await engine.setPlan(jsonEncode(plan.json), keepPosition: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Center(child: AspectRatio(aspectRatio: aspect, child: Texture(textureId: texture))),
        ),
      ),
    );
    await engine.play();
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    await engine.pause();
    await _shot('PHOTO_PREVIEW');
    // ignore: avoid_print
    print('PREVIEW errors $errors');
    expect(errors, isEmpty);
    await sub.cancel();
    await engine.disposePreview();

    final out = '$_dir/out/fmt.mp4';
    await engine.exportPlan(jsonEncode(plan.json), out);
    final res = await engine.probe(out);
    final thumbs = await engine.thumbnails(out, outDir: '$_dir/out/fmt_thumbs', count: 9, maxSize: 540);
    final onPhoto = await _sample(thumbs[1], 0.1, 0.5); // 1.5 s: photo (green beside the circle)
    final onVideo = await _sample(thumbs[6], 0.1, 0.5); // 6.5 s: the video
    // ignore: avoid_print
    print(
      'EXPORT ${res.width}x${res.height} rot ${res.rotation} ${res.durationMs} ms audio ${res.hasAudio}; '
      'photo $onPhoto video $onVideo',
    );
    final shown = res.rotation % 180 == 90 ? (res.height, res.width) : (res.width, res.height);
    expect(shown, (size.width, size.height), reason: 'the video keeps its own size');
    expect(res.durationMs, closeTo(9000, 150));
    expect(res.hasAudio, isTrue, reason: 'silence under the photo, then the voice');
    bool green((int, int, int) c) => c.$2 > 120 && c.$1 < 90 && c.$3 < 110;
    expect(green(onPhoto), isTrue);
    expect(green(onVideo), isFalse);

    // ---- A landscape photo alone in the "Video" format exports landscape ----
    final land = buildRenderPlan(
      projectId: 'land',
      clips: [_clip('ph', photo)],
      suggestions: const [],
      settings: const PlanSettings(width: 2560, height: 1706, reframe: false, autoZoom: false),
    );
    final out2 = '$_dir/out/land.mp4';
    await engine.exportPlan(jsonEncode(land.json), out2);
    final res2 = await engine.probe(out2);
    // ignore: avoid_print
    print('LANDSCAPE ${res2.width}x${res2.height} rot ${res2.rotation} ${res2.durationMs} ms');
    final shown2 = res2.rotation % 180 == 90 ? (res2.height, res2.width) : (res2.width, res2.height);
    expect(shown2, (2560, 1706));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Column(
            children: [
              for (final i in [1, 6])
                Expanded(child: Image.memory(Uint8List.fromList(File(thumbs[i]).readAsBytesSync()))),
            ],
          ),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    await _shot('PHOTO_EXPORT');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
