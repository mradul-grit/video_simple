import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../editor/render_plan.dart';
import 'edit_settings.dart';

/// One subtitle chunk on the output timeline, with each word's output time for the highlight.
class TimedChunk {
  const TimedChunk(this.start, this.end, this.text, this.words, {this.hook = false});

  /// A caption that opens the video.
  final bool hook;
  final double start;
  final double end;
  final String text;
  final List<(String, double, double)> words;
}

/// Output time of clip time [t] (the next kept moment if [t] was cut).
double? outputTimeFor(RenderPlan plan, String clipId, double t) {
  for (final s in plan.timeline.segments) {
    if (s.clipId != clipId) continue;
    if (t < s.srcStart) return s.outStart;
    if (t <= s.srcEnd) return s.outStart + (t - s.srcStart);
  }
  return null;
}

/// Subtitle chunks as they play in the output, from the plan's subtitle overlays.
/// [kind] is the overlay list in the plan: subtitles or captions.
List<TimedChunk> timedChunks(RenderPlan plan, Map<String, String> clipOfItem, {String kind = 'subtitles'}) {
  final out = <TimedChunk>[];
  final overlays = ((plan.json['overlays'] as Map?)?[kind] as List?) ?? const [];
  for (final o in overlays) {
    final m = (o as Map).cast<String, Object?>();
    final p = (m['payload'] as Map).cast<String, Object?>();
    final clip = clipOfItem[m['suggestion_id']];
    final words = <(String, double, double)>[];
    if (clip != null) {
      for (final w in (p['words'] as List? ?? const [])) {
        final wm = (w as Map).cast<String, Object?>();
        final s = outputTimeFor(plan, clip, (wm['s']! as num).toDouble());
        final e = outputTimeFor(plan, clip, (wm['e']! as num).toDouble());
        if (s != null && e != null) words.add((wm['t']! as String, s, e));
      }
    }
    out.add(
      TimedChunk(
        (m['start']! as num).toDouble(),
        (m['end']! as num).toDouble(),
        p['text'] as String? ?? '',
        words,
        hook: p['hook'] == true,
      ),
    );
  }
  return out;
}

/// Limits for where the subtitles can go and how big they can be.
({double x, double y, double scale}) clampSubtitle({required double x, required double y, required double scale}) => (
  x: x.clamp(0.2, 0.8).toDouble(),
  y: y.clamp(0.1, 0.95).toDouble(),
  scale: scale.clamp(0.6, 1.8).toDouble(),
);

/// Left edge and width of the subtitle block centred on [x] (matches SubtitleOverlay.kt).
({double left, double width}) subtitleBlock(double x, double frameWidth, double k) {
  final half = math.max(0.15 * frameWidth, math.min(x, 1 - x) * frameWidth - 60 * k);
  return (left: x * frameWidth - half, width: 2 * half);
}

/// Draws the active subtitle over the preview, in the same style the export burns in. One
/// finger drags it anywhere, two fingers resize it; every subtitle follows. The new place is
/// reported through [onPlaced] when the fingers lift.
class SubtitleOverlay extends StatefulWidget {
  const SubtitleOverlay({
    super.key,
    required this.chunks,
    required this.positionS,
    required this.settings,
    this.editable = false,
    this.onPlaced,
  });

  final List<TimedChunk> chunks;
  final double positionS;
  final EditSettings settings;

  /// Paused: show the outline that says "you can move this".
  final bool editable;
  final void Function(double x, double y, double scale)? onPlaced;

  @override
  State<SubtitleOverlay> createState() => _SubtitleOverlayState();
}

class _SubtitleOverlayState extends State<SubtitleOverlay> {
  ({double x, double y, double scale})? _drag;
  late ({double x, double y, double scale}) _start;
  Offset _startFocal = Offset.zero;
  TimedChunk? _held;

  /// Where the first finger touched: the gesture starts only after the finger has moved a little,
  /// and measuring from here keeps the subtitles under the finger instead of lagging behind.
  Offset? _down;

  /// The place just reported, until the new settings arrive. A second finger restarts the
  /// gesture in the same event, before the screen has rebuilt; it must continue from here.
  ({double x, double y, double scale})? _committed;

  @override
  void didUpdateWidget(SubtitleOverlay old) {
    super.didUpdateWidget(old);
    if (!identical(old.settings, widget.settings)) _committed = null;
  }

