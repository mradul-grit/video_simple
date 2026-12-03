
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/edit/image_overlay_preview.dart';
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/media_importer.dart';
import 'package:storyforge_mobile/features/edit/user_media.dart';
import 'package:storyforge_mobile/features/edit/video_crop_screen.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';

UserMedia media({
  String id = 'um:1',
  MediaKind kind = MediaKind.video,
  double start = 2,
  double duration = 3,
  String layout = 'card',
  CropRect? crop,
}) => UserMedia(
  id: id,
  kind: kind,
  path: '/p/$id.mp4',
  clipId: 'c1',
  clipStart: start,
  duration: duration,
  srcW: 1920,
  srcH: 1080,
  layout: layout,
  crop: crop,
  hasAudio: true,
  srcDuration: 8,
);

PlanMedia plan(UserMedia m) => PlanMedia(
  id: m.id,
  kind: m.kind.name,
  path: m.path,
  clipId: m.clipId,
  srcStart: m.clipStart,
  duration: m.duration,
  layout: m.layout,
  x: m.x,
  y: m.y,
  scale: m.scale,
  srcW: m.srcW,
  srcH: m.srcH,
  crop: m.crop,
  volume: m.volume,
  muted: m.muted,
  hasAudio: m.hasAudio,
  srcDuration: m.srcDuration,
);

RenderPlan build(List<UserMedia> items, {List<PlanSuggestion> cuts = const [], double volume = 1}) => buildRenderPlan(
  projectId: 'p',
  clips: const [PlanClip(id: 'c1', uri: '/c1.mp4', durationS: 20, width: 1080, height: 1920)],
  suggestions: cuts,
  media: [for (final m in items) plan(m)],
  settings: PlanSettings(voiceVolume: volume, switches: const {'cuts': true}),
);

