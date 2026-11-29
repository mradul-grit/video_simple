// B5 check on a real device: export a short clip, save it to the gallery, open the share sheet.
// Run: scripts\run-device-test.ps1 -Test integration_test/save_share_smoke_test.dart -Shot SHARE_SHEET
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_engine/media_engine.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';

const _dir = '/data/user/0/dev.storyforge.storyforge_mobile/files/b1';

Future<void> _waitFor(String name, {int seconds = 180}) async {
  final f = File('$_dir/$name');
  for (var i = 0; i < seconds && !f.existsSync(); i++) {
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  (WidgetsBinding.instance as LiveTestWidgetsFlutterBinding).framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('save to gallery and share', (tester) async {
    await _waitFor('ready');
    expect(File('$_dir/ready').existsSync(), isTrue, reason: 'clips were not copied in');

    final engine = MediaEngine();
    final info = await engine.probe('$_dir/short.mp4');
    final plan = buildRenderPlan(
      projectId: 'b5',
      clips: [
        PlanClip(
          id: 'c1',
          uri: '$_dir/short.mp4',
          durationS: info.durationMs / 1000,
          width: info.width,
          height: info.height,
          rotation: info.rotation,
          fps: info.fps,
          hasAudio: info.hasAudio,
        ),
      ],
      suggestions: const [],
    );
    final out = await engine.exportPlan(jsonEncode(plan.json), '$_dir/out/b5.mp4');

    final uri = await engine.saveToGallery(out, displayName: 'StoryForge_b5_check');
    // ignore: avoid_print
    print('GALLERY $uri');
    expect(uri, startsWith('content://media/'));

    final reels = await engine.canShareToReels();
    // ignore: avoid_print
    print('REELS_AVAILABLE $reels');

    await engine.shareVideo(uri, title: 'Share your video');
    // ignore: avoid_print
    print('SHARE_SHEET');
    await _waitFor('shot_SHARE_SHEET', seconds: 60);
  }, timeout: const Timeout(Duration(minutes: 6)));
}