  ({double x, double y, double scale}) get _current =>
      _committed ?? (x: widget.settings.subtitleX, y: widget.settings.subtitleY, scale: widget.settings.subtitleScale);

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    TimedChunk? active = _drag != null ? _held : null;
    if (active == null) {
      for (final c in widget.chunks) {
        if (widget.positionS >= c.start && widget.positionS < c.end) {
          active = c;
          break;
        }
      }
    }
    return LayoutBuilder(
      builder: (context, box) {
        if (active == null || !settings.subtitles) return const SizedBox.expand();
        final chunk = active;
        final place = _drag ?? _current;
        // Sizes are relative to a frame whose shorter side is 1080, so preview and export match.
        final k = math.min(box.maxWidth, box.maxHeight) / 1080; // shorter side, like the export
        final fontSize = 76 * k * place.scale;
        final block = subtitleBlock(place.x, box.maxWidth, k);
        final outline = _drag != null || widget.editable;
        return Stack(
          children: [
            Positioned(
              left: block.left,
              width: block.width,
              // Minus the grab padding below, so the text sits exactly where the export puts it.
              top: box.maxHeight * place.y - fontSize - 6 * k,
              child: Center(
                child: Listener(
                  onPointerDown: (e) => _down ??= e.position,
                  onPointerUp: (_) => _down = null,
                  onPointerCancel: (_) => _down = null,
                  child: GestureDetector(
                    key: const Key('subtitle-overlay'),
                    behavior: HitTestBehavior.opaque,
                    onScaleStart:
                        widget.onPlaced == null
                            ? null
                            : (d) => setState(() {
                              _held = chunk;
                              _start = _drag = _current;
                              _startFocal = d.pointerCount == 1 ? (_down ?? d.focalPoint) : d.focalPoint;
                            }),
                    onScaleUpdate:
                        widget.onPlaced == null
                            ? null
                            : (d) => setState(() {
                              final delta = d.focalPoint - _startFocal;
                              _drag = clampSubtitle(
                                x: _start.x + delta.dx / box.maxWidth,
                                y: _start.y + delta.dy / box.maxHeight,
                                scale: _start.scale * d.scale,
                              );
                            }),
                    onScaleEnd:
                        widget.onPlaced == null
                            ? null
                            : (_) {
                              final done = _drag!;
                              setState(() => _drag = null);
                              if (done == _current) return; // a touch that moved nothing
                              _committed = done;
                              widget.onPlaced!(done.x, done.y, done.scale);
                            },
                    child: Container(
                      padding: EdgeInsets.all(6 * k),
                      decoration:
                          outline
                              ? BoxDecoration(
                                border: Border.all(
                                  color: _drag != null ? const Color(0xFFFF8A3D) : Colors.white.withValues(alpha: .55),
                                  width: _drag != null ? 2 : 1,
                                ),
                                borderRadius: BorderRadius.circular(8 * k + 4),
                              )
                              : null,
                      child: _Chunk(
                        chunk: chunk,
                        positionS: widget.positionS,
                        style: settings.subtitleStyle,
                        fontSize: fontSize,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Chunk extends StatelessWidget {
  const _Chunk({required this.chunk, required this.positionS, required this.style, required this.fontSize});

  final TimedChunk chunk;
  final double positionS;
  final SubtitleStyle style;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final base = TextStyle(
      // The system font, like the export: it also covers Devanagari.
      fontSize: fontSize,
      height: 1.15,
      fontWeight: FontWeight.w800,
      color: Colors.white,
      shadows:
          style == SubtitleStyle.boxed
              ? null
              : [
                Shadow(
                  color: Colors.black.withValues(alpha: .85),
                  blurRadius: fontSize * .12,
                  offset: Offset(0, fontSize * .04),
                ),
              ],
    );
    final words = chunk.words.isEmpty ? [(chunk.text, chunk.start, chunk.end)] : chunk.words;
    // A corrected chunk shows the corrected text without per-word timing.
    final edited = chunk.words.isNotEmpty && chunk.words.map((w) => w.$1).join(' ') != chunk.text;
    final spans =
        edited
            ? [TextSpan(text: chunk.text, style: base)]
            : [
              for (var i = 0; i < words.length; i++)
                TextSpan(
                  text: '${words[i].$1}${i == words.length - 1 ? '' : ' '}',
                  style: base.copyWith(
                    color: switch (style) {
                      SubtitleStyle.highlight when positionS >= words[i].$2 && positionS < words[i].$3 + 0.08 =>
                        const Color(0xFFFFD43B),
                      SubtitleStyle.minimal => Colors.white.withValues(alpha: .95),
                      _ => Colors.white,
                    },
                    fontWeight: style == SubtitleStyle.minimal ? FontWeight.w600 : FontWeight.w800,
                  ),
                ),
            ];
    final text = Text.rich(
      TextSpan(children: spans),
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    if (style != SubtitleStyle.boxed) return text;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: .72),
        borderRadius: BorderRadius.circular(fontSize * .22),
      ),
      child: Padding(padding: EdgeInsets.symmetric(horizontal: fontSize * .35, vertical: fontSize * .12), child: text),
    );
  }
}

/// The active key-point caption, as a headline card near the top (same look as the export).
class CaptionOverlay extends StatelessWidget {
  const CaptionOverlay({super.key, required this.chunks, required this.positionS});

  final List<TimedChunk> chunks;
  final double positionS;

  @override
  Widget build(BuildContext context) {
    TimedChunk? active;
    for (final c in chunks) {
      if (positionS >= c.start && positionS < c.end) {
        active = c;
        break;
      }
    }
    return LayoutBuilder(
      builder: (context, box) {
        if (active == null) return const SizedBox.expand();
        final k = math.min(box.maxWidth, box.maxHeight) / 1080; // shorter side, like the export
        final fontSize = 76 * k * 0.8;
        return Stack(
          children: [
            Positioned(
              left: 60 * k,
              right: 60 * k,
              top: box.maxHeight * 0.13 - fontSize,
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xEBFF8A3D),
                    borderRadius: BorderRadius.circular(fontSize * .22),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: fontSize * .35, vertical: fontSize * .12),
                    child: Text(
                      active.text,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: fontSize,
                        height: 1.15,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF1A0E06),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
