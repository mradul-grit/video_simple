import 'dart:math' as math;

import 'package:storyforge_mobile/features/style/style_profile.dart' show TransitionKind;

/// The render plan (manifest v2): everything the native engine needs to preview and export
/// the edit. Edit logic lives here in Dart; native code only executes the plan.
/// Schema: EDIT_MANIFEST.v2.schema.json. Times are seconds; positions are fractions of the frame.

/// A source clip as the planner sees it.
class PlanClip {
  const PlanClip({
    required this.id,
    required this.uri,
    required this.durationS,
    required this.width,
    required this.height,
    this.rotation = 0,
    this.fps = 30,
    this.hasAudio = true,
    this.isHdr = false,
    this.stats,
    this.isImage = false,
    this.videoUri,
    this.videoOffsetS = 0,
    this.videoDurationS = 0,
  });

  final String id;
  final String uri;

  /// The AI-sharpened picture of this clip (video only; the sound stays [uri]'s). It starts at
  /// [videoOffsetS] in the clip.
  final String? videoUri;
  final double videoOffsetS;

  /// Length of the [videoUri] file.
  final double videoDurationS;

  /// Mean brightness and colour (0..1) for auto light; null when not measured yet.
  final ({double luma, double r, double g, double b})? stats;
  final double durationS;
  final int width;
  final int height;
  final int rotation;
  final double fps;
  final bool hasAudio;
  final bool isHdr;

  /// A photo shown for [durationS] (never cut).
  final bool isImage;

  /// Size as the viewer sees it (after rotation).
  double get displayWidth => (rotation % 180 == 90 ? height : width).toDouble();
  double get displayHeight => (rotation % 180 == 90 ? width : height).toDouble();
}

/// One toggle-able item of the suggested edit (see "Suggestion model" in ARCHITECTURE_V2.md).
class PlanSuggestion {
  const PlanSuggestion({
    required this.id,
    required this.kind,
    required this.start,
    required this.end,
    this.clipId,
    this.payload = const {},
    this.status = 'default',
  });

  final String id;

  /// cut.silence, cut.filler, cut.retake, cut.offtopic, cut.trim, zoom.step (a Framing_Change at
  /// [start], no time removed), subtitle, caption, image, ...
  final String kind;
  final String? clipId;

  /// Source-clip seconds.
  final double start;
  final double end;
  final Map<String, Object?> payload;

  /// 'default' follows the category switch; 'on' / 'off' override it.
  final String status;

  /// The category switch this item belongs to: cuts, subtitles, captions, images, music.
  String get category => switch (kind.split('.').first) {
    // Framing changes (zoom.step) follow the cuts switch.
    'cut' || 'zoom' => 'cuts',
    'subtitle' => 'subtitles',
    'caption' => 'captions',
    'image' => 'images',
    final other => other,
  };
}

class MusicChoice {
  const MusicChoice({required this.path, this.volume = 0.25, this.fadeOutS = 2, this.duckDb = -18});

  final String path;

  /// Linear gain 0..1 while nobody speaks.
  final double volume;
  final double fadeOutS;

  /// How far the music drops while speech is playing.
  final double duckDb;
}

class PlanSettings {
  const PlanSettings({
    this.width = 1080,
    this.height = 1920,
    this.fps = 30,
    this.switches = const {},
    this.voiceMode = 'clean',
    this.voiceFiles = const {},
    this.reframe = true,
    this.autoZoom = true,
    this.zoomIn = 1.12,
    this.faces = const {},
    this.music,
    this.lightPreset = 'auto',
    this.lightStrength = 0.6,
    this.speechByClip = const {},
    this.minKeepS = 0.15,
    this.fadeMs = 15,
    this.voiceVolume = 1.0,
    this.enhance = 'off',
    this.subtitleLook,
    this.colourAdjust,
  });

  /// Warmth, contrast and saturation change to apply to every clip (already scaled by its
  /// strength); null or all zero = no adjustment, and the plan has no colour_adjust key.
  final ({double warmth, double contrast, double saturation})? colourAdjust;

  /// On-phone enhancement: off | natural | strong.
  final String enhance;

