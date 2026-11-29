import 'package:flutter/material.dart';

import '../editor/render_plan.dart';
import 'edit_settings.dart';

/// One subtitle chunk on the output timeline, with each word's output time for the highlight.
class TimedChunk {
  const TimedChunk(this.start, this.end, this.text, this.words);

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
List<TimedChunk> timedChunks(RenderPlan plan, Map<String, String> clipOfItem) {
  final out = <TimedChunk>[];
  final overlays = ((plan.json['overlays'] as Map?)?['subtitles'] as List?) ?? const [];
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
    out.add(TimedChunk((m['start']! as num).toDouble(), (m['end']! as num).toDouble(), p['text'] as String? ?? '', words));
  }
  return out;
}

/// Draws the active subtitle over the preview, in the same style the export burns in.
class SubtitleOverlay extends StatelessWidget {
  const SubtitleOverlay({super.key, required this.chunks, required this.positionS, required this.settings});

  final List<TimedChunk> chunks;
  final double positionS;
  final EditSettings settings;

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
        if (active == null || !settings.subtitles) return const SizedBox.expand();
        // Sizes are relative to a 1080-wide frame so preview and export match.
        final k = box.maxWidth / 1080;
        final fontSize = 76 * k * settings.subtitleScale;
        return Stack(
          children: [
            Positioned(
              left: 60 * k,
              right: 60 * k,
              top: box.maxHeight * settings.subtitleY - fontSize,
              child: Center(child: _Chunk(chunk: active, positionS: positionS, style: settings.subtitleStyle, fontSize: fontSize)),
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
      shadows: style == SubtitleStyle.boxed
          ? null
          : [Shadow(color: Colors.black.withValues(alpha: .85), blurRadius: fontSize * .12, offset: Offset(0, fontSize * .04))],
    );
    final words = chunk.words.isEmpty ? [(chunk.text, chunk.start, chunk.end)] : chunk.words;
    // A corrected chunk shows the corrected text without per-word timing.
    final edited = chunk.words.isNotEmpty && chunk.words.map((w) => w.$1).join(' ') != chunk.text;
    final spans = edited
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
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .72), borderRadius: BorderRadius.circular(fontSize * .22)),
      child: Padding(padding: EdgeInsets.symmetric(horizontal: fontSize * .35, vertical: fontSize * .12), child: text),
    );
  }
}
