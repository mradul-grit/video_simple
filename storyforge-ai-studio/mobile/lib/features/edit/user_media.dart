import 'package:flutter/foundation.dart';

import '../editor/render_plan.dart' show CropRect;

enum MediaKind { image, gif, video }

/// A picture, GIF or video the user added over the edit (found by search or picked from the
/// phone). It is anchored to a moment of a clip, so it follows the cuts like everything else,
/// and its look (layout, place, size, crop, volume) is saved with the project.
@immutable
class UserMedia {
  const UserMedia({
    required this.id,
    required this.kind,
    required this.path,
    required this.clipId,
    required this.clipStart,
    required this.duration,
    required this.srcW,
    required this.srcH,
    this.title = '',
    this.layout = 'full',
    this.x = 0.5,
    this.y = 0.5,
    this.scale = 1,
    this.crop,
    this.hasAudio = false,
    this.muted = false,
    this.volume = 1,
    this.srcDuration = 0,
  });

  factory UserMedia.fromJson(Map<String, dynamic> j) => UserMedia(
    id: j['id'] as String,
    kind: MediaKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => MediaKind.image),
    path: j['path'] as String,
    clipId: j['clip_id'] as String,
    clipStart: (j['clip_start'] as num).toDouble(),
    duration: (j['duration'] as num).toDouble(),
    srcW: (j['src_w'] as num).toInt(),
    srcH: (j['src_h'] as num).toInt(),
    title: j['title'] as String? ?? '',
    layout: j['layout'] == 'card' ? 'card' : 'full',
    x: (j['x'] as num?)?.toDouble() ?? 0.5,
    y: (j['y'] as num?)?.toDouble() ?? 0.5,
    scale: (j['scale'] as num?)?.toDouble() ?? 1,
    crop:
        j['crop'] is Map
            ? CropRect(
              (j['crop']['x'] as num).toDouble(),
              (j['crop']['y'] as num).toDouble(),
              (j['crop']['w'] as num).toDouble(),
              (j['crop']['h'] as num).toDouble(),
            )
            : null,
    hasAudio: j['has_audio'] as bool? ?? false,
    muted: j['muted'] as bool? ?? false,
    volume: (j['volume'] as num?)?.toDouble() ?? 1,
    srcDuration: (j['src_duration'] as num?)?.toDouble() ?? 0,
  );

  /// `um:<time>`. Never reused, so a deleted item cannot come back with an old look.
  final String id;
  final MediaKind kind;

  /// A file on this phone (inside the project, or a video the user lent us permanently).
  final String path;

  /// The clip moment it is anchored to (clip seconds).
  final String clipId;
  final double clipStart;

  /// How long it stays up, in output seconds.
  final double duration;

  /// Size of the whole source as the viewer sees it.
  final int srcW;
  final int srcH;
  final String title;

  /// "full" fills the frame; "card" is a tile (with rounded corners for pictures).
  final String layout;

  /// Centre as fractions of the frame, and the size from pinching (1 = as laid out).
  final double x;
  final double y;
  final double scale;

  /// Videos: the part of the picture that is shown (fractions of the source), or null = all.
  final CropRect? crop;
  final bool hasAudio;
  final bool muted;

  /// Videos: 0 (silent) to 1 (as recorded).
  final double volume;
  final double srcDuration;

  bool get isVideo => kind == MediaKind.video;
  bool get moved => x != 0.5 || y != 0.5 || scale != 1;

  /// Width / height of what is shown (the crop, for a video).
  double get shownAspect {
    final c = crop;
    final w = srcW * (c?.w ?? 1), h = srcH * (c?.h ?? 1);
    return h <= 0 ? 1 : w / h;
  }

  UserMedia copyWith({
    double? clipStart,
    String? clipId,
    double? duration,
    String? layout,
    double? x,
    double? y,
    double? scale,
    Object? crop = _keep,
    bool? muted,
    double? volume,
  }) => UserMedia(
    id: id,
    kind: kind,
    path: path,
    clipId: clipId ?? this.clipId,
    clipStart: clipStart ?? this.clipStart,
    duration: duration ?? this.duration,
    srcW: srcW,
    srcH: srcH,
    title: title,
    layout: layout ?? this.layout,
    x: x ?? this.x,
    y: y ?? this.y,
    scale: scale ?? this.scale,
    crop: identical(crop, _keep) ? this.crop : crop as CropRect?,
    hasAudio: hasAudio,
    muted: muted ?? this.muted,
    volume: volume ?? this.volume,
    srcDuration: srcDuration,
  );

  /// Back to the layout's own place and size.
  UserMedia resetPlace() => copyWith(x: 0.5, y: 0.5, scale: 1);

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'path': path,
    'clip_id': clipId,
    'clip_start': clipStart,
    'duration': duration,
    'src_w': srcW,
    'src_h': srcH,
    'title': title,
    'layout': layout,
    'x': x,
    'y': y,
    'scale': scale,
    if (crop != null) 'crop': crop!.toJson(),
    'has_audio': hasAudio,
    'muted': muted,
    'volume': volume,
    'src_duration': srcDuration,
  };

  static const _keep = Object();
}

/// Pinch and drag limits: a full-screen item never shrinks below the frame; a tile can go anywhere
/// on screen and from a small thumbnail up to nearly the whole frame.
({double x, double y, double scale}) clampMediaPlacement({
  required bool full,
  required double x,
  required double y,
  required double scale,
}) {
  if (!full) {
    return (
      x: x.clamp(0.05, 0.95).toDouble(),
      y: y.clamp(0.05, 0.95).toDouble(),
      scale: scale.clamp(0.3, 1.8).toDouble(),
    );
  }
  final s = scale.clamp(1.0, 3.0).toDouble();
  final room = (s - 1) / 2;
  return (x: x.clamp(0.5 - room, 0.5 + room).toDouble(), y: y.clamp(0.5 - room, 0.5 + room).toDouble(), scale: s);
}
