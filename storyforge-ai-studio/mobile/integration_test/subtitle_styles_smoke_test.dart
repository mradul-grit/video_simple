// Subtitle styles on a real device: every style exported by the native renderer, and the same
// moments drawn by the Flutter preview overlay (transparent PNGs). Run with
// scripts\run-subtitle-styles.ps1: it pulls both and puts preview and export side by side.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_engine/media_engine.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/subtitle_extras.dart';
import 'package:storyforge_mobile/features/edit/subtitle_look.dart';
import 'package:storyforge_mobile/features/edit/subtitle_overlay.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';

const _dir = '/data/user/0/dev.storyforge.storyforge_mobile/files/b1';

/// Output frames compared (30 fps): one word in, mid-typing, a bounce at its biggest, the last
/// word, and a long line that wraps. None falls on the moment a typed letter appears.
const frames = [19, 35, 43, 62, 120];

const _words = [('Make', 0.4, 0.8), ('more', 0.9, 1.3), ('money', 1.4, 1.8), ('today', 1.9, 2.4)];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  (WidgetsBinding.instance as LiveTestWidgetsFlutterBinding).framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('subtitle styles: preview and export', (tester) async {
    final ready = File('$_dir/ready');
    for (var i = 0; i < 180 && !ready.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    expect(ready.existsSync(), isTrue, reason: 'clips were not copied in');
    if (File('$_dir/pulled').existsSync()) File('$_dir/pulled').deleteSync();
    final out = Directory('$_dir/styles')..createSync(recursive: true);
    for (final f in out.listSync()) {
      f.deleteSync(recursive: true);
    }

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
    final text = _words.map((w) => w.$1).join(' ');
    final words = text.split(' ');

    RenderPlan plan(SubtitleStyle? style) {
      final s = EditSettings(subtitleStyle: style ?? SubtitleStyle.highlight);
      final look = resolveLook(s);
      return buildRenderPlan(
        projectId: 'styles',
        clips: [clip],
        suggestions: [
          PlanSuggestion(id: 'end', kind: 'cut.silence', clipId: 'c1', start: 5, end: clip.durationS, status: 'on'),
          PlanSuggestion(
            id: 'sub',
            kind: 'subtitle',
            clipId: 'c1',
            start: 0.3,
            end: 2.7,
            status: style == null ? 'off' : 'on',
            payload: {
              'text': text,
              'words': [
                for (final (t, a, b) in _words) {'t': t, 's': a, 'e': b},
              ],
              'style': s.subtitleStyle.name,
              'x': s.subtitleX,
              'y': s.subtitleY,
              'scale': s.subtitleScale,
              if (look.highlightMode == SubtitleHighlight.keywords) 'keys': keywordIndices(words),
              if (look.emoji && emojiFor(words) != null) 'emoji': emojiFor(words),
              if (look.speaker) 'speaker': 'Priya',
              if (look.speaker) 'speaker_color': speakerPalette.first,
              if (look.bilingual) 'second': 'ज़्यादा पैसे कमाओ आज',
            },
          ),
          // A long line without word times: shown whole, on two lines.
          PlanSuggestion(
            id: 'long',
            kind: 'subtitle',
            clipId: 'c1',
            start: 3.2,
            end: 4.8,
            status: style == null ? 'off' : 'on',
            payload: {
              'text': 'Small habits add up to something really big',
              'style': s.subtitleStyle.name,
              'x': s.subtitleX,
              'y': s.subtitleY,
              'scale': s.subtitleScale,
              if (look.highlightMode == SubtitleHighlight.keywords) 'keys': const [4],
              if (look.speaker) 'speaker': 'Priya',
              if (look.speaker) 'speaker_color': speakerPalette.first,
              if (look.bilingual) 'second': 'छोटी आदतें मिलकर कुछ बड़ा बनाती हैं',
            },
          ),
        ],
        settings: PlanSettings(switches: const {'subtitles': true}, subtitleLook: look.toJson()),
      );
    }

    // ---- Export: the video with no subtitles, then each style ----
    final sw = Stopwatch()..start();
    await engine.exportPlan(jsonEncode(plan(null).json), '${out.path}/base.mp4');
    for (final st in SubtitleStyle.values) {
      await engine.exportPlan(jsonEncode(plan(st).json), '${out.path}/${st.name}.mp4');
    }
    // ignore: avoid_print
    print('EXPORTS ${SubtitleStyle.values.length + 1} in ${sw.elapsedMilliseconds} ms');

    // ---- Preview: the Flutter overlay at the same output times, 1080 x 1920, transparent ----
    final key = GlobalKey();
    for (final st in SubtitleStyle.values) {
      final p = plan(st);
      final chunks = timedChunks(p, {'sub': 'c1', 'long': 'c1'});
      final settings = EditSettings(subtitleStyle: st);
      for (final n in frames) {
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            home: Scaffold(
              backgroundColor: Colors.black,
              body: Center(
                child: RepaintBoundary(
                  key: key,
                  child: SizedBox(
                    width: 360,
                    height: 640,
                    child: SubtitleOverlay(chunks: chunks, positionS: n / 30, settings: settings),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final img = await boundary.toImage(pixelRatio: 3);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        await File('${out.path}/${st.name}_$n.png').writeAsBytes(png!.buffer.asUint8List());
      }
    }
    // ignore: avoid_print
    print('PREVIEWS ${SubtitleStyle.values.length * frames.length}');
    // ignore: avoid_print
    print('STYLES_READY');
    // The app is removed when the test ends: wait until the computer has pulled the files.
    final pulled = File('$_dir/pulled');
    for (var i = 0; i < 600 && !pulled.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
