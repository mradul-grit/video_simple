import 'dart:math' as math;

import '../analysis/analysis_runner.dart' show ProjectAi;
import '../analysis/clip_result.dart';
import 'edit_settings.dart';

/// One item the user can switch on or off. [start]/[end] are clip seconds.
class EditItem {
  const EditItem({
    required this.id,
    required this.kind,
    required this.clipId,
    required this.start,
    required this.end,
    required this.label,
    this.confidence = 1,
    this.defaultOn = true,
    this.payload = const {},
  });

  final String id;

  /// cut.silence | cut.filler | cut.retake | cut.offtopic | cut.trim | zoom.step | subtitle | caption | image.
  /// `zoom.step` is a Framing_Change at [start] ([end] equals it): no time is removed.
  final String kind;
  final String clipId;
  final double start;
  final double end;
  final String label;
  final double confidence;

  /// Whether the item applies when its category is on and the user has not touched it.
  final bool defaultOn;
  final Map<String, Object?> payload;

  double get length => end - start;
}

/// Whether [item] is part of the edit under [s].
bool itemOn(EditItem item, EditSettings s) {
  final category = switch (item.kind) {
    'cut.silence' => s.cuts && s.cutSilence,
    'cut.filler' => s.cuts && s.cutFillers,
    'cut.retake' => s.cuts && s.cutRetakes,
    'cut.offtopic' => s.cuts && s.cutOfftopic,
    // Length_Trims and Framing_Changes added by a style: in the cuts category, each with its own
    // switch (the item's `defaultOn`, or the user's override).
    'cut.trim' || 'zoom.step' => s.cuts,
    'subtitle' => s.subtitles,
    'caption' => s.captions,
    'image' => s.images,
    _ => false,
  };
  final o = s.overrides[item.id];
  if (o != null) return o && categoryOn(item.kind, s);
  return category && item.defaultOn;
}

/// The master switch an item belongs to (overrides never beat a switched-off category).
bool categoryOn(String kind, EditSettings s) => switch (kind) {
  'cut.silence' || 'cut.filler' || 'cut.retake' || 'cut.offtopic' || 'cut.trim' || 'zoom.step' => s.cuts,
  'subtitle' => s.subtitles,
  'caption' => s.captions,
  'image' => s.images,
  _ => false,
};

/// Silence cuts for one clip at the chosen pace.
///
/// A pause between words keeps half of [Pace.keepS] on each side so speech never starts
/// abruptly. Silence before the first word and after the last is cut down to the same margin.
List<EditItem> silenceCuts(String clipId, ClipResult r, Pace pace) {
  final out = <EditItem>[];
  final firstWord = r.speech.isEmpty ? null : r.speech.first.$1;
  final lastWord = r.speech.isEmpty ? null : r.speech.last.$2;
  for (final p in r.pauses) {
    final atStart = firstWord != null && p.end <= firstWord + 0.05;
    final atEnd = lastWord != null && p.start >= lastWord - 0.05;
    final double a, b;
    final String label;
    if (atStart) {
      (a, b, label) = (0.0, p.end - pace.keepS, 'Silence before you start');
    } else if (atEnd) {
      (a, b, label) = (p.start + pace.keepS, r.durationS, 'Silence after you finish');
    } else {
      (a, b, label) = (p.start + pace.keepS / 2, p.end - pace.keepS / 2, 'Pause ${p.length.toStringAsFixed(1)} s');
    }
    if (b - a < 0.15) continue;
    out.add(
      EditItem(
        id: 'pause:$clipId:${p.start.toStringAsFixed(2)}',
        kind: 'cut.silence',
        clipId: clipId,
        start: math.max(0.0, a),
        end: math.min(r.durationS, b),
        label: label,
        confidence: p.confidence,
        defaultOn: atStart || atEnd || (p.length >= pace.minPauseS && p.confidence >= pace.minConfidence),
      ),
    );
  }
  return out;
}