  /// How subtitles are drawn (SubtitleLook.toJson); null = by style name only (older plans).
  final Map<String, Object?>? subtitleLook;

  final int width;
  final int height;
  final double fps;

  /// Category switches (cuts, subtitles, captions, images, music, light) and cut sub-switches
  /// (cut.silence, cut.filler, cut.retake, cut.offtopic). A missing key means "on" for a
  /// sub-switch and "off" for a category.
  final Map<String, bool> switches;

  /// off | clean | studio. 'off' uses the original audio.
  final String voiceMode;

  /// Cleaned audio per clip id (time-aligned with the clip). Missing = use the clip's own audio.
  final Map<String, String> voiceFiles;

  /// Fill the frame by cropping (true) or fit with bars (false).
  final bool reframe;
  final bool autoZoom;

  /// Zoom factor of the odd segments' punch-in (1.12 = the look the app always had).
  final double zoomIn;

  /// Face centre per clip as fractions of the displayed frame. Default is (0.5, 0.4).
  final Map<String, ({double x, double y})> faces;
  final MusicChoice? music;
  final String lightPreset; // off | auto | ring | soft_left | soft_right
  final double lightStrength; // 0..1

  /// Speech ranges per clip in source seconds, used to duck music.
  final Map<String, List<(double, double)>> speechByClip;

  /// Kept fragments shorter than this are dropped (they would flash by).
  final double minKeepS;
  final int fadeMs;

  /// Volume of the speech and the video's own sound (1 = as recorded).
  final double voiceVolume;

  bool on(String key) => switches[key] ?? false;
}

/// The part of each clip the edit uses (first and last source second of its segments). Takes the\n/// min and max, so the order the segments play in does not matter.
Map<String, ({double start, double end})> usedRanges(RenderPlan plan) {
  final out = <String, ({double start, double end})>{};
  for (final v in (plan.json['video'] as List? ?? const [])) {
    final m = (v as Map).cast<String, dynamic>();
    final id = m['clip_id'] as String;
    final a = (m['src_start'] as num).toDouble(), b = (m['src_end'] as num).toDouble();
    final r = out[id];
    out[id] = r == null ? (start: a, end: b) : (start: math.min(r.start, a), end: math.max(r.end, b));
  }
  return out;
}

/// Whether a suggestion is part of the edit right now.
bool isEnabled(PlanSuggestion s, Map<String, bool> switches) {
  if (s.status == 'on') return true;
  if (s.status == 'off') return false;
  if (!(switches[s.category] ?? false)) return false;
  // Cut sub-switches (cut.silence, ...) default to on when absent.
  return s.category != 'cuts' || (switches[s.kind] ?? true);
}

/// A picture, GIF or video added by the user, ready for the plan. [srcStart] is a moment of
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

class CropRect {
  const CropRect(this.x, this.y, this.w, this.h);

  final double x, y, w, h;

  Map<String, Object?> toJson() => {'x': _r(x), 'y': _r(y), 'w': _r(w), 'h': _r(h)};
}

/// The part of the frame shown in the output, as fractions of the displayed frame.
CropRect cropFor({
  required double displayWidth,
  required double displayHeight,
  required double outAspect,
  double zoom = 1,
  double faceX = 0.5,
  double faceY = 0.4,
  bool reframe = true,
}) {
  var w = 1.0, h = 1.0;
  if (reframe) {
    final src = displayWidth / displayHeight;
    if (src > outAspect) {
      w = outAspect / src;
    } else {
      h = src / outAspect;
    }
  }
  w /= zoom;
  h /= zoom;
  final cx = faceX.clamp(w / 2, 1 - w / 2).toDouble();
  final cy = faceY.clamp(h / 2, 1 - h / 2).toDouble();
  return CropRect(cx - w / 2, cy - h / 2, w, h);
}

class PlanSegment {
  const PlanSegment({
    required this.id,
    required this.clipId,
    required this.srcStart,
    required this.srcEnd,
    required this.outStart,
    required this.crop,
    required this.zoom,
    String? rangeId,
    this.framingChangeOut = false,
  }) : rangeId = rangeId ?? id;

