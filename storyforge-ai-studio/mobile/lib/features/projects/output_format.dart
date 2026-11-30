import 'dart:math' as math;

/// What a project is made for. The first three export vertical 1080x1920 (9:16) and fill the
/// frame; "Video" keeps the clips' own shape and size and never crops.
const outputPresets = <(String, String)>[
  ('reels', 'Instagram Reel'),
  ('shorts', 'YouTube Short'),
  ('story', 'Story'),
  ('original', 'Video'),
];

const originalPreset = 'original';

bool keepsOriginalFrame(String preset) => preset == originalPreset;

String presetDescription(String preset) => keepsOriginalFrame(preset)
    ? 'Exports keep your video\u2019s own size and shape. Nothing is cropped.'
    : 'Exports are vertical 1080\u00d71920 MP4. You publish them yourself.';

/// A clip's size as the viewer sees it.
typedef FrameSize = ({int width, int height});

/// The export size for [preset]. "Video" uses the first video's displayed size (the first clip
/// when there are only photos), rounded to even numbers and kept within 4K (3840x2160 either
/// way round), which phone encoders support.
FrameSize outputSize(String preset, List<({FrameSize size, bool isImage})> clips) {
  if (!keepsOriginalFrame(preset) || clips.isEmpty) return (width: 1080, height: 1920);
  final s = clips.firstWhere((c) => !c.isImage, orElse: () => clips.first).size;
  if (s.width <= 0 || s.height <= 0) return (width: 1080, height: 1920);
  final long = math.max(s.width, s.height), short = math.min(s.width, s.height);
  final scale = math.min(1.0, math.min(3840 / long, 2160 / short));
  int even(double v) => math.max(2, (v / 2).floor() * 2);
  return (width: even(s.width * scale), height: even(s.height * scale));
}