List<EditItem> fillerCuts(String clipId, ClipResult r) => [
  for (final f in r.fillers)
    EditItem(
      id: 'filler:$clipId:${f.start.toStringAsFixed(2)}',
      kind: 'cut.filler',
      clipId: clipId,
      start: f.start,
      end: f.end,
      label: f.label,
      confidence: f.confidence,
      defaultOn: f.confidence >= 0.8,
    ),
];

/// Longest chunk in letters for [words] words per chunk: 18 as before up to 3 words, 6 per word above.
int chunkMaxChars(int words) => words * 6 > 18 ? words * 6 : 18;

/// Word-by-word subtitle chunks: 1-3 words, a new chunk at punctuation, at a gap in speech
/// and when the line would get long. Each chunk keeps its words for the highlight.
List<EditItem> subtitleChunks(String clipId, ClipResult r, {int maxWords = 3, int maxChars = 18}) {
  final out = <EditItem>[];
  var chunk = <ClipWord>[];
  void flush() {
    if (chunk.isEmpty) return;
    final text = chunk.map((w) => w.text).join(' ');
    out.add(
      EditItem(
        id: 'sub:$clipId:${chunk.first.start.toStringAsFixed(2)}',
        kind: 'subtitle',
        clipId: clipId,
        start: chunk.first.start,
        // Hold briefly after the last word so short chunks stay readable.
        end: chunk.last.end + 0.12,
        label: text,
        payload: {
          'text': text,
          'words': [
            for (final w in chunk) {'t': w.text, 's': w.start, 'e': w.end},
          ],
        },
      ),
    );
    chunk = [];
  }

  for (final seg in r.segments) {
    for (final w in seg.words) {
      if (chunk.isNotEmpty) {
        final gap = w.start - chunk.last.end;
        final chars = chunk.fold<int>(0, (a, x) => a + x.text.length + 1) + w.text.length;
        final ended = RegExp(r'[.!?,;:\u0964]$').hasMatch(chunk.last.text);
        if (chunk.length >= maxWords || chars > maxChars || gap > 0.45 || ended) flush();
      }
      chunk.add(w);
    }
    flush(); // never join across segments
  }
  return out;
}

/// Retakes, off-topic runs, captions and image moments from the project AI pass.
List<EditItem> aiItems(ProjectAi ai, Set<String> clipIds) {
  double d(Object? v) => (v as num).toDouble();
  final out = <EditItem>[];
  for (final c in ai.cuts) {
    final clip = c['clip_id'] as String?;
    if (clip == null || !clipIds.contains(clip)) continue;
    out.add(
      EditItem(
        id: '${c['kind']}:$clip:${d(c['start']).toStringAsFixed(2)}',
        kind: c['kind'] as String,
        clipId: clip,
        start: d(c['start']),
        end: d(c['end']),
        label: c['reason'] as String? ?? 'Suggested cut',
      ),
    );
  }
  for (final c in ai.captions) {
    final clip = c['clip_id'] as String?;
    if (clip == null || !clipIds.contains(clip)) continue;
    final start = d(c['start']), end = d(c['end']);
    out.add(
      EditItem(
        id: 'caption:$clip:${start.toStringAsFixed(2)}',
        kind: 'caption',
        clipId: clip,
        start: start,
        // A headline stays up for its point, but never longer than 6 s.
        end: math.min(end, start + 6),
        label: c['text'] as String,
        payload: {'text': c['text'], 'hook': c['hook'] == true},
      ),
    );
  }
  for (final m in ai.images) {
    final clip = m['clip_id'] as String?;
    final query = (m['query'] as String? ?? '').trim();
    if (clip == null || !clipIds.contains(clip) || query.isEmpty) continue;
    final start = d(m['start']);
    out.add(
      EditItem(
        id: 'image:$clip:${start.toStringAsFixed(2)}',
        kind: 'image',
        clipId: clip,
        start: start,
        // The spoken line; the layout decides how much of it the picture covers (see imageEnd).
        end: d(m['end']),
        label: query,
        payload: {'query': query, 'why': m['why'] ?? ''},
      ),
    );
  }
  return out;
}