  final String id;

  /// The kept range (`seg_N`) this segment was cut from. Equal to [id] unless the range was split
  /// at a Framing_Change or a Hook_Line edge, in which case [id] is `seg_N@<end in ms>`.
  final String rangeId;

  /// True when the join after this segment is a Framing_Change: the next segment is the same clip
  /// from the same moment, so no time is removed and the sound goes on unbroken.
  final bool framingChangeOut;
  final String clipId;
  final double srcStart;
  final double srcEnd;
  final double outStart;
  final CropRect crop;
  final double zoom;

  double get length => srcEnd - srcStart;
  double get outEnd => outStart + length;
}

typedef OutRange = (double start, double end);

/// Maps source times of a clip to output times, across all cuts.
class OutputTimeline {
  OutputTimeline(this.segments);

  /// In playing order. Usually also clip order, but the Hook_Line run may be moved to the front
  /// (buildRenderPlan's leadSegmentIds), so a clip's segments can play out of source order.
  final List<PlanSegment> segments;

  /// Each clip's segments in source order, which is what [timeOf] walks.
  late final Map<String, List<PlanSegment>> _bySource = () {
    final m = <String, List<PlanSegment>>{};
    for (final s in segments) {
      (m[s.clipId] ??= []).add(s);
    }
    for (final l in m.values) {
      l.sort((a, b) => a.srcStart.compareTo(b.srcStart));
    }
    return m;
  }();

  double get durationS => segments.isEmpty ? 0 : segments.last.outEnd;

  /// Output time of clip time [t]; the next kept moment (in source order) if [t] was cut, null
  /// after the last one.
  double? timeOf(String clipId, double t) {
    for (final s in _bySource[clipId] ?? const <PlanSegment>[]) {
      if (t < s.srcStart) return s.outStart;
      if (t <= s.srcEnd) return s.outStart + (t - s.srcStart);
    }
    return null;
  }

  /// Output ranges covered by source range [start, end] of [clipId]. A range that spans a cut
  /// is split in two; pieces shorter than [minLen] are dropped.
  List<OutRange> mapRange(String clipId, double start, double end, {double minLen = 0.2}) {
    final raw = <OutRange>[];
    final lens = <double>[]; // source length of each piece, as the old per-segment check measured it
    PlanSegment? prev;
    var prevJoined = false;
    for (final s in segments) {
      final p = prev;
      prev = s;
      if (s.clipId != clipId) {
        prevJoined = false;
        continue;
      }
      final a = math.max(start, s.srcStart), b = math.min(end, s.srcEnd);
      if (b <= a) {
        prevJoined = false;
        continue;
      }
      final piece = (s.outStart + (a - s.srcStart), s.outStart + (b - s.srcStart));
      // Two segments that are one stretch of the clip (a split at a Framing_Change) play on without
      // a break, so a range that crosses the join stays one range.
      final continues =
          prevJoined &&
          raw.isNotEmpty &&
          p != null &&
          p.clipId == clipId &&
          p.srcEnd == s.srcStart &&
          (p.outEnd - s.outStart).abs() < 1e-9 &&
          a == s.srcStart;
      if (continues) {
        raw[raw.length - 1] = (raw.last.$1, piece.$2);
        lens[lens.length - 1] += b - a;
      } else {
        raw.add(piece);
        lens.add(b - a);
      }
      // The next segment may continue this piece only if it reaches the end of this segment.
      prevJoined = b == s.srcEnd;
    }
    return [
      for (var i = 0; i < raw.length; i++)
        if (lens[i] >= minLen) raw[i],
    ];
  }
}

/// The shortest and longest Transition_Duration, in seconds.
const double kMinTransitionS = 0.1;
const double kMaxTransitionS = 0.6;

/// A transition at the join after one segment: its kind and wanted duration. The planner sets
/// the duration; [buildRenderPlan] limits it to 0.1-0.6 s and to the shorter adjoining shot, so
/// preview and export read the same value.
class PlanTransitionSpec {
  const PlanTransitionSpec({required this.kind, required this.durationS});

  final TransitionKind kind;
  final double durationS;
}

