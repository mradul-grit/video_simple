import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';
import 'package:storyforge_mobile/features/projects/clip_importer.dart';
import 'package:storyforge_mobile/features/projects/output_format.dart';

({FrameSize size, bool isImage}) clip(int w, int h, {bool image = false}) => (
  size: (width: w, height: h),
  isImage: image,
);

void main() {
  group('export size', () {
    test('Reel, Short and Story are vertical 1080x1920 whatever the clips are', () {
      for (final p in ['reels', 'shorts', 'story']) {
        expect(outputSize(p, [clip(1920, 1080)]), (width: 1080, height: 1920));
      }
    });

    test('Video keeps the first video\u2019s own size and shape', () {
      expect(outputSize('original', [clip(1920, 1080), clip(1080, 1920)]), (width: 1920, height: 1080));
      expect(outputSize('original', [clip(1080, 1080)]), (width: 1080, height: 1080));
      expect(outputSize('original', [clip(720, 1280)]), (width: 720, height: 1280));
    });

    test('Video: a leading photo does not decide the shape; photos alone do', () {
      expect(outputSize('original', [clip(2560, 1920, image: true), clip(1080, 1920)]), (width: 1080, height: 1920));
      expect(outputSize('original', [clip(2560, 1920, image: true)]), (width: 2560, height: 1920));
    });

    test('Video: odd sizes become even, and anything above 4K is scaled into it', () {
      expect(outputSize('original', [clip(1081, 1921)]), (width: 1080, height: 1920));
      final big = outputSize('original', [clip(7680, 4320)]);
      expect(big, (width: 3840, height: 2160));
      final tall = outputSize('original', [clip(3024, 4032)]);
      expect(tall.width / tall.height, closeTo(3024 / 4032, 0.002));
      expect(tall.height, lessThanOrEqualTo(3840));
      expect(tall.width, lessThanOrEqualTo(2160));
    });

    test('the description says what each format does', () {
      expect(presetDescription('reels'), contains('1080\u00d71920'));
      expect(presetDescription('original'), contains('Nothing is cropped'));
      expect(outputPresets.map((p) => p.$2), contains('Video'));
    });
  });

  test('photos are recognised by their name', () {
    expect(looksLikePhoto('IMG_2041.JPG', 'content://media/external/images/media/12'), isTrue);
    expect(looksLikePhoto('PXL_1.heic', 'content://x'), isTrue);
    expect(looksLikePhoto(null, '/sdcard/DCIM/a.png'), isTrue);
    expect(looksLikePhoto('VID_1.mp4', 'content://media/external/video/media/3'), isFalse);
  });

  test('a photo is one uncut segment of its own length, marked as an image for the engine', () {
    final plan = buildRenderPlan(
      projectId: 'p',
      clips: const [
        PlanClip(id: 'v', uri: '/v.mp4', durationS: 10, width: 1080, height: 1920),
        PlanClip(
          id: 'ph',
          uri: '/photos/ph.jpg',
          durationS: 3,
          width: 2560,
          height: 1920,
          hasAudio: false,
          isImage: true,
        ),
      ],
      suggestions: const [PlanSuggestion(id: 'c', kind: 'cut.silence', clipId: 'v', start: 4, end: 6, status: 'on')],
      settings: const PlanSettings(width: 1080, height: 1920, reframe: false, autoZoom: false),
    );
    final sources = plan.json['sources']! as List;
    expect((sources[1] as Map)['is_image'], isTrue);
    expect((sources[0] as Map).containsKey('is_image'), isFalse);
    final video = (plan.json['video']! as List).cast<Map>();
    expect(video.map((s) => s['clip_id']), ['v', 'v', 'ph']);
    expect(video.last['out_start'], 8.0);
    expect(video.last['out_end'], 11.0);
    // Not cropped: the whole photo, fitted.
    expect(video.last['crop'], {'x': 0.0, 'y': 0.0, 'w': 1.0, 'h': 1.0});
    expect(plan.durationS, 11.0);
  });
}