/// Clip time at which a picture for [item] goes away under [layout].
double imageEnd(EditItem item, ImageLayout layout) =>
    item.start + item.length.clamp(layout.minS, layout.maxS).toDouble();

/// Subtitle chunks for dubbed speech: each translated sentence split into short chunks, timed
/// by their share of the sentence's characters (the dub has no word timings).
List<EditItem> dubSubtitleChunks(
  String language,
  String clipId,
  List<({double start, double end, String text})> sentences, {
  int maxWords = 3,
  int maxChars = 18,
}) {
  final out = <EditItem>[];
  for (final s in sentences) {
    final words = s.text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final chunks = <List<String>>[];
    for (final w in words) {
      final last = chunks.isEmpty ? null : chunks.last;
      final chars = last == null ? 0 : last.join(' ').length + 1 + w.length;
      final ended = last != null && RegExp(r'[.!?,;:\u0964]$').hasMatch(last.last);
      if (last == null || last.length >= maxWords || chars > maxChars || ended) {
        chunks.add([w]);
      } else {
        last.add(w);
      }
    }
    final total = chunks.fold<int>(0, (a, c) => a + c.join(' ').length);
    var t = s.start;
    for (final c in chunks) {
      final text = c.join(' ');
      final len = total == 0 ? 0.0 : (s.end - s.start) * text.length / total;
      out.add(
        EditItem(
          id: 'dubsub:$language:$clipId:${t.toStringAsFixed(2)}',
          kind: 'subtitle',
          clipId: clipId,
          start: t,
          end: t + len,
          label: text,
          payload: {'text': text},
        ),
      );
      t += len;
    }
  }
  return out;
}

/// Cuts made for the original speech, made safe for dubbed speech: filler cuts are dropped (the
/// dub has no fillers), a cut that starts a dubbed sentence's slot removes the whole sentence,
/// and any other cut is shortened so it never removes dubbed words.
List<EditItem> cutsForDub(List<EditItem> items, Map<String, List<(double, double)>> dubSpeech) {
  final out = <EditItem>[];
  for (final i in items) {
    if (!i.kind.startsWith('cut.')) {
      out.add(i);
      continue;
    }
    if (i.kind == 'cut.filler') continue;
    var (a, b) = (i.start, i.end);
    for (final (s, e) in dubSpeech[i.clipId] ?? const <(double, double)>[]) {
      if (e <= a || s >= b) continue; // no overlap
      if (s >= a) {
        // The sentence begins inside the cut: for whole-sentence cuts (retakes, off-topic) take
        // all of it; a pause cut stops where the dubbed sentence starts.
        if (i.kind == 'cut.silence') {
          b = s;
        } else {
          b = math.max(b, e);
        }
      } else {
        a = e; // dubbed speech runs into the cut: start the cut after it
      }
    }
    if (b - a >= 0.15) {
      out.add(
        EditItem(
          id: i.id,
          kind: i.kind,
          clipId: i.clipId,
          start: a,
          end: b,
          label: i.label,
          confidence: i.confidence,
          defaultOn: i.defaultOn,
          payload: i.payload,
        ),
      ); // fmt: skip
    }
  }
  return out;
}

/// Every item for a project, in clip order.
List<EditItem> allItems(Map<String, ClipResult> results, List<String> clipOrder, EditSettings s, {ProjectAi? ai}) => [
  for (final id in clipOrder)
    if (results[id] != null) ...[
      ...silenceCuts(id, results[id]!, s.pace),
      ...fillerCuts(id, results[id]!),
      ...subtitleChunks(
        id,
        results[id]!,
        maxWords: s.subtitleWordsPerChunk,
        maxChars: chunkMaxChars(s.subtitleWordsPerChunk),
      ),
    ],
  if (ai != null) ...aiItems(ai, clipOrder.toSet()),
];