/// A stretch of a clip (source seconds) that plays first: the Hook_Line.
typedef LeadSpan = ({String clipId, double start, double end});

/// The finished plan.
class RenderPlan {
  const RenderPlan({required this.projectId, required this.clips, required this.timeline, required this.json});

  final String projectId;
  final List<PlanClip> clips;
  final OutputTimeline timeline;

  /// Schema v2 document, ready to send to the native engine.
  final Map<String, Object?> json;

  double get durationS => timeline.durationS;
}

/// Builds the plan from clips (in joining order), suggestions and settings.
///
/// [leadSegmentIds] names kept segments (ids `seg_N`, numbered in the normal clip order) that play
/// first, for the Hook_Line. They keep their relative order, everything else follows in clip
/// order, and output times are recomputed, so the total length does not change. Unknown ids are
/// ignored; empty (the default) builds exactly the plan that was built before this existed.
///
/// [leadSpans] does the same by time: the kept pieces inside each span play first. A kept range
/// that runs past a span is split at the span's edges first (see below), so a Hook_Line that sits
/// in the middle of a long kept range moves alone. Both may be given.
///
/// Switched-on `zoom.step` suggestions (Framing_Changes, only while `autoZoom` is on) split their
/// kept range at the suggestion's `start` into two consecutive segments of the same clip. The
/// source ranges are contiguous (the first ends where the second starts) and the zoom alternates as
/// it does at any join, so no time is removed and no word moves. The pieces are named
/// `seg_N@<end in ms>`; a range with no split keeps `seg_N`. A split that would leave a piece
/// shorter than `minKeepS`, or is inside a photo, is ignored. Each piece is a segment, so
/// [transitions] can sit at those joins, and `PlanSegment.framingChangeOut` marks them. The engine
/// plays the voice through such a join without a fade (see `audioRuns` in Plan.kt).
///
/// [transitions] maps a boundary id to the transition drawn there. A boundary id is the id of the
/// segment that ends at the join (`seg_N`), so the join is that segment's end and the next played
/// segment's start. Each one is written to the manifest's `transitions` array with the join's
/// output time, centred on it. Ids that are not a join (unknown, or the last segment) are ignored.
/// Empty (the default) writes no `transitions` key, so the plan is identical to before.
RenderPlan buildRenderPlan({
  required String projectId,
  required List<PlanClip> clips,
  required List<PlanSuggestion> suggestions,
  PlanSettings settings = const PlanSettings(),
  List<PlanMedia> media = const [],
  List<String> leadSegmentIds = const [],
  List<LeadSpan> leadSpans = const [],
  Map<String, PlanTransitionSpec> transitions = const {},
}) {
  final outAspect = settings.width / settings.height;
  final kept = <({String id, PlanClip clip, double a, double b})>[];

  for (final clip in clips) {
    final cuts = [
      for (final s in suggestions)
        if (s.kind.startsWith('cut.') && s.clipId == clip.id && isEnabled(s, settings.switches)) (s.start, s.end),
    ];
    for (final (a, b) in _keptRanges(clip.durationS, cuts, settings.minKeepS)) {
      kept.add((id: 'seg_${kept.length}', clip: clip, a: a, b: b));
    }
  }

  // A kept range is split at each switched-on `zoom.step` (a Framing_Change: wide to close, or back)
  // and at the edges of the lead spans (so only the Hook_Line moves, not the whole range around it).
  // The pieces are the same clip with contiguous source ranges, so no time is removed and the words
  // keep their times. A range with no split point stays one segment with its `seg_N` id, as before.
  final pieces = <_Piece>[];
  for (final k in kept) {
    pieces.addAll(_splitRange(k, suggestions, settings, leadSpans));
  }

  var order = pieces;
  if (leadSegmentIds.isNotEmpty || leadSpans.isNotEmpty) {
    // An id names one piece; the id of a whole kept range (`seg_N`) names all its pieces. A piece is
    // in a span when its middle is.
    final lead = leadSegmentIds.toSet();
    bool inSpan(_Piece p) {
      final mid = (p.a + p.b) / 2;
      return leadSpans.any((s) => s.clipId == p.clip.id && mid >= s.start && mid <= s.end);
    }

    bool isLead(_Piece p) => lead.contains(p.id) || lead.contains(p.rangeId) || inSpan(p);
    order = [...pieces.where(isLead), ...pieces.where((p) => !isLead(p))];
  }

  final segments = <PlanSegment>[];
  var out = 0.0;
  for (var i = 0; i < order.length; i++) {
    final k = order[i];
    final next = i + 1 < order.length ? order[i + 1] : null;
    // Only a join that really continues the same clip without a gap is a Framing_Change.
    final framingOut = k.framingChangeOut && next != null && next.clip.id == k.clip.id && next.a == k.b;
    // The punch-in alternates by position in the played order, so a moved line never lands next
    // to a segment with the same framing.
    final zoom = settings.autoZoom && segments.length.isOdd ? settings.zoomIn : 1.0;
    final face = settings.faces[k.clip.id] ?? (x: 0.5, y: 0.4);
    segments.add(
      PlanSegment(
        id: k.id,
        rangeId: k.rangeId,
        framingChangeOut: framingOut,
        clipId: k.clip.id,
        srcStart: k.a,
        srcEnd: k.b,
        outStart: out,
        zoom: zoom,
        crop: cropFor(
          displayWidth: k.clip.displayWidth,
          displayHeight: k.clip.displayHeight,
          outAspect: outAspect,
          zoom: zoom,
          faceX: face.x,
          faceY: face.y,
          reframe: settings.reframe,
        ),
      ),
    );
    out += k.b - k.a;
  }

  final timeline = OutputTimeline(segments);
  final json = _toJson(projectId, clips, suggestions, settings, timeline, media);
  final joins = _transitionJoins(segments, transitions);
  if (joins.isNotEmpty) json['transitions'] = joins;
  return RenderPlan(projectId: projectId, clips: clips, timeline: timeline, json: json);
}

