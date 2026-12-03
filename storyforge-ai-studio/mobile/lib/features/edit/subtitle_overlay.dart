import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../editor/render_plan.dart';
import 'edit_settings.dart';
import 'subtitle_look.dart';

/// One subtitle chunk on the output timeline, with each word's output time for the highlight.
class TimedChunk {
  const TimedChunk(
    this.start,
    this.end,
    this.text,
    this.words, {
    this.hook = false,
    this.keys = const [],
    this.emoji,
    this.speaker,
    this.speakerColor,
    this.second,
  });

  /// Indexes of key words (Keyword Highlight), an emoji for the line, the speaker's name and
  /// colour, and the translated second line, when the style uses them.
  final List<int> keys;
  final String? emoji;
  final String? speaker;
  final int? speakerColor;
  final String? second;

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
        keys: [for (final k in (p['keys'] as List? ?? const [])) (k as num).toInt()],
        emoji: p['emoji'] as String?,
        speaker: p['speaker'] as String?,
        speakerColor: (p['speaker_color'] as num?)?.toInt(),
        second: p['second'] as String?,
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
        // Laid out at export size (a frame whose shorter side is 1080), then scaled down to the
        // preview: text measured at the export's pixel size breaks into the same lines.
        final k = math.min(box.maxWidth, box.maxHeight) / 1080;
        final w = box.maxWidth / k, h = box.maxHeight / k;
        final look = resolveLook(settings);
        final fontSize = 76 * place.scale * look.sizeScale;
        final block = subtitleBlock(place.x, w, 1);
        // The text wraps at the block width, like the export; the grab padding and the box
        // around the text go outside it.
        final extra = 6 + subtitleBoxPadX(look, fontSize);
        final outline = _drag != null || widget.editable;
        return FittedBox(
          fit: BoxFit.fill,
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: w,
            height: h,
            child: Stack(
              children: [
                Positioned(
                  left: block.left - extra,
                  width: block.width + 2 * extra,
                  // Minus the grab padding below, so the text sits exactly where the export puts it.
                  top: h * place.y - fontSize - 6,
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
                          padding: const EdgeInsets.all(6),
                          decoration:
                              outline
                                  ? BoxDecoration(
                                    border: Border.all(
                                      color:
                                          _drag != null ? const Color(0xFFFF8A3D) : Colors.white.withValues(alpha: .55),
                                      width: (_drag != null ? 2 : 1) / k,
                                    ),
                                    borderRadius: BorderRadius.circular(8 + 4 / k),
                                  )
                                  : null,
                          child: SubtitleLine(
                            chunk: chunk,
                            positionS: widget.positionS,
                            look: look,
                            fontSize: fontSize,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Space between the text and the edge of its box (none without a box); SubtitleOverlay.kt too.
double subtitleBoxPadX(SubtitleLook look, double fontSize) => switch (look.box) {
  SubtitleBox.none => 0,
  SubtitleBox.bubble => fontSize * 0.5,
  SubtitleBox.block => fontSize * 0.35,
};

/// What one piece of a subtitle line looks like right now.
enum PartKind { text, highlight, hidden }

class SubtitlePart {
  const SubtitlePart(this.text, this.kind, {this.scale = 1});
  final String text;
  final PartKind kind;

  /// Size relative to the line (pop and bounce make words bigger for a moment).
  final double scale;

  @override
  String toString() => 'SubtitlePart($text, ${kind.name}, $scale)';
}

/// The words of [c] at output time [t] in [look]: which are shown, highlighted or still hidden,
/// and how big. Hidden words keep their space, so the line never jumps. SubtitleOverlay.kt
/// computes exactly the same; keep the two in step.
List<SubtitlePart> subtitleParts(TimedChunk c, double t, SubtitleLook look) {
  final timed = c.words.isNotEmpty && c.words.map((w) => w.$1).join(' ') == c.text;
  final words =
      timed
          ? c.words
          : [
            for (final w in c.text.split(RegExp(r'\s+')))
              if (w.isNotEmpty) (w, c.start, c.end),
          ];
  var active = -1;
  var spoken = -1;
  if (timed) {
    for (var i = 0; i < words.length; i++) {
      if (t >= words[i].$2) spoken = i;
      if (active < 0 && t >= words[i].$2 && t < words[i].$3 + 0.08) active = i;
    }
  }
  var from = 0;
  var to = words.length;
  if (look.window > 0 && timed && words.isNotEmpty) {
    final group = math.max(0, active >= 0 ? active : spoken) ~/ look.window;
    from = group * look.window;
    to = math.min(words.length, from + look.window);
  }
  final out = <SubtitlePart>[];
  for (var i = from; i < to; i++) {
    final (raw, s, e) = words[i];
    final w = look.uppercase ? raw.toUpperCase() : raw;
    var kind = switch (look.highlightMode) {
      SubtitleHighlight.spoken => i == active ? PartKind.highlight : PartKind.text,
      SubtitleHighlight.karaoke => timed && t >= s ? PartKind.highlight : PartKind.text,
      SubtitleHighlight.keywords => c.keys.contains(i) ? PartKind.highlight : PartKind.text,
      SubtitleHighlight.none => PartKind.text,
    };
    var scale = 1.0;
    var shown = w;
    var tail = '';
    if (timed && look.effect == SubtitleEffect.bounce) {
      if (t < s) {
        kind = PartKind.hidden;
      } else {
        final a = t - s;
        scale = a < 0.07 ? 1.25 : (a < 0.14 ? 1.1 : 1.0);
      }
    } else if (timed && look.effect == SubtitleEffect.typewriter) {
      if (t < s) {
        kind = PartKind.hidden;
      } else if (t < e && w.length > 1) {
        final n = (w.length * (t - s) / math.max(0.01, e - s)).ceil().clamp(1, w.length);
        shown = w.substring(0, n);
        tail = w.substring(n);
      }
    } else if (look.effect == SubtitleEffect.pop && i == active) {
      scale = 1.18;
    }
    out.add(SubtitlePart(shown, kind, scale: scale));
    if (tail.isNotEmpty) out.add(SubtitlePart(tail, PartKind.hidden));
    if (i < to - 1) out.add(SubtitlePart(' ', kind == PartKind.hidden ? PartKind.hidden : PartKind.text));
  }
  return out;
}

/// Offsets of the 3D layers, as a fraction of the font size per layer (SubtitleOverlay.kt too).
const depthStep = 0.02;

/// Draws one subtitle line in [look]. SubtitleOverlay.kt draws the export the same way: the same
/// parts, then 3D layers, the outline and the fill, with the box behind them.
class SubtitleLine extends StatelessWidget {
  const SubtitleLine({
    super.key,
    required this.chunk,
    required this.positionS,
    required this.look,
    required this.fontSize,
  });

  final TimedChunk chunk;
  final double positionS;
  final SubtitleLook look;
  final double fontSize;

  TextStyle get _base => TextStyle(
    fontFamily: look.font.family,
    package: look.font.family == null ? null : 'media_engine',
    fontSize: fontSize,
    height: 1.15,
    fontWeight:
        look.font.family == null
            ? FontWeight.values[(look.weight ~/ 100 - 1).clamp(0, 8)]
            : FontWeight.w400, // one weight per bundled font: no fake bold
    letterSpacing: look.letterSpacing * fontSize,
  );

  /// The whole line as spans; [layer] decides the paint: fill colours, outline, or 3D.
  TextSpan _spans(List<SubtitlePart> parts, String layer) {
    final base = _base;
    final speakerColor = chunk.speakerColor;
    Color colourOf(PartKind kind) => switch (kind) {
      PartKind.hidden => const Color(0x00000000),
      PartKind.highlight => Color(look.highlight),
      PartKind.text => Color(speakerColor ?? look.text),
    };
    TextStyle styled(PartKind kind, {double scale = 1, bool decorative = true}) {
      final size = base.copyWith(fontSize: fontSize * scale);
      final hidden = kind == PartKind.hidden || (!decorative && layer != 'fill');
      switch (layer) {
        case 'outline':
          return size.copyWith(
            foreground:
                Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = look.outlineWidth * fontSize * 2
                  ..strokeJoin = StrokeJoin.round
                  ..color = hidden ? const Color(0x00000000) : Color(look.outline ?? 0),
          );
        case 'depth':
          return size.copyWith(color: hidden ? const Color(0x00000000) : Color(look.depthColor));
        default:
          return size.copyWith(
            color: colourOf(kind),
            shadows:
                look.shadow && kind != PartKind.hidden
                    ? [
                      Shadow(
                        color: const Color(0xD9000000),
                        blurRadius: fontSize * .12,
                        offset: Offset(0, fontSize * .04),
                      ),
                    ]
                    : null,
          );
      }
    }

    return TextSpan(
      children: [
        if (chunk.speaker != null)
          TextSpan(
            text: '${chunk.speaker!.toUpperCase()}: ',
            style: styled(PartKind.text, scale: 0.6, decorative: false),
          ),
        for (final part in parts) TextSpan(text: part.text, style: styled(part.kind, scale: part.scale)),
        if (chunk.emoji != null) TextSpan(text: ' ${chunk.emoji}', style: styled(PartKind.text, decorative: false)),
        if (look.bilingual && chunk.second != null)
          TextSpan(
            text: '\n${look.uppercase ? chunk.second!.toUpperCase() : chunk.second!}',
            style:
                layer == 'fill'
                    ? styled(PartKind.text, scale: 0.72).copyWith(color: Color(look.secondColor))
                    : styled(PartKind.text, scale: 0.72),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final parts = subtitleParts(chunk, positionS, look);
    final maxLines = look.bilingual ? 4 : 2;
    Widget text(String layer) => Text.rich(
      _spans(parts, layer),
      textAlign: TextAlign.center,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      // As wide as the longest line, so a box hugs wrapped text the way the export draws it.
      textWidthBasis: TextWidthBasis.longestLine,
    );
    Widget fill = text('fill');
    if (look.gradientEnd != null) {
      fill = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback:
            (rect) => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(look.text), Color(look.gradientEnd!)],
            ).createShader(rect),
        child: fill,
      );
    }
    final step = depthStep * fontSize;
    Widget line = Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        for (var d = look.depth; d >= 1; d--)
          Transform.translate(offset: Offset(d * step, d * step), child: text('depth')),
        if (look.outline != null && look.outlineWidth > 0) text('outline'),
        fill,
      ],
    );
    if (look.box == SubtitleBox.none) return line;
    final bubble = look.box == SubtitleBox.bubble;
    final padX = subtitleBoxPadX(look, fontSize);
    final padY = fontSize * (bubble ? 0.2 : 0.12);
    // The box grows around the text: the text stays where the export puts it.
    return Transform.translate(
      offset: Offset(0, -padY),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color(look.boxColor),
          borderRadius: BorderRadius.circular(fontSize * (bubble ? 0.5 : 0.22)),
        ),
        child: Padding(padding: EdgeInsets.symmetric(horizontal: padX, vertical: padY), child: line),
      ),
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
