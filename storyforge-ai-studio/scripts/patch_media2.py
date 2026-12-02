"""Dart side of user media and volume: settings, plan, controller, preview geometry."""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
M = "mobile/lib/features"


def rd(rel):
    return (ROOT / rel).read_text(encoding="utf-8").replace("\r\n", "\n")


def wr(rel, s):
    (ROOT / rel).write_text(s, encoding="utf-8", newline="\n")
    print("ok", rel)


def sub(rel, old, new):
    s = rd(rel)
    if new in s:
        print("already", rel)
        return
    if s.count(old) != 1:
        raise SystemExit(f"{rel}: {s.count(old)} matches for {old[:90]!r}")
    wr(rel, s.replace(old, new))


# ---------------------------------------------------------------- settings
S = f"{M}/edit/edit_settings.dart"
sub(S, "import 'package:flutter/foundation.dart';\n", "import 'package:flutter/foundation.dart';\n\nimport 'user_media.dart';\n")
sub(S, "    this.dubLanguage,\n  });", "    this.dubLanguage,\n    this.voiceVolume = 1.0,\n    this.userMedia = const [],\n  });")
sub(
    S,
    "      dubLanguage: j['dub_language'] as String?,\n",
    "      dubLanguage: j['dub_language'] as String?,\n"
    "      voiceVolume: (j['voice_volume'] as num?)?.toDouble() ?? d.voiceVolume,\n"
    "      userMedia: [for (final m in (j['user_media'] as List? ?? const [])) UserMedia.fromJson((m as Map).cast())],\n",
)
sub(
    S,
    "  final String? dubLanguage;\n",
    "  final String? dubLanguage;\n\n"
    "  /// Volume of the speech and the video's own sound: 0 = silent, 1 = as recorded, up to 2.\n"
    "  final double voiceVolume;\n\n"
    "  /// Pictures, GIFs and videos the user added over the edit.\n"
    "  final List<UserMedia> userMedia;\n",
)
sub(
    S,
    "    Map<String, ImagePick>? imagePicks,\n  }) => EditSettings(\n    dubLanguage: dubLanguage,",
    "    Map<String, ImagePick>? imagePicks,\n    double? voiceVolume,\n    List<UserMedia>? userMedia,\n  }) => EditSettings(\n    dubLanguage: dubLanguage,\n"
    "    voiceVolume: voiceVolume ?? this.voiceVolume,\n    userMedia: userMedia ?? this.userMedia,",
)
sub(S, "    'dub_language': dubLanguage,\n", "    'dub_language': dubLanguage,\n    'voice_volume': voiceVolume,\n    'user_media': [for (final m in userMedia) m.toJson()],\n")

