import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/models.dart';
import '../../shared/widgets.dart';

/// Shortest cut a handle drag can leave (seconds).
const minCutSeconds = 0.1;

enum _Edge { start, end }

/// Source-time timeline: tap to seek, tap a cut to select it, drag the selected cut's
/// start/end handles to adjust it. Captions are drawn underneath; the playhead on top.
class CutTimeline extends StatefulWidget {
  const CutTimeline({
    super.key,
    required this.duration,
    required this.cuts,
    required this.captions,
    required this.isShown,
    required this.position,
    required this.selectedCutId,
    required this.onSeek,
    required this.onSelect,
    required this.onAdjust,
  });

  final double duration;
  final List<CutProposal> cuts;
  final List<EditorialCaption> captions;
  final bool Function(EditorialCaption) isShown;
  final ValueListenable<double> position;
  final String? selectedCutId;
  final ValueChanged<double> onSeek;
  final ValueChanged<String?> onSelect;

  /// Called once per drag, when the finger lifts, with the new bounds.
  final void Function(String cutId, double start, double end) onAdjust;

  static const height = 68.0;

  /// Touch radius around each handle (44 dp target). Taps outside it seek or select as usual.
  static const handleHitPx = 22.0;

  @override
  State<CutTimeline> createState() => _CutTimelineState();
}

class _CutTimelineState extends State<CutTimeline> {
  _Edge? _edge;
  double? _dragStart;
  double? _dragEnd;
  CutProposal? get _selected => widget.cuts.where((c) => c.id == widget.selectedCutId).firstOrNull;

  double _sec(double dx, double width) => (dx / width).clamp(0.0, 1.0) * widget.duration;
  double _x(double s, double width) => widget.duration <= 0 ? 0 : (s / widget.duration).clamp(0.0, 1.0) * width;

  void _tap(Offset p, double width) {
    final s = _sec(p.dx, width);
    final hits =
        widget.cuts.where((c) => s >= c.start && s <= c.end).toList()
          ..sort((a, b) => (a.end - a.start).compareTo(b.end - b.start));
    if (hits.isNotEmpty) {
      widget.onSelect(hits.first.id);
      widget.onSeek(hits.first.start);
    } else {
      widget.onSelect(null);
      widget.onSeek(s);
    }
  }

  /// Which handle of the selected cut is under [dx], or null. Nearest wins when the cut is short.
  _Edge? _edgeAt(double dx, double width) {
    final c = _selected;
    if (c == null || widget.duration <= 0) return null;
    final ds = (dx - _x(c.start, width)).abs();
    final de = (dx - _x(c.end, width)).abs();
    if (min(ds, de) > CutTimeline.handleHitPx) return null;
    return ds <= de ? _Edge.start : _Edge.end;
  }

  // Handle drag: starts on pointer-down (no touch slop), so even a 0.1 s nudge works.
  void _handleBegin(double dx, double width) {
    final c = _selected;
    final edge = _edgeAt(dx, width);
    if (c == null || edge == null) return;
    setState(() {
      _edge = edge;
      _dragStart = c.start;
      _dragEnd = c.end;
    });
  }

  void _handleUpdate(double dx, double width) {
    if (_edge == null) return;
    final s = _sec(dx, width);
    setState(() {
      if (_edge == _Edge.start) {
        _dragStart = s.clamp(0.0, _dragEnd! - minCutSeconds);
      } else {
        _dragEnd = s.clamp(_dragStart! + minCutSeconds, widget.duration);
      }
    });
    widget.onSeek(_edge == _Edge.start ? _dragStart! : _dragEnd!);
  }

  void _handleEnd({required bool commit}) {
    final c = _selected;
    if (commit && _edge != null && c != null && _dragStart != null && _dragEnd != null) {
      final start = double.parse(_dragStart!.toStringAsFixed(2));
      final end = double.parse(_dragEnd!.toStringAsFixed(2));
      if (start != c.start || end != c.end) widget.onAdjust(c.id, start, end);
    }
    if (mounted) {
      setState(() {
        _edge = null;
        _dragStart = _dragEnd = null;
      });
    }
  }

  // Scrub drag (anywhere that is not a handle): normal touch slop, seeks as you move.
  void _scrubUpdate(Offset p, double width) => widget.onSeek(_sec(p.dx, width));