void main() {
  group('settings', () {
    test('added media and the video volume are saved and restored', () {
      final s = EditSettings(
        voiceVolume: 1.4,
        userMedia: [
          media(crop: const CropRect(.1, .2, .5, .6)).copyWith(muted: true, volume: .3, x: .25, y: .7, scale: 1.3),
        ],
      );
      final back = EditSettings.fromJson(s.toJson());
      expect(back.voiceVolume, 1.4);
      final m = back.userMedia.single;
      expect((m.muted, m.volume, m.x, m.y, m.scale), (true, .3, .25, .7, 1.3));
      expect((m.crop!.x, m.crop!.w), (.1, .5));
      expect(back, s);
    });

    test('an old save without them opens with defaults', () {
      final s = EditSettings.fromJson(const {'cuts': true});
      expect(s.voiceVolume, 1.0);
      expect(s.userMedia, isEmpty);
    });

    test('changing the crop or volume is a change for undo', () {
      final s = EditSettings(userMedia: [media()]);
      expect(s == s.copyWith(voiceVolume: 0.5), isFalse);
      expect(s == s.copyWith(userMedia: [media().copyWith(muted: true)]), isFalse);
    });
  });

  group('plan', () {
    test('voice volume is in the plan', () {
      expect((build([], volume: 0.4).json['voice']! as Map)['volume'], 0.4);
    });

    test('a video is placed at its moment on the output timeline, whole, with its sound settings', () {
      final p = build([media(crop: const CropRect(0, 0, .5, 1)).copyWith(volume: .5)]);
      final v = ((p.json['overlays']! as Map)['videos']! as List).single as Map;
      expect((v['start'], v['end']), (2.0, 5.0));
      final pl = v['payload']! as Map;
      expect(
        (pl['layout'], pl['volume'], pl['muted'], pl['has_audio'], pl['src_w'], pl['src_h']),
        ('card', .5, false, true, 1920, 1080),
      );
      expect((pl['crop']! as Map)['w'], .5);
      expect(((p.json['overlays']! as Map)['images']! as List), isEmpty, reason: 'videos are not pictures');
    });

    test('it follows cuts: a cut before it moves it earlier, and it is never split by a later cut', () {
      final p = build(
        [media(start: 10, duration: 4)],
        cuts: const [
          PlanSuggestion(id: 'a', kind: 'cut.silence', clipId: 'c1', start: 4, end: 6, status: 'on'),
          PlanSuggestion(id: 'b', kind: 'cut.silence', clipId: 'c1', start: 12, end: 13, status: 'on'),
        ],
      );
      final v = ((p.json['overlays']! as Map)['videos']! as List).single as Map;
      expect(v['start'], 8.0, reason: '2 s were cut before it');
      expect(v['end'], 12.0, reason: 'one piece of 4 s, although a cut falls inside it');
    });

    test('a moment that was cut out hides the item, and it never runs past the end', () {
      final cut = build(
        [media(start: 4.5)],
        cuts: const [PlanSuggestion(id: 'a', kind: 'cut.silence', clipId: 'c1', start: 4, end: 20, status: 'on')],
      );
      expect(((cut.json['overlays']! as Map)['videos']! as List), isEmpty);
      final late = build([media(start: 18, duration: 9)]);
      final v = ((late.json['overlays']! as Map)['videos']! as List).single as Map;
      expect(v['end'], late.durationS);
    });

    test('pictures and GIFs join the picture overlays in time order; GIFs are marked', () {
      final p = build([
        media(id: 'um:2', kind: MediaKind.gif, start: 9, layout: 'full'),
        media(id: 'um:1', kind: MediaKind.image, start: 3, layout: 'card'),
      ]);
      final images = ((p.json['overlays']! as Map)['images']! as List).cast<Map>();
      expect(images.map((i) => i['suggestion_id']), ['um:1', 'um:2']);
      expect((images[1]['payload']! as Map)['gif'], isTrue);
      expect((images[0]['payload']! as Map).containsKey('gif'), isFalse);
    });

    test('the preview gets a handle for a video with its cropped shape', () {
      final p = build([media(crop: const CropRect(0, 0, .5, 1))]);
      final v = previewImages(p).single;
      expect(v.video, isTrue);
      expect(v.aspect, closeTo(960 / 1080, 1e-9));
      expect((v.start, v.end), (2.0, 5.0));
    });
  });

  group('geometry', () {
    test('a tile keeps the picture\u2019s shape and stays inside 60% x 40% of the frame', () {
      final (w, h) = overlayBox('card', 16 / 9, 1080, 1920);
      expect(w / h, closeTo(16 / 9, 1e-9));
      expect(w, closeTo(648, 1e-6));
      final (tw, th) = overlayBox('card', 9 / 16, 1080, 1920);
      expect(th, closeTo(768, 1e-6), reason: 'limited by 40% of the height');
      expect(tw / th, closeTo(9 / 16, 1e-9));
    });

    test('full screen covers the frame in both directions', () {
      final (w, h) = overlayBox('full', 16 / 9, 1080, 1920);
      expect(h, 1920);
      expect(w, closeTo(1920 * 16 / 9, 1e-6));
      final (w2, h2) = overlayBox('full', 1 / 3, 1080, 1920);
      expect(w2, 1080);
      expect(h2, closeTo(3240, 1e-6));
    });

    test('pinch limits: full screen never shrinks below the frame, a tile can be small', () {
      expect(clampMediaPlacement(full: true, x: .9, y: .1, scale: .5), (x: .5, y: .5, scale: 1.0));
      expect(clampMediaPlacement(full: false, x: 1.5, y: -1, scale: 0.1), (x: .95, y: .05, scale: .3));
    });
  });

  group('crop', () {
    test('presets make the right shape and stay inside the picture', () {
      const src = 16 / 9;
      for (final p in [CropPreset.square, CropPreset.portrait45, CropPreset.story, CropPreset.wide]) {
        final r = presetCrop(p, srcAspect: src, centre: const Offset2(.5, .5).o);
        expect(r.x, greaterThanOrEqualTo(0));
        expect(r.y, greaterThanOrEqualTo(0));
        expect(r.x + r.w, lessThanOrEqualTo(1 + 1e-9));
        expect(r.y + r.h, lessThanOrEqualTo(1 + 1e-9));
        expect((r.w / r.h) * src, closeTo(p.pixelAspect!, 1e-6), reason: p.label);
      }
      final full = presetCrop(CropPreset.original, srcAspect: src, centre: const Offset2(.5, .5).o);
      expect((full.w, full.h), (1.0, 1.0));
    });

    test('moving a locked crop keeps its shape and cannot leave the picture', () {
      const src = 16 / 9;
      final r = fitCrop(const CropRect(0.9, 0.9, 0.3, 0.3 * 16 / 9 * 1), aspect: 1, srcAspect: src);
      expect((r.w / r.h) * src, closeTo(1, 1e-6));
      expect(r.x + r.w, lessThanOrEqualTo(1 + 1e-9));
      expect(r.y + r.h, lessThanOrEqualTo(1 + 1e-9));
    });

    test('a free crop is never smaller than 10%', () {
      final r = fitCrop(const CropRect(.2, .2, .01, .01), srcAspect: 1.5);
      expect((r.w, r.h), (0.1, 0.1));
    });
  });

  test('files are recognised as video, photo or GIF by name', () {
    expect(kindOfName('clip.MP4'), MediaKind.video);
    expect(kindOfName('a.mov'), MediaKind.video);
    expect(kindOfName('x.gif'), MediaKind.gif);
    expect(kindOfName('IMG_1.HEIC'), MediaKind.image);
    expect(kindOfName('notes.pdf'), isNull);
    expect(kindOfName('content://media/external/video/media/3.mp4?x=1'), MediaKind.video);
  });

  test('moving and pinching an item changes only that item', () {
    final a = media(id: 'um:1'), b = media(id: 'um:2');
    final s = EditSettings(userMedia: [a, b]);
    final moved = [for (final m in s.userMedia) m.id == 'um:2' ? m.copyWith(x: .2, scale: 1.5) : m];
    expect(moved[0].moved, isFalse);
    expect(moved[1].moved, isTrue);
    expect(moved[1].resetPlace().moved, isFalse);
  });
}

/// A tiny helper so the test reads as fractions of the picture.
class Offset2 {
  const Offset2(this.dx, this.dy);
  final double dx, dy;
  Offset get o => Offset(dx, dy);
}
