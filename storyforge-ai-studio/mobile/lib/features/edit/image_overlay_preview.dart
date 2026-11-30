import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../editor/render_plan.dart';

/// A picture on the output timeline, as the plan places it.
class PreviewImage {
  const PreviewImage({
    required this.id,
    required this.start,
    required this.end,
    required this.path,
    required this.card,
    required this.x,
    required this.y,
    required this.scale,
  });

  /// The image moment (suggestion) id.
  final String id;
  final double start;
  final double end;
  final String path;
  final bool card;
  final double x;
  final double y;
  final double scale;
}

/// The pictures in [plan], in output time.
List<PreviewImage> previewImages(RenderPlan plan) => [
  for (final o in ((plan.json['overlays'] as Map?)?['images'] as List?) ?? const [])
    if ((o as Map)['payload'] case final Map p when p['path'] is String)
      PreviewImage(
        id: o['suggestion_id'] as String,
        start: (o['start'] as num).toDouble(),
        end: (o['end'] as num).toDouble(),
        path: p['path'] as String,
        card: p['layout'] == 'card',
        x: (p['x'] as num?)?.toDouble() ?? 0.5,
        y: (p['y'] as num?)?.toDouble() ?? (p['layout'] == 'card' ? 0.36 : 0.5),
        scale: (p['scale'] as num?)?.toDouble() ?? 1,
      ),
];

/// Limits for a picture's placement. Full screen must keep covering the frame.
({double x, double y, double scale}) clampPlacement({
  required bool card,
  required double x,
  required double y,
  required double scale,
}) {
  if (card) {
    final s = scale.clamp(0.35, 1.8).toDouble();
    return (x: x.clamp(0.05, 0.95).toDouble(), y: y.clamp(0.05, 0.95).toDouble(), scale: s);
  }
  final s = scale.clamp(1.0, 3.0).toDouble();
  final room = (s - 1) / 2; // how far the centre can move before an edge shows
  return (x: x.clamp(0.5 - room, 0.5 + room).toDouble(), y: y.clamp(0.5 - room, 0.5 + room).toDouble(), scale: s);
}

/// Draws the active picture over the preview exactly as the export does (ImageOverlay.kt: the
/// slow push-in or the card pop, the fades, the card's edge and shadow), and lets the user drag
/// it with one finger and resize it with two. The new place is reported when the fingers lift.
class ImageOverlayPreview extends StatefulWidget {
  const ImageOverlayPreview({
    super.key,
    required this.images,
    required this.positionS,
    required this.editable,
    required this.onPlaced,
  });

  final List<PreviewImage> images;
  final double positionS;

  /// Paused: show the outline that says "you can move this".
  final bool editable;
  final void Function(String id, double x, double y, double scale) onPlaced;

  @override
  State<ImageOverlayPreview> createState() => _ImageOverlayPreviewState();
}

class _ImageOverlayPreviewState extends State<ImageOverlayPreview> {
  static final _aspects = <String, double>{};
  final _pending = <String>{};

  PreviewImage? _dragging;
  late ({double x, double y, double scale}) _place;
  late ({double x, double y, double scale}) _startPlace;
  Offset _startFocal = Offset.zero;

  /// Where the first finger touched (see SubtitleOverlay): keeps the picture under the finger.
  Offset? _down;

  /// Places just reported per picture, until the plan catches up (see SubtitleOverlay).
  final _committed = <String, ({double x, double y, double scale})>{};

  @override
  void didUpdateWidget(ImageOverlayPreview old) {
    super.didUpdateWidget(old);
    if (!identical(old.images, widget.images)) _committed.clear();
  }

  ({double x, double y, double scale}) _placeOf(PreviewImage i) => _committed[i.id] ?? (x: i.x, y: i.y, scale: i.scale);

  void _resolveAspect(String path) {
    if (_aspects.containsKey(path) || !_pending.add(path)) return;
    final stream = FileImage(File(path)).resolve(ImageConfiguration.empty);
    late final ImageStreamListener l;
    l = ImageStreamListener((info, _) {
      _aspects[path] = info.image.width / math.max(1, info.image.height);
      stream.removeListener(l);
      if (mounted) setState(() {});
    }, onError: (_, _) => stream.removeListener(l));
    stream.addListener(l);
  }