/// One played stretch of a clip: a whole kept range, or a piece of one that was split.
class _Piece {
  const _Piece({
    required this.id,
    required this.rangeId,
    required this.clip,
    required this.a,
    required this.b,
    this.framingChangeOut = false,
  });

  final String id;
  final String rangeId;
  final PlanClip clip;
  final double a;
  final double b;

  /// The split after this piece is a Framing_Change (not a Hook_Line edge).
  final bool framingChangeOut;
}

/// Splits one kept range at the switched-on `zoom.step` suggestions of its clip (only while
/// auto-zoom is on, since a framing change is the zoom alternating) and at the edges of the lead
/// spans, so that only the spans move to the front. A split time is
/// rounded to the millisecond so the two pieces share exactly one value, and it is ignored when it
/// would leave a piece shorter than `minKeepS` (so every piece is a stretch the plan would keep) or
/// when the clip is a photo. A range without split points stays one piece named `seg_N`; otherwise
/// each piece is named `seg_N@<end in ms>`, so a join keeps its name whichever other splits are on.
List<_Piece> _splitRange(
  ({String id, PlanClip clip, double a, double b}) k,
  List<PlanSuggestion> suggestions,
  PlanSettings settings,
  List<LeadSpan> leadSpans,
) {
  final points = <double, bool>{}; // time -> is a Framing_Change
  if (!k.clip.isImage) {
    void add(double at, {required bool framing}) {
      final t = (at * 1000).round() / 1000;
      if (t - k.a < settings.minKeepS || k.b - t < settings.minKeepS) return;
      // A Hook_Line edge is a real cut in the story, so it wins over a Framing_Change at the same time.
      points[t] = framing && (points[t] ?? true);
    }

    if (settings.autoZoom) {
      for (final s in suggestions) {
        if (s.kind == 'zoom.step' && s.clipId == k.clip.id && isEnabled(s, settings.switches)) {
          add(s.start, framing: true);
        }
      }
    }
    for (final span in leadSpans) {
      if (span.clipId != k.clip.id) continue;
      add(span.start, framing: false);
      add(span.end, framing: false);
    }
  }
  if (points.isEmpty) return [_Piece(id: k.id, rangeId: k.id, clip: k.clip, a: k.a, b: k.b)];
  final times = points.keys.toList()..sort();
  final out = <_Piece>[];
  var from = k.a;
  for (final t in times) {
    if (t - from < settings.minKeepS || k.b - t < settings.minKeepS) continue;
    out.add(
      _Piece(
        id: '${k.id}@${(t * 1000).round()}',
        rangeId: k.id,
        clip: k.clip,
        a: from,
        b: t,
        framingChangeOut: points[t]!,
      ),
    );
    from = t;
  }
  if (out.isEmpty) return [_Piece(id: k.id, rangeId: k.id, clip: k.clip, a: k.a, b: k.b)];
  out.add(_Piece(id: '${k.id}@${(k.b * 1000).round()}', rangeId: k.id, clip: k.clip, a: from, b: k.b));
  return out;
}