  @override
  Widget build(BuildContext context) {
    final sel = _selected;
    return Semantics(
      label:
          'Timeline, ${formatDuration(widget.duration)} long. '
          '${sel == null ? 'Tap a cut to select it.' : 'Selected cut ${formatDuration(sel.start)} to ${formatDuration(sel.end)}; drag its handles to adjust.'}',
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          return RawGestureDetector(
            key: const Key('cut-timeline'),
            behavior: HitTestBehavior.opaque,
            gestures: {
              // Wins the arena the moment a finger lands on a handle, so neither the touch
              // slop nor the page's vertical scroll can steal a short or slightly diagonal drag.
              _HandleDragRecognizer: GestureRecognizerFactoryWithHandlers<_HandleDragRecognizer>(
                () => _HandleDragRecognizer(),
                (r) =>
                    r
                      ..hitsHandle = ((p) => _edgeAt(p.dx, w) != null)
                      ..onBegin = ((p) => _handleBegin(p.dx, w))
                      ..onMove = ((p) => _handleUpdate(p.dx, w))
                      ..onEnd = (() => _handleEnd(commit: true))
                      ..onAbort = (() => _handleEnd(commit: false)),
              ),
              TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                () => TapGestureRecognizer(),
                (r) => r.onTapUp = (d) => _tap(d.localPosition, w),
              ),
              HorizontalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
                () => HorizontalDragGestureRecognizer(),
                (r) =>
                    r
                      ..dragStartBehavior = DragStartBehavior.down
                      ..onStart = ((d) => _scrubUpdate(d.localPosition, w))
                      ..onUpdate = ((d) => _scrubUpdate(d.localPosition, w)),
              ),
            },
            child: ValueListenableBuilder<double>(
              valueListenable: widget.position,
              builder:
                  (context, pos, _) => CustomPaint(
                    size: Size(w, CutTimeline.height),
                    painter: _TimelinePainter(
                      duration: widget.duration,
                      cuts: widget.cuts,
                      captions: widget.captions,
                      isShown: widget.isShown,
                      selectedId: widget.selectedCutId,
                      dragStart: _dragStart,
                      dragEnd: _dragEnd,
                      position: pos,
                    ),
                  ),
            ),
          );
        },
      ),
    );
  }
}

/// Tracks one pointer that went down on a cut handle. It accepts immediately (before any
/// slop) and reports every move until the finger lifts or the system cancels the touch.
class _HandleDragRecognizer extends OneSequenceGestureRecognizer {
  bool Function(Offset local)? hitsHandle;
  void Function(Offset local)? onBegin;
  void Function(Offset local)? onMove;
  VoidCallback? onEnd;
  VoidCallback? onAbort;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      (hitsHandle?.call(event.localPosition) ?? false) && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    onBegin?.call(event.localPosition);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      onMove?.call(event.localPosition);
    } else if (event is PointerUpEvent) {
      onEnd?.call();
      stopTrackingPointer(event.pointer);
    } else if (event is PointerCancelEvent) {
      onAbort?.call();
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'cut handle drag';
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({
    required this.duration,
    required this.cuts,
    required this.captions,
    required this.isShown,
    required this.selectedId,
    required this.dragStart,
    required this.dragEnd,
    required this.position,
  });

  final double duration;
  final List<CutProposal> cuts;
  final List<EditorialCaption> captions;
  final bool Function(EditorialCaption) isShown;
  final String? selectedId;
  final double? dragStart;
  final double? dragEnd;
  final double position;

  static const _top = 10.0;
  static const _bar = 38.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (duration <= 0) return;
    double x(double s) => (s / duration).clamp(0.0, 1.0) * size.width;
    final track = Rect.fromLTWH(0, _top, size.width, _bar);
    canvas.drawRRect(RRect.fromRectAndRadius(track, const Radius.circular(6)), Paint()..color = SfColors.surfaceRaised);

    CutProposal? selected;
    for (final c in cuts) {
      if (c.id == selectedId) {
        selected = c;
        continue;
      }
      _drawCut(canvas, Rect.fromLTRB(x(c.start), _top, x(c.end), _top + _bar), c.accepted);
    }
    if (selected != null) {
      final s = dragStart ?? selected.start;
      final e = dragEnd ?? selected.end;
      final rect = Rect.fromLTRB(x(s), _top, x(e), _top + _bar);
      _drawCut(canvas, rect, selected.accepted);
      canvas.drawRect(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = SfColors.textPrimary,
      );
      for (final hx in [rect.left, rect.right]) {
        final handle = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(hx, _top + _bar / 2), width: 12, height: _bar + 12),
          const Radius.circular(4),
        );
        canvas.drawRRect(handle, Paint()..color = SfColors.textPrimary);
        final grip =
            Paint()
              ..color = SfColors.canvas
              ..strokeWidth = 1.5;
        for (final dy in [-6.0, 0.0, 6.0]) {
          canvas.drawLine(Offset(hx - 3, _top + _bar / 2 + dy), Offset(hx + 3, _top + _bar / 2 + dy), grip);
        }
      }
    }

    for (final c in captions) {
      final shown = isShown(c);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(x(c.start), _top + _bar + 8, max(x(c.end), x(c.start) + 2), _top + _bar + 16),
          const Radius.circular(3),
        ),
        Paint()..color = shown ? SfColors.accent : SfColors.textSecondary.withValues(alpha: 0.35),
      );
    }

    final px = x(position);
    final head =
        Paint()
          ..color = SfColors.accent
          ..strokeWidth = 2;
    canvas.drawLine(Offset(px, 2), Offset(px, _top + _bar + 4), head);
    canvas.drawPath(
      Path()
        ..moveTo(px - 5, 0)
        ..lineTo(px + 5, 0)
        ..lineTo(px, 7)
        ..close(),
      head,
    );
  }

  void _drawCut(Canvas canvas, Rect rect, bool? accepted) {
    final color = switch (accepted) {
      true => SfColors.danger.withValues(alpha: 0.55),
      null => SfColors.warning.withValues(alpha: 0.30),
      false => SfColors.success.withValues(alpha: 0.18),
    };
    canvas.drawRect(rect, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _TimelinePainter o) =>
      o.position != position ||
      o.dragStart != dragStart ||
      o.dragEnd != dragEnd ||
      o.selectedId != selectedId ||
      !identical(o.cuts, cuts) ||
      !identical(o.captions, captions) ||
      o.duration != duration;
}