  @override
  Widget build(BuildContext context) {
    PreviewImage? active = _dragging;
    if (active == null) {
      for (final i in widget.images) {
        if (widget.positionS >= i.start && widget.positionS < i.end) {
          active = i;
          break;
        }
      }
    }
    if (active == null) return const SizedBox.expand();
    final img = active;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        final k = math.min(w, h) / 1080;
        final place = _dragging != null ? _place : _placeOf(img);

        // Same timing as the export.
        final len = math.max(0.001, img.end - img.start);
        final t = (widget.positionS - img.start).clamp(0.0, len).toDouble();
        final p = t / len;
        final fade = math.min(0.3, len / 3);
        final alpha =
            _dragging != null
                ? 1.0
                : math.min(1.0, math.min(t / fade, (img.end - widget.positionS) / fade)).clamp(0.0, 1.0);

        late final double boxW, boxH, s;
        late final Widget content;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        if (img.card) {
          _resolveAspect(img.path);
          final a = _aspects[img.path] ?? 4 / 3;
          final cw = math.min(w * 0.86, h * 0.40 * a), ch = cw / a;
          final pad = 36 * k, edge = 6 * k, radius = 32 * k;
          boxW = cw + 2 * pad;
          boxH = ch + 2 * pad;
          final pop = 0.92 + 0.08 * (1 - math.pow(1 - (t / fade).clamp(0.0, 1.0), 2));
          s = (_dragging != null ? 1.0 : pop * (1 + 0.03 * p)) * place.scale;
          content = Padding(
            padding: EdgeInsets.all(pad),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(radius),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .47),
                    blurRadius: pad * 0.8,
                    offset: Offset(0, pad * 0.3),
                  ),
                ],
              ),
              child: Padding(
                padding: EdgeInsets.all(edge),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(radius - edge),
                  child: Image.file(
                    File(img.path),
                    fit: BoxFit.fill,
                    cacheWidth: (cw * dpr).round(),
                    gaplessPlayback: true,
                  ),
                ),
              ),
            ),
          );
        } else {
          boxW = w;
          boxH = h;
          s = (_dragging != null ? 1.0 : 1 + 0.07 * p) * place.scale;
          content = Image.file(File(img.path), fit: BoxFit.cover, cacheWidth: (w * dpr).round(), gaplessPlayback: true);
        }

        final outline = _dragging != null || widget.editable;
        return ClipRect(
          child: Stack(
            children: [
              Positioned(
                left: place.x * w - boxW / 2,
                top: place.y * h - boxH / 2,
                width: boxW,
                height: boxH,
                child: Transform.scale(
                  scale: s,
                  child: Listener(
                    onPointerDown: (e) => _down ??= e.position,
                    onPointerUp: (_) => _down = null,
                    onPointerCancel: (_) => _down = null,
                    child: GestureDetector(
                      key: Key('image-overlay-${img.id}'),
                      behavior: HitTestBehavior.opaque,
                      onScaleStart:
                          (d) => setState(() {
                            _dragging = img;
                            _startPlace = _place = _placeOf(img);
                            _startFocal = d.pointerCount == 1 ? (_down ?? d.focalPoint) : d.focalPoint;
                          }),
                      onScaleUpdate:
                          (d) => setState(() {
                            final delta = d.focalPoint - _startFocal;
                            _place = clampPlacement(
                              card: img.card,
                              x: _startPlace.x + delta.dx / w,
                              y: _startPlace.y + delta.dy / h,
                              scale: _startPlace.scale * d.scale,
                            );
                          }),
                      onScaleEnd: (_) {
                        final done = _place;
                        setState(() => _dragging = null);
                        if (done == _placeOf(img)) return; // a touch that moved nothing
                        _committed[img.id] = done;
                        widget.onPlaced(img.id, done.x, done.y, done.scale);
                      },
                      child: Opacity(
                        opacity: alpha,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            content,
                            if (outline)
                              IgnorePointer(
                                child: Container(
                                  margin: img.card ? EdgeInsets.all(30 * k) : EdgeInsets.zero,
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: _dragging != null ? SfColors.accent : Colors.white.withValues(alpha: .55),
                                      width: (_dragging != null ? 2.5 : 1.2) / s,
                                    ),
                                    borderRadius: BorderRadius.circular(img.card ? 34 * k : 0),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