/// The manifest `transitions` entries, in playing order. Duration is limited to 0.1-0.6 s, then
/// to the shorter of the two adjoining shots (so half of it fits on each side of the join).
List<Map<String, Object?>> _transitionJoins(List<PlanSegment> segments, Map<String, PlanTransitionSpec> wanted) {
  if (wanted.isEmpty) return const [];
  final out = <Map<String, Object?>>[];
  for (var i = 0; i + 1 < segments.length; i++) {
    final a = segments[i], b = segments[i + 1];
    final spec = wanted[a.id];
    if (spec == null || spec.durationS.isNaN) continue;
    final d = math.min(spec.durationS.clamp(kMinTransitionS, kMaxTransitionS), math.min(a.length, b.length));
    // Rounded down so the written value never passes the shorter shot.
    final dur = (d * 1000).floorToDouble() / 1000;
    if (dur <= 0) continue;
    out.add({
      'boundary_id': a.id,
      'out_segment': a.id,
      'in_segment': b.id,
      'kind': spec.kind.key,
      'time_s': _r(a.outEnd),
      'duration_s': dur,
    });
  }
  return out;
}

/// The ranges of [0, duration] that are not cut, in order, without fragments shorter than [minKeep].
List<OutRange> _keptRanges(double duration, List<OutRange> cuts, double minKeep) {
  final merged = <OutRange>[];
  final sorted =
      [for (final (a, b) in cuts) (a.clamp(0, duration).toDouble(), b.clamp(0, duration).toDouble())]
        ..removeWhere((c) => c.$2 <= c.$1)
        ..sort((x, y) => x.$1.compareTo(y.$1));
  for (final c in sorted) {
    if (merged.isNotEmpty && c.$1 <= merged.last.$2) {
      merged[merged.length - 1] = (merged.last.$1, math.max(merged.last.$2, c.$2));
    } else {
      merged.add(c);
    }
  }
  final kept = <OutRange>[];
  var cursor = 0.0;
  for (final c in [...merged, (duration, duration)]) {
    if (c.$1 - cursor >= minKeep) kept.add((cursor, c.$1));
    cursor = math.max(cursor, c.$2);
  }
  return kept;
}

double _r(double v) => (v * 1000).roundToDouble() / 1000;
double _us(double v) => (v * 1e6).roundToDouble() / 1e6;