# ---------------------------------------------------------------- plan
R = f"{M}/editor/render_plan.dart"
sub(R, "    this.fadeMs = 15,\n  });", "    this.fadeMs = 15,\n    this.voiceVolume = 1.0,\n  });")
sub(R, "  final int fadeMs;\n\n  bool on(String key)", "  final int fadeMs;\n\n  /// Volume of the speech and the video's own sound (1 = as recorded).\n  final double voiceVolume;\n\n  bool on(String key)")
sub(
    R,
    "class CropRect {",
    '''/// A picture, GIF or video added by the user, ready for the plan. [srcStart] is a moment of
/// [clipId]; the plan places it at that moment on the output timeline.
class PlanMedia {
  const PlanMedia({
    required this.id,
    required this.kind,
    required this.path,
    required this.clipId,
    required this.srcStart,
    required this.duration,
    required this.layout,
    required this.x,
    required this.y,
    required this.scale,
    required this.srcW,
    required this.srcH,
    this.crop,
    this.volume = 1,
    this.muted = false,
    this.hasAudio = false,
    this.srcDuration = 0,
  });

  final String id;

  /// image | gif | video
  final String kind;
  final String path;
  final String clipId;
  final double srcStart;
  final double duration;

  /// full | card
  final String layout;
  final double x, y, scale;
  final int srcW, srcH;
  final CropRect? crop;
  final double volume;
  final bool muted;
  final bool hasAudio;
  final double srcDuration;
}

/// Size in pixels of an overlay box before the user's pinch scale: full screen covers the frame
/// (what sticks out is cropped), a tile is at most 60% of the width and 40% of the height.
/// Mirrors `overlayBox` in PlanComposition's Plan.kt.
(double, double) overlayBox(String layout, double aspect, double w, double h) {
  final a = aspect.clamp(0.05, 20.0).toDouble();
  if (layout == 'full') return a >= w / h ? (h * a, h) : (w, w / a);
  final bw = math.min(0.6 * w, 0.4 * h * a);
  return (bw, bw / a);
}

class CropRect {''',
)
sub(R, "  PlanSettings settings = const PlanSettings(),\n}) {", "  PlanSettings settings = const PlanSettings(),\n  List<PlanMedia> media = const [],\n}) {")
sub(R, "  final json = _toJson(projectId, clips, suggestions, settings, timeline);", "  final json = _toJson(projectId, clips, suggestions, settings, timeline, media);")
sub(R, "  PlanSettings st,\n  OutputTimeline tl,\n) {", "  PlanSettings st,\n  OutputTimeline tl,\n  List<PlanMedia> media,\n) {")
sub(R, "      'fade_ms': st.fadeMs,\n", "      'fade_ms': st.fadeMs,\n      'volume': _r(st.voiceVolume),\n")
sub(
    R,
    "    'overlays': {'subtitles': overlays('subtitle'), 'captions': overlays('caption'), 'images': overlays('image')},",
    "    'overlays': {\n      'subtitles': overlays('subtitle'),\n      'captions': overlays('caption'),\n      'images': images,\n      'videos': videos,\n    },",
)
sub(
    R,
    "  final speech = <List<double>>[];\n  for (final e in st.speechByClip.entries) {",
    '''  // Media added by the user: placed at the output time of the moment they are anchored to, for the
  // time chosen (never split by a cut: a video must play in one piece).
  final images = overlays('image');
  final videos = <Map<String, Object?>>[];
  for (final m in media) {
    final start = tl.timeOf(m.clipId, m.srcStart);
    if (start == null) continue;
    final end = math.min(start + m.duration, tl.durationS);
    if (end - start < 0.3) continue;
    final item = <String, Object?>{'id': m.id, 'suggestion_id': m.id, 'start': _r(start), 'end': _r(end)};
    if (m.kind == 'video') {
      videos.add({
        ...item,
        'payload': {
          'path': m.path,
          'layout': m.layout,
          'x': _r(m.x),
          'y': _r(m.y),
          'scale': _r(m.scale),
          if (m.crop != null) 'crop': m.crop!.toJson(),
          'volume': _r(m.volume),
          'muted': m.muted,
          'has_audio': m.hasAudio,
          'src_w': m.srcW,
          'src_h': m.srcH,
          'src_duration_s': _r(m.srcDuration),
        },
      });
    } else {
      images.add({
        ...item,
        'payload': {
          'path': m.path,
          'layout': m.layout,
          'x': _r(m.x),
          'y': _r(m.y),
          'scale': _r(m.scale),
          if (m.kind == 'gif') 'gif': true,
        },
      });
    }
  }
  images.sort((a, b) => (a['start']! as double).compareTo(b['start']! as double));
  videos.sort((a, b) => (a['start']! as double).compareTo(b['start']! as double));

  final speech = <List<double>>[];
  for (final e in st.speechByClip.entries) {''',
)

# ---------------------------------------------------------------- controller
C = f"{M}/edit/edit_controller.dart"
sub(C, "import 'suggestions.dart';\n", "import 'suggestions.dart';\nimport 'user_media.dart';\n")
sub(C, "      suggestions: suggestions,\n      settings: PlanSettings(\n", "      suggestions: suggestions,\n      media: [\n        for (final m in s.userMedia)\n          PlanMedia(\n            id: m.id,\n            kind: m.kind.name,\n            path: m.path,\n            clipId: m.clipId,\n            srcStart: m.clipStart,\n            duration: m.duration,\n            layout: m.layout,\n            x: m.x,\n            y: m.y,\n            scale: m.scale,\n            srcW: m.srcW,\n            srcH: m.srcH,\n            crop: m.crop,\n            volume: m.volume,\n            muted: m.muted,\n            hasAudio: m.hasAudio,\n            srcDuration: m.srcDuration,\n          ),\n      ],\n      settings: PlanSettings(\n        voiceVolume: s.voiceVolume,\n")
sub(
    C,
    "  void placeImage(String momentId, double x, double y, double scale) => update(",
    "  void placeImage(String momentId, double x, double y, double scale) => momentId.startsWith('um:')\n      ? updateMedia(momentId, (m) => m.copyWith(x: x, y: y, scale: scale))\n      : update(",
)
sub(
    C,
    "  void undo() {",
    '''  // ---- Media the user added (pictures, GIFs, videos) ----

  /// The clip and clip second playing at output time [t]: where an added item is anchored, so it
  /// keeps its moment when cuts change.
  ({String clipId, double src})? anchorAt(double t) {
    final segs = state.plan?.timeline.segments ?? const <PlanSegment>[];
    if (segs.isEmpty) return null;
    for (final s in segs) {
      if (t >= s.outStart && t < s.outEnd) return (clipId: s.clipId, src: s.srcStart + (t - s.outStart));
    }
    final last = segs.last;
    return t < segs.first.outStart ? (clipId: segs.first.clipId, src: segs.first.srcStart) : (clipId: last.clipId, src: last.srcEnd);
  }

  /// Output second at which [m] appears now (null while its moment is cut out).
  double? outputStartOf(UserMedia m) => state.plan?.timeline.timeOf(m.clipId, m.clipStart);

  /// Adds [m] so that it appears at output second [at]. Returns its id, or null with no clips.
  String? addMedia(UserMedia Function(String clipId, double clipStart) make, double at) {
    final a = anchorAt(at);
    if (a == null) return null;
    final m = make(a.clipId, a.src);
    update((s) => s.copyWith(userMedia: [...s.userMedia, m]));
    return m.id;
  }

  void updateMedia(String id, UserMedia Function(UserMedia m) change, {String? coalesce}) => update(
    (s) => s.copyWith(userMedia: [for (final m in s.userMedia) m.id == id ? change(m) : m]),
    coalesce: coalesce,
  );

  void removeMedia(String id) => update((s) => s.copyWith(userMedia: [for (final m in s.userMedia) if (m.id != id) m]));

  /// Moves [id] to output second [t].
  void moveMediaTo(String id, double t) {
    final a = anchorAt(t);
    if (a != null) updateMedia(id, (m) => m.copyWith(clipId: a.clipId, clipStart: a.src), coalesce: 'media-start:$id');
  }

  void undo() {''',
)

