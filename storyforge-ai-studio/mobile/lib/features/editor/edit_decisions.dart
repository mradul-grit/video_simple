import '../../core/models.dart';
import 'caption_layout.dart';
import 'edit_plan.dart';
import 'editor_doc.dart';

/// The one set of editing decisions. The timeline, the preview and every export read this
/// object, so they cannot disagree about cuts, captions, caption style or audio.
///
/// Caption visibility follows the renderer exactly (backend/app/services/captions.py layout):
/// a caption is cut into pieces by the kept ranges, pieces shorter than [minPieceSeconds] are
/// dropped, and a caption that starts ends the previous one.
class EditDecisions {
  EditDecisions._({
    required this.sourceDuration,
    required this.cuts,
    required this.keep,
    required this.removed,
    required this.captions,
    required this.style,
    required this.audio,
  });

  /// Resolve [doc] (the user's edit) against [analysis] (the AI proposals).
  factory EditDecisions.resolve({
    required EditorDoc doc,
    required AnalysisResult analysis,
    required double sourceDuration,
    required AudioPreset audio,
    Map<(String, double), List<String>>? lineCache,
  }) {
    final cuts = doc.applyCuts(analysis);
    final keep = keepRanges(sourceDuration, cuts);
    final scale = doc.style.size.scale;
    final cache = lineCache ?? <(String, double), List<String>>{};
    final captions = [
      for (final c in analysis.captions)
        if (doc.captions[c.id] case final e? when e.shown && c.isGrounded)
          CaptionItem(
            start: c.start,
            end: c.end,
            text: e.text,
            segmentIds: c.segmentIds,
            lines: cache.putIfAbsent((e.text, scale), () => layoutCaption(e.text, scale: scale)),
          ),
    ];
    return EditDecisions._(
      sourceDuration: sourceDuration,
      cuts: cuts,
      keep: keep,
      removed: _complement(sourceDuration, keep),
      captions: captions,
      style: doc.style,
      audio: audio,
    );
  }

  /// Must equal captions.MIN_PIECE_SECONDS in the renderer.
  static const minPieceSeconds = 0.2;

  final double sourceDuration;

  /// Every proposal with the user's decision and bounds applied (what the timeline draws).
  final List<CutProposal> cuts;

  /// Source ranges that play and export, in order.
  final List<TimeRange> keep;

  /// Source ranges the preview skips (the complement of [keep]).
  final List<TimeRange> removed;

  /// Captions shown in the video, with their line breaks.
  final List<CaptionItem> captions;
  final CaptionStyle style;
  final AudioPreset audio;

  double get resultDuration => keep.fold(0, (s, r) => s + r.duration);
  int get pendingCuts => cuts.where((c) => c.accepted == null).length;
  bool get isEmpty => keep.isEmpty;

  /// The caption on screen at source time [s], by the renderer's rules; null if none.
  CaptionItem? captionAt(double s) => _schedule.where((p) => s >= p.start && s < p.end).firstOrNull?.caption;

  /// Visible caption pieces in source time, already cut, filtered and de-overlapped.
  late final List<({double start, double end, CaptionItem caption})> _schedule = _buildSchedule();

  List<({double start, double end, CaptionItem caption})> _buildSchedule() {
    // Work in output time like the renderer, then map back to source time for the preview.
    final pieces = <({double outStart, double outEnd, double offset, CaptionItem caption})>[];
    for (final c in captions) {
      var offset = 0.0;
      for (final r in keep) {
        final a = c.start > r.start ? c.start : r.start;
        final b = c.end < r.end ? c.end : r.end;
        if (b - a >= minPieceSeconds) {
          pieces.add((
            outStart: offset + a - r.start,
            outEnd: offset + b - r.start,
            offset: offset - r.start,
            caption: c,
          ));
        }
        offset += r.duration;
      }
    }
    pieces.sort((x, y) => x.outStart != y.outStart ? x.outStart.compareTo(y.outStart) : x.outEnd.compareTo(y.outEnd));
    final out = <({double start, double end, CaptionItem caption})>[];
    for (var i = 0; i < pieces.length; i++) {
      final p = pieces[i];
      var end = p.outEnd;
      for (final n in pieces.skip(i + 1)) {
        if (n.outStart > p.outStart && n.outStart < end) end = n.outStart;
      }
      if (end - p.outStart >= minPieceSeconds) {
        out.add((start: p.outStart - p.offset, end: end - p.offset, caption: p.caption));
      }
    }
    return out;
  }

  /// Schema-valid EditManifest v1.0 for the server renderer (and the device exporter).
  Map<String, dynamic> toManifest({required String projectId, required String mediaId}) => buildManifest(
    projectId: projectId,
    mediaId: mediaId,
    keep: keep,
    audio: audio,
    captions: captions,
    captionY: style.position.y,
    captionScale: style.size.scale,
    sourceDuration: sourceDuration,
  );

  static List<TimeRange> _complement(double duration, List<TimeRange> keep) {
    final out = <TimeRange>[];
    var cursor = 0.0;
    for (final k in keep) {
      if (k.start > cursor) out.add(TimeRange(cursor, k.start));
      cursor = k.end;
    }
    if (duration > cursor) out.add(TimeRange(cursor, duration));
    return out;
  }
}
