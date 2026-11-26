import '../../core/models.dart';

/// The user's decision on one proposed cut, in source seconds.
class CutEdit {
  const CutEdit({required this.start, required this.end, this.accepted});

  factory CutEdit.fromJson(Map<String, dynamic> j) => CutEdit(
    start: (j['start'] as num).toDouble(),
    end: (j['end'] as num).toDouble(),
    accepted: j['accepted'] as bool?,
  );

  final double start;
  final double end;

  /// null = not reviewed, true = removed from the video, false = kept.
  final bool? accepted;

  CutEdit copyWith({double? start, double? end, bool? accepted}) =>
      CutEdit(start: start ?? this.start, end: end ?? this.end, accepted: accepted ?? this.accepted);

  Map<String, dynamic> toJson() => {'start': start, 'end': end, 'accepted': accepted};

  @override
  bool operator ==(Object other) =>
      other is CutEdit && other.start == start && other.end == end && other.accepted == accepted;

  @override
  int get hashCode => Object.hash(start, end, accepted);
}

/// The user's version of one editorial caption.
class CaptionEdit {
  const CaptionEdit({required this.text, required this.shown});

  factory CaptionEdit.fromJson(Map<String, dynamic> j) =>
      CaptionEdit(text: j['text'] as String, shown: j['shown'] as bool);

  final String text;
  final bool shown;

  CaptionEdit copyWith({String? text, bool? shown}) => CaptionEdit(text: text ?? this.text, shown: shown ?? this.shown);

  Map<String, dynamic> toJson() => {'text': text, 'shown': shown};

  @override
  bool operator ==(Object other) => other is CaptionEdit && other.text == text && other.shown == shown;

  @override
  int get hashCode => Object.hash(text, shown);
}

/// Vertical placement. [y] is the caption block's centre as a fraction of the frame height
/// (manifest `position.y`); null keeps the renderer's bottom safe-zone anchor.
enum CaptionPosition {
  top('Top', 0.22),
  middle('Middle', 0.5),
  bottom('Bottom', null);

  const CaptionPosition(this.label, this.y);
  final String label;
  final double? y;
}

/// Text size, sent as manifest `scale` (the renderer clamps it to 0.75-1.35).
enum CaptionSize {
  small('S', 0.8),
  medium('M', 1.0),
  large('L', 1.25);

  const CaptionSize(this.label, this.scale);
  final String label;
  final double scale;
}

class CaptionStyle {
  const CaptionStyle({this.position = CaptionPosition.bottom, this.size = CaptionSize.medium});

  factory CaptionStyle.fromJson(Map<String, dynamic>? j) => CaptionStyle(
    position: CaptionPosition.values.asNameMap()[j?['position']] ?? CaptionPosition.bottom,
    size: CaptionSize.values.asNameMap()[j?['size']] ?? CaptionSize.medium,
  );

  final CaptionPosition position;
  final CaptionSize size;

  CaptionStyle copyWith({CaptionPosition? position, CaptionSize? size}) =>
      CaptionStyle(position: position ?? this.position, size: size ?? this.size);

  Map<String, dynamic> toJson() => {'position': position.name, 'size': size.name};

  @override
  bool operator ==(Object other) => other is CaptionStyle && other.position == position && other.size == size;

  @override
  int get hashCode => Object.hash(position, size);
}

/// One immutable snapshot of the edit. Undo/redo swaps snapshots; autosave diffs them.
class EditorDoc {
  const EditorDoc({required this.cuts, required this.captions, this.style = const CaptionStyle()});

  factory EditorDoc.fromAnalysis(AnalysisResult a) => EditorDoc(
    cuts: {for (final c in a.cuts) c.id: CutEdit(start: c.start, end: c.end, accepted: c.accepted)},
    captions: {for (final c in a.captions) c.id: CaptionEdit(text: c.text, shown: c.accepted == true && c.isGrounded)},
  );