Map<String, Object?> _toJson(
  String projectId,
  List<PlanClip> clips,
  List<PlanSuggestion> suggestions,
  PlanSettings st,
  OutputTimeline tl,
  List<PlanMedia> media,
) {
  List<Map<String, Object?>> overlays(String kind) {
    final items = <Map<String, Object?>>[];
    for (final s in suggestions) {
      if (s.kind != kind || s.clipId == null || !isEnabled(s, st.switches)) continue;
      var piece = 0;
      // Word timings in output time, for the word-by-word highlight.
      final words = s.payload['words'];
      final payload =
          words is! List
              ? s.payload
              : {
                ...s.payload,
                'out_words': [
                  for (final w in words)
                    if (w is Map && tl.timeOf(s.clipId!, (w['s']! as num).toDouble()) != null)
                      {
                        't': w['t'],
                        's': _r(tl.timeOf(s.clipId!, (w['s']! as num).toDouble())!),
                        'e': _r(tl.timeOf(s.clipId!, (w['e']! as num).toDouble()) ?? tl.durationS),
                      },
                ],
              };
      for (final (a, b) in tl.mapRange(s.clipId!, s.start, s.end)) {
        items.add({
          'id': piece == 0 ? s.id : '${s.id}_$piece',
          'suggestion_id': s.id,
          'start': _r(a),
          'end': _r(b),
          'payload': payload,
        });
        piece++;
      }
    }
    items.sort((x, y) => (x['start']! as double).compareTo(y['start']! as double));
    return items;
  }

  // Media added by the user: placed at the output time of the moment they are anchored to, for the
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
  for (final e in st.speechByClip.entries) {
    for (final (a, b) in e.value) {
      for (final (oa, ob) in tl.mapRange(e.key, a, b, minLen: 0.05)) {
        speech.add([_r(oa), _r(ob)]);
      }
    }
  }
  speech.sort((x, y) => x[0].compareTo(y[0]));

  final useCleaned = st.voiceMode != 'off';
  final music = st.music;
  final light = st.on('light') && st.lightPreset != 'off';
  final ca = st.colourAdjust;
  final adjust =
      ca == null || (ca.warmth == 0 && ca.contrast == 0 && ca.saturation == 0)
          ? null
          : {'warmth': _r(ca.warmth), 'contrast': _r(ca.contrast), 'saturation': _r(ca.saturation)};
  return {
    'schema_version': '2.0',
    'project_id': projectId,
    'output': {'width': st.width, 'height': st.height, 'fps': st.fps},
    'duration_s': _r(tl.durationS),
    'sources': [
      for (final c in clips)
        {
          'id': c.id,
          'uri': c.uri,
          'duration_s': _r(c.durationS),
          'width': c.width,
          'height': c.height,
          'rotation': c.rotation,
          'fps': c.fps,
          'has_audio': c.hasAudio,
          'is_hdr': c.isHdr,
          if (c.isImage) 'is_image': true,
          // Microseconds: the AI picture must pick the same frame as the original at every cut.
          if (c.videoUri != null)
            'video': {'uri': c.videoUri, 'offset_s': _us(c.videoOffsetS), 'duration_s': _us(c.videoDurationS)},
          if (c.stats != null)
            'stats': {'luma': _r(c.stats!.luma), 'r': _r(c.stats!.r), 'g': _r(c.stats!.g), 'b': _r(c.stats!.b)},
          if (st.faces[c.id] != null) 'face': {'x': _r(st.faces[c.id]!.x), 'y': _r(st.faces[c.id]!.y)},
        },
    ],
    'video': [
      for (final s in tl.segments)
        {
          'id': s.id,
          'clip_id': s.clipId,
          'src_start': _r(s.srcStart),
          'src_end': _r(s.srcEnd),
          'out_start': _r(s.outStart),
          'out_end': _r(s.outEnd),
          'crop': s.crop.toJson(),
          'zoom': s.zoom,
        },
    ],
    'voice': {
      'mode': st.voiceMode,
      'fade_ms': st.fadeMs,
      'volume': _r(st.voiceVolume),
      // The cleaned file is aligned with the clip, so it uses the same source ranges as the video.
      'sources': {
        for (final c in clips)
          c.id:
              useCleaned && st.voiceFiles[c.id] != null
                  ? {'kind': 'file', 'path': st.voiceFiles[c.id]}
                  : {'kind': 'clip', 'path': null},
      },
    },
    'overlays': {
      'subtitles': overlays('subtitle'),
      'captions': overlays('caption'),
      'images': images,
      'videos': videos,
    },
    'music':
        music == null || !st.on('music')
            ? null
            : {
              'path': music.path,
              'volume': music.volume,
              'fade_out_s': music.fadeOutS,
              'duck_db': music.duckDb,
              'speech': speech,
            },
    'light': light ? {'preset': st.lightPreset, 'strength': st.lightStrength} : null,
    'enhance': st.enhance == 'off' ? null : {'level': st.enhance},
    'subtitle_look': st.subtitleLook,
    if (adjust != null) 'colour_adjust': adjust,
  };
}