# ---------------------------------------------------------------- preview geometry for videos
P = f"{M}/edit/image_overlay_preview.dart"
sub(P, "    required this.scale,\n  });\n\n  /// The image moment (suggestion) id.", "    required this.scale,\n    this.video = false,\n    this.aspect = 1,\n  });\n\n  /// A video the user added: the engine draws it, this only gives it a grab handle.\n  final bool video;\n\n  /// Width / height of what is shown (videos).\n  final double aspect;\n\n  /// The image moment (suggestion) id.")
s = rd(P)
a = s.index("/// The pictures in [plan], in output time.")
b = s.index("/// Limits for a picture's placement.")
s = (
    s[:a]
    + '''/// The pictures and videos in [plan], in output time.
List<PreviewImage> previewImages(RenderPlan plan) {
  final o = (plan.json['overlays'] as Map?) ?? const {};
  final out = <PreviewImage>[];
  for (final e in (o['images'] as List?) ?? const []) {
    final p = (e as Map)['payload'];
    if (p is! Map || p['path'] is! String) continue;
    out.add(
      PreviewImage(
        id: e['suggestion_id'] as String,
        start: (e['start'] as num).toDouble(),
        end: (e['end'] as num).toDouble(),
        path: p['path'] as String,
        card: p['layout'] == 'card',
        x: (p['x'] as num?)?.toDouble() ?? 0.5,
        y: (p['y'] as num?)?.toDouble() ?? (p['layout'] == 'card' ? 0.36 : 0.5),
        scale: (p['scale'] as num?)?.toDouble() ?? 1,
      ),
    );
  }
  for (final e in (o['videos'] as List?) ?? const []) {
    final p = (e as Map)['payload'];
    if (p is! Map || p['path'] is! String) continue;
    final c = p['crop'];
    final w = ((p['src_w'] as num?) ?? 1) * ((c is Map ? c['w'] as num? : null) ?? 1);
    final h = ((p['src_h'] as num?) ?? 1) * ((c is Map ? c['h'] as num? : null) ?? 1);
    out.add(
      PreviewImage(
        id: e['suggestion_id'] as String,
        start: (e['start'] as num).toDouble(),
        end: (e['end'] as num).toDouble(),
        path: p['path'] as String,
        card: p['layout'] == 'card',
        x: (p['x'] as num?)?.toDouble() ?? 0.5,
        y: (p['y'] as num?)?.toDouble() ?? 0.5,
        scale: (p['scale'] as num?)?.toDouble() ?? 1,
        video: true,
        aspect: h <= 0 ? 1 : w / h,
      ),
    );
  }
  return out;
}

'''
    + s[b:]
)
wr(P, s)
sub(
    P,
    "        late final double boxW, boxH, s;\n        late final Widget content;\n        final dpr = MediaQuery.devicePixelRatioOf(context);\n        if (img.card) {",
    "        late final double boxW, boxH, s;\n        late final Widget content;\n        final dpr = MediaQuery.devicePixelRatioOf(context);\n        if (img.video) {\n          // The engine draws the video; this is only its handle: same box, same place.\n          final (bw, bh) = overlayBox(img.card ? 'card' : 'full', img.aspect, w, h);\n          boxW = bw;\n          boxH = bh;\n          s = place.scale;\n          content = const SizedBox.expand();\n        } else if (img.card) {",
)