  factory EditorDoc.fromJson(Map<String, dynamic> j) => EditorDoc(
    cuts: {
      for (final e in (j['cuts'] as Map? ?? const {}).entries)
        e.key as String: CutEdit.fromJson((e.value as Map).cast()),
    },
    captions: {
      for (final e in (j['captions'] as Map? ?? const {}).entries)
        e.key as String: CaptionEdit.fromJson((e.value as Map).cast()),
    },
    style: CaptionStyle.fromJson((j['style'] as Map?)?.cast()),
  );

  final Map<String, CutEdit> cuts;
  final Map<String, CaptionEdit> captions;
  final CaptionStyle style;

  EditorDoc withCut(String id, CutEdit edit) => EditorDoc(cuts: {...cuts, id: edit}, captions: captions, style: style);

  EditorDoc withCaption(String id, CaptionEdit edit) =>
      EditorDoc(cuts: cuts, captions: {...captions, id: edit}, style: style);

  EditorDoc withStyle(CaptionStyle s) => EditorDoc(cuts: cuts, captions: captions, style: s);

  /// This document plus any cut or caption from [server] it does not have yet (e.g. story
  /// analysis finished while the editor was open). Existing entries are never changed.
  EditorDoc withMissingFrom(EditorDoc server) =>
      EditorDoc(cuts: {...server.cuts, ...cuts}, captions: {...server.captions, ...captions}, style: style);

  bool lacksAnyOf(EditorDoc server) =>
      server.cuts.keys.any((k) => !cuts.containsKey(k)) || server.captions.keys.any((k) => !captions.containsKey(k));

  /// Keep only entries that still exist on the server (a re-analysis can remove proposals).
  EditorDoc restrictedTo(AnalysisResult a) {
    final cutIds = {for (final c in a.cuts) c.id};
    final capIds = {for (final c in a.captions) c.id};
    return EditorDoc(
      cuts: {
        for (final e in cuts.entries)
          if (cutIds.contains(e.key)) e.key: e.value,
      },
      captions: {
        for (final e in captions.entries)
          if (capIds.contains(e.key)) e.key: e.value,
      },
      style: style,
    );
  }

  /// [a]'s proposals with this document's decisions applied, in the server's order.
  List<CutProposal> applyCuts(AnalysisResult a) => [
    for (final c in a.cuts)
      if (cuts[c.id] case final e?)
        c.copyWith(start: e.start, end: e.end, accepted: e.accepted, clearAccepted: e.accepted == null)
      else
        c,
  ];

  Map<String, dynamic> toJson() => {
    'cuts': {for (final e in cuts.entries) e.key: e.value.toJson()},
    'captions': {for (final e in captions.entries) e.key: e.value.toJson()},
    'style': style.toJson(),
  };

  bool sameContentAs(EditorDoc o) => style == o.style && _mapEq(cuts, o.cuts) && _mapEq(captions, o.captions);

  static bool _mapEq<V>(Map<String, V> a, Map<String, V> b) =>
      a.length == b.length && a.entries.every((e) => b.containsKey(e.key) && b[e.key] == e.value);
}

/// Linear undo/redo over [EditorDoc] snapshots.
class EditHistory {
  EditHistory(this._current);

  static const limit = 100;
  EditorDoc _current;
  final _undo = <EditorDoc>[];
  final _redo = <EditorDoc>[];

  EditorDoc get current => _current;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// Add server-side items that appeared after opening, in every snapshot, so undo/redo
  /// never removes them. Not an undoable step.
  void absorb(EditorDoc server) {
    _current = _current.withMissingFrom(server);
    for (final stack in [_undo, _redo]) {
      for (var i = 0; i < stack.length; i++) {
        stack[i] = stack[i].withMissingFrom(server);
      }
    }
  }

  /// Record [next] as a new step. No-op when nothing changed.
  bool push(EditorDoc next) {
    if (next.sameContentAs(_current)) return false;
    _undo.add(_current);
    if (_undo.length > limit) _undo.removeAt(0);
    _redo.clear();
    _current = next;
    return true;
  }

  bool undo() {
    if (_undo.isEmpty) return false;
    _redo.add(_current);
    _current = _undo.removeLast();
    return true;
  }

  bool redo() {
    if (_redo.isEmpty) return false;
    _undo.add(_current);
    _current = _redo.removeLast();
    return true;
  }
}
