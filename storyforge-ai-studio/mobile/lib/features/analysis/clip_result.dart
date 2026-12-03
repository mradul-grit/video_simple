/// One clip's analysis as returned by the server (result format version 1). Clip seconds.
class ClipWord {
  const ClipWord(this.text, this.start, this.end, this.prob);

  factory ClipWord.fromJson(Map<String, dynamic> j) =>
      ClipWord(j['w'] as String, _d(j['s']), _d(j['e']), j['p'] == null ? null : _d(j['p']));

  final String text;
  final double start;
  final double end;
  final double? prob;
}

class ClipSegment {
  const ClipSegment({
    required this.start,
    required this.end,
    required this.text,
    this.confidence,
    this.words = const [],
  });

  factory ClipSegment.fromJson(Map<String, dynamic> j) => ClipSegment(
    start: _d(j['start']),
    end: _d(j['end']),
    text: j['text'] as String,
    confidence: j['confidence'] == null ? null : _d(j['confidence']),
    words: [for (final w in (j['words'] as List? ?? const [])) ClipWord.fromJson((w as Map).cast())],
  );

  final double start;
  final double end;
  final String text;
  final double? confidence;
  final List<ClipWord> words;
}

class ClipPause {
  const ClipPause(this.start, this.end, this.confidence);

  factory ClipPause.fromJson(Map<String, dynamic> j) =>
      ClipPause(_d(j['start']), _d(j['end']), j['confidence'] == null ? 0.9 : _d(j['confidence']));

  final double start;
  final double end;

  /// 0.9 when the gap between words is also measured as quiet; 0.5 when there is sound in it.
  final double confidence;

  double get length => end - start;
}

class ClipFiller {
  const ClipFiller(this.start, this.end, this.label, this.confidence);

  factory ClipFiller.fromJson(Map<String, dynamic> j) =>
      ClipFiller(_d(j['start']), _d(j['end']), j['label'] as String? ?? 'Filler', _d(j['confidence'] ?? 0.8));

  final double start;
  final double end;
  final String label;
  final double confidence;
}

class ClipResult {
  const ClipResult({
    required this.durationS,
    required this.language,
    required this.languageProbability,
    required this.segments,
    required this.pauses,
    required this.fillers,
    required this.speech,
    required this.provenance,
  });

  factory ClipResult.fromJson(Map<String, dynamic> j) => ClipResult(
    durationS: _d(j['duration_s']),
    language: j['language'] as String?,
    languageProbability: j['language_probability'] == null ? null : _d(j['language_probability']),
    segments: [for (final s in (j['segments'] as List? ?? const [])) ClipSegment.fromJson((s as Map).cast())],
    pauses: [for (final p in (j['pauses'] as List? ?? const [])) ClipPause.fromJson((p as Map).cast())],
    fillers: [for (final f in (j['fillers'] as List? ?? const [])) ClipFiller.fromJson((f as Map).cast())],
    speech: [for (final r in (j['speech'] as List? ?? const [])) (_d((r as List)[0]), _d(r[1]))],
    provenance: ((j['provenance'] as Map?) ?? const {}).cast<String, dynamic>(),
  );

  final double durationS;
  final String? language;
  final double? languageProbability;
  final List<ClipSegment> segments;
  final List<ClipPause> pauses;
  final List<ClipFiller> fillers;
  final List<(double, double)> speech;
  final Map<String, dynamic> provenance;

  Iterable<ClipWord> get words => segments.expand((s) => s.words);

  bool get isDemo => provenance['is_demo'] == true;
}

double _d(Object? v) => (v as num).toDouble();
