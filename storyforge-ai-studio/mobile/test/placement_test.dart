import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/image_overlay_preview.dart';
import 'package:storyforge_mobile/features/edit/subtitle_overlay.dart';

/// A 360x640 preview (a 1080x1920 frame at one third).
Future<void> pumpFrame(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: 360, height: 640, child: child))),
    ),
  );
  await tester.pump();
}

Future<String> writePng(int w, int h) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = Colors.blue);
  final img = await rec.endRecording().toImage(w, h);
  final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
  final f = File('${Directory.systemTemp.createTempSync('sf_place_').path}/p.png');
  await f.writeAsBytes(Uint8List.view(bytes.buffer));
  return f.path;
}

void main() {
  group('limits', () {
    test('subtitles stay readable and on screen', () {
      expect(clampSubtitle(x: -1, y: 2, scale: 9), (x: 0.2, y: 0.95, scale: 1.8));
      expect(clampSubtitle(x: 0.5, y: 0.5, scale: 0.1).scale, 0.6);
    });

    test('a full-screen picture always covers the frame; a card can go anywhere', () {
      expect(clampPlacement(card: false, x: 0.9, y: 0.1, scale: 0.5), (x: 0.5, y: 0.5, scale: 1.0));
      expect(clampPlacement(card: false, x: 0.9, y: 0.1, scale: 1.2), (x: 0.6, y: 0.4, scale: 1.2));
      expect(clampPlacement(card: false, x: 0.9, y: 0.1, scale: 2), (x: 0.9, y: 0.1, scale: 2.0));
      expect(clampPlacement(card: true, x: 0.9, y: 0.1, scale: 0.2), (x: 0.9, y: 0.1, scale: 0.35));
    });

    test('the subtitle block narrows near an edge so lines never leave the frame', () {
      final mid = subtitleBlock(0.5, 1080, 1);
      expect(mid.left, 60);
      expect(mid.width, 960);
      final side = subtitleBlock(0.25, 1080, 1);
      expect(side.left, closeTo(60, 0.001));
      expect(side.left + side.width, closeTo(480, 0.001));
    });
  });

  test('placements are saved and restored; a new layout starts from its own place', () {
    const pick = ImagePick(candidateId: 'a', layout: ImageLayout.card);
    final placed = pick.placed(x: 0.3, y: 0.2, scale: 1.4);
    final back = ImagePick.fromJson(placed.toJson());
    expect((back.centreX, back.centreY, back.size), (0.3, 0.2, 1.4));
    expect(back.moved, isTrue);
    expect(pick.centreY, 0.36, reason: 'cards sit below the captions by default');
    expect(placed.copyWith(layout: ImageLayout.full).moved, isFalse);
    expect(placed.resetPlacement().moved, isFalse);

    final s = EditSettings.fromJson(const EditSettings(subtitleX: 0.3, subtitleY: 0.4).toJson());
    expect((s.subtitleX, s.subtitleY), (0.3, 0.4));
  });

  testWidgets('drag the subtitles to move them, pinch to resize; saved when the fingers lift', (tester) async {
    final placed = <(double, double, double)>[];
    var settings = const EditSettings();
    await pumpFrame(
      tester,
      StatefulBuilder(
        builder:
            (context, set) => SubtitleOverlay(
              chunks: const [TimedChunk(0, 5, 'Hello there', [])],
              positionS: 1,
              settings: settings,
              editable: true,
              onPlaced: (x, y, scale) {
                placed.add((x, y, scale));
                set(() => settings = settings.copyWith(subtitleX: x, subtitleY: y, subtitleScale: scale));
              },
            ),
      ),
    );
    final text = find.text('Hello there');
    final before = tester.getRect(text);

    // One finger: 64 px up on a 640 px frame is 0.1 of the height.
    await tester.drag(find.byKey(const Key('subtitle-overlay')), const Offset(36, -64));
    await tester.pump();
    expect(placed, hasLength(1));
    expect(placed.single.$1, closeTo(0.6, 0.01));
    expect(placed.single.$2, closeTo(0.62, 0.01));
    expect(placed.single.$3, 1.0);
    // The block's top follows the finger (lines may re-wrap in the narrower block near an edge).
    final after = tester.getRect(text);
    expect(after.top, closeTo(before.top - 64, 2));
    expect(after.center.dx, closeTo(before.center.dx + 36, 2));

    // Two fingers moving apart: bigger.
    final centre = tester.getCenter(find.byKey(const Key('subtitle-overlay')));
    final a = await tester.startGesture(centre - const Offset(20, 0));
    final b = await tester.startGesture(centre + const Offset(20, 0));
    await tester.pump();
    for (var i = 1; i <= 5; i++) {
      await a.moveTo(centre - Offset(20.0 + 2 * i, 0));
      await b.moveTo(centre + Offset(20.0 + 2 * i, 0));
      await tester.pump();
    }
    await a.up();
    await b.up();
    await tester.pump();
    expect(placed, hasLength(2));
    expect(placed.last.$3, closeTo(1.5, 0.05), reason: 'fingers 40 px apart, then 60 px');
  });

  testWidgets('a card picture follows the finger; a full-screen one only pans once zoomed in', (tester) async {
    // Encoding and decoding pictures need real time, outside the test's fake clock.
    final path = (await tester.runAsync(() => writePng(400, 300)))!;
    final placed = <(String, double, double, double)>[];
    Widget overlay(PreviewImage img) => ImageOverlayPreview(
      images: [img],
      positionS: 2,
      editable: true,
      onPlaced: (id, x, y, s) => placed.add((id, x, y, s)),
    );

    await pumpFrame(
      tester,
      overlay(PreviewImage(id: 'card', start: 0, end: 5, path: path, card: true, x: 0.5, y: 0.36, scale: 1)),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    await tester.drag(find.byKey(const Key('image-overlay-card')), const Offset(-72, 128));
    await tester.pump();
    expect(placed.single.$1, 'card');
    expect(placed.single.$2, closeTo(0.3, 0.01));
    expect(placed.single.$3, closeTo(0.56, 0.01));

    placed.clear();
    await pumpFrame(
      tester,
      overlay(PreviewImage(id: 'full', start: 0, end: 5, path: path, card: false, x: 0.5, y: 0.5, scale: 1)),
    );
    await tester.drag(find.byKey(const Key('image-overlay-full')), const Offset(-100, 100));
    await tester.pump();
    expect(placed, isEmpty, reason: 'at 1x a move would show an edge, so nothing changes');
  });

  testWidgets('nothing to grab when no picture or subtitle is on screen', (tester) async {
    await pumpFrame(
      tester,
      Stack(
        children: [
          ImageOverlayPreview(
            images: const [
              PreviewImage(id: 'i', start: 4, end: 6, path: '/none.png', card: true, x: 0.5, y: 0.36, scale: 1),
            ],
            positionS: 1,
            editable: true,
            onPlaced: (_, _, _, _) {},
          ),
          SubtitleOverlay(
            chunks: const [TimedChunk(4, 5, 'Later', [])],
            positionS: 1,
            settings: const EditSettings(),
            editable: true,
            onPlaced: (_, _, _) {},
          ),
        ],
      ),
    );
    expect(find.byKey(const Key('image-overlay-i')), findsNothing);
    expect(find.byKey(const Key('subtitle-overlay')), findsNothing);
  });
}
