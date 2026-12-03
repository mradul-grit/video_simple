import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../editor/render_plan.dart' show CropRect;
import '../projects/clip_importer.dart';
import 'user_media.dart';

/// Crop presets. [pixelAspect] is width / height of the cropped picture; null = free.
enum CropPreset {
  free('Free', null),
  original('Original', -1),
  square('1:1', 1),
  portrait45('4:5', 4 / 5),
  story('9:16', 9 / 16),
  wide('16:9', 16 / 9);

  const CropPreset(this.label, this.pixelAspect);
  final String label;
  final double? pixelAspect;
}

/// Keeps [r] inside the picture, at least 10% in each direction, and (when [aspect] is set) at that
/// pixel aspect. [srcAspect] is the whole picture's width / height.
CropRect fitCrop(CropRect r, {double? aspect, required double srcAspect}) {
  var w = r.w.clamp(0.1, 1.0).toDouble();
  var h = r.h.clamp(0.1, 1.0).toDouble();
  if (aspect != null) {
    // pixel aspect = (w * srcW) / (h * srcH) = (w / h) * srcAspect
    h = w * srcAspect / aspect;
    if (h > 1) {
      h = 1;
      w = h * aspect / srcAspect;
    }
    if (h < 0.1) {
      h = 0.1;
      w = h * aspect / srcAspect;
    }
  }
  final x = r.x.clamp(0.0, 1 - w).toDouble();
  final y = r.y.clamp(0.0, 1 - h).toDouble();
  return CropRect(x, y, w, h);
}

/// The largest crop of [preset] around [centre] (fractions of the picture).
CropRect presetCrop(CropPreset preset, {required double srcAspect, required Offset centre}) {
  final a = preset.pixelAspect == -1 ? srcAspect : preset.pixelAspect;
  if (a == null) return const CropRect(0, 0, 1, 1);
  var w = 1.0, h = srcAspect / a;
  if (h > 1) {
    h = 1;
    w = a / srcAspect;
  }
  return fitCrop(CropRect(centre.dx - w / 2, centre.dy - h / 2, w, h), aspect: a, srcAspect: srcAspect);
}

/// Opens the crop screen for [m]; returns the chosen crop (null = the whole picture), or `false`
/// wrapped in a record when the user cancelled.
Future<({bool changed, CropRect? crop})> showVideoCrop(BuildContext context, UserMedia m, String thumbDir) async {
  final r = await Navigator.of(context).push<CropRect?>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => VideoCropScreen(media: m, thumbDir: thumbDir)),
  );
  if (r == null) return (changed: false, crop: null);
  final full = r.x <= 0.001 && r.y <= 0.001 && r.w >= 0.999 && r.h >= 0.999;
  return (changed: true, crop: full ? null : r);
}

class VideoCropScreen extends ConsumerStatefulWidget {
  const VideoCropScreen({super.key, required this.media, required this.thumbDir});

  final UserMedia media;
  final String thumbDir;

  @override
  ConsumerState<VideoCropScreen> createState() => _VideoCropScreenState();
}

class _VideoCropScreenState extends ConsumerState<VideoCropScreen> {
  late CropRect _rect = widget.media.crop ?? const CropRect(0, 0, 1, 1);
  CropPreset _preset = CropPreset.free;
  String? _thumb;
  String? _error;
  double _lastScale = 1;

  double get _srcAspect => widget.media.srcW / math.max(1, widget.media.srcH);
  double? get _lock =>
      _preset == CropPreset.free ? null : (_preset.pixelAspect == -1 ? _srcAspect : _preset.pixelAspect);

  @override
  void initState() {
    super.initState();
    _loadThumb();
  }

  Future<void> _loadThumb() async {
    try {
      final files = await ref
          .read(mediaEngineProvider)
          .thumbnails(widget.media.path, outDir: widget.thumbDir, count: 1, maxSize: 1000);
      if (mounted) setState(() => _thumb = files.isEmpty ? null : files.first);
    } on Object {
      if (mounted) setState(() => _error = 'This video\'s picture could not be loaded. You can still pick a shape.');
    }
  }

  void _set(CropRect r) => setState(() => _rect = fitCrop(r, aspect: _lock, srcAspect: _srcAspect));

  void _choose(CropPreset p) {
    setState(() {
      _preset = p;
      _rect = presetCrop(p, srcAspect: _srcAspect, centre: Offset(_rect.x + _rect.w / 2, _rect.y + _rect.h / 2));
    });
  }

  /// Drag a corner: the opposite corner stays where it is.
  void _corner(int corner, Offset delta, Size box) {
    final dx = delta.dx / box.width, dy = delta.dy / box.height;
    var l = _rect.x, t = _rect.y, r = _rect.x + _rect.w, b = _rect.y + _rect.h;
    if (corner == 0 || corner == 2) {
      l += dx;
    } else {
      r += dx;
    }
    if (corner == 0 || corner == 1) {
      t += dy;
    } else {
      b += dy;
    }
    l = l.clamp(0.0, r - 0.1).toDouble();
    t = t.clamp(0.0, b - 0.1).toDouble();
    r = r.clamp(l + 0.1, 1.0).toDouble();
    b = b.clamp(t + 0.1, 1.0).toDouble();
    var w = r - l, h = b - t;
    final a = _lock;
    if (a != null) {
      h = w * _srcAspect / a;
      if (corner == 0 || corner == 1) t = b - h; // the bottom edge is fixed
    }
    _set(CropRect(corner == 0 || corner == 2 ? r - w : l, t, w, h));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Crop video'),
        actions: [
          TextButton(
            key: const Key('crop-reset'),
            onPressed:
                () => setState(() {
                  _preset = CropPreset.free;
                  _rect = const CropRect(0, 0, 1, 1);
                }),
            child: const Text('Reset'),
          ),
          TextButton(
            key: const Key('crop-done'),
            onPressed: () => Navigator.pop(context, _rect),
            child: const Text('Done'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(SfSpace.md),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: _srcAspect,
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final size = Size(box.maxWidth, box.maxHeight);
                        final px = Rect.fromLTWH(
                          _rect.x * size.width,
                          _rect.y * size.height,
                          _rect.w * size.width,
                          _rect.h * size.height,
                        );
                        return Stack(
                          children: [
                            Positioned.fill(
                              child:
                                  _thumb == null
                                      ? const ColoredBox(
                                        color: SfColors.surfaceRaised,
                                        child: Center(child: Icon(Icons.movie_outlined, size: 48)),
                                      )
                                      : Image.file(File(_thumb!), fit: BoxFit.fill),
                            ),
                            Positioned.fill(child: CustomPaint(painter: _DimPainter(px))),
                            Positioned.fromRect(
                              rect: px,
                              child: GestureDetector(
                                key: const Key('crop-area'),
                                behavior: HitTestBehavior.opaque,
                                onScaleStart: (_) => _lastScale = 1,
                                onScaleUpdate: (d) {
                                  final k = d.scale / _lastScale;
                                  _lastScale = d.scale;
                                  final cx = _rect.x + _rect.w / 2 + d.focalPointDelta.dx / size.width;
                                  final cy = _rect.y + _rect.h / 2 + d.focalPointDelta.dy / size.height;
                                  final w = _rect.w * k, h = _rect.h * k;
                                  _set(CropRect(cx - w / 2, cy - h / 2, w, h));
                                },
                                child: DecoratedBox(
                                  decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 2)),
                                  child: CustomPaint(painter: _GridPainter()),
                                ),
                              ),
                            ),
                            for (var c = 0; c < 4; c++)
                              Positioned(
                                left: (c == 0 || c == 2 ? px.left : px.right) - 18,
                                top: (c == 0 || c == 1 ? px.top : px.bottom) - 18,
                                width: 36,
                                height: 36,
                                child: GestureDetector(
                                  key: Key('crop-corner-$c'),
                                  behavior: HitTestBehavior.opaque,
                                  onPanUpdate: (d) => _corner(c, d.delta, size),
                                  child: Center(
                                    child: Container(
                                      width: 14,
                                      height: 14,
                                      decoration: BoxDecoration(
                                        color: SfColors.accent,
                                        shape: BoxShape.circle,
                                        border: Border.all(color: Colors.white, width: 2),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
            if (_error != null)
              Padding(padding: const EdgeInsets.all(SfSpace.sm), child: Text(_error!, style: t.bodySmall)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SfSpace.md),
              child: Wrap(
                spacing: SfSpace.sm,
                children: [
                  for (final p in CropPreset.values)
                    ChoiceChip(
                      key: Key('crop-${p.name}'),
                      label: Text(p.label),
                      selected: _preset == p,
                      onSelected: (_) => _choose(p),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(SfSpace.md),
              child: Text('Drag the box to move it, pinch to resize it, or drag a corner.', style: t.bodySmall),
            ),
          ],
        ),
      ),
    );
  }
}

class _DimPainter extends CustomPainter {
  _DimPainter(this.hole);
  final Rect hole;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = Colors.black.withValues(alpha: .55);
    canvas.drawPath(
      Path()
        ..addRect(Offset.zero & size)
        ..addRect(hole)
        ..fillType = PathFillType.evenOdd,
      p,
    );
  }

  @override
  bool shouldRepaint(_DimPainter old) => old.hole != hole;
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p =
        Paint()
          ..color = Colors.white.withValues(alpha: .35)
          ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      canvas.drawLine(Offset(size.width * i / 3, 0), Offset(size.width * i / 3, size.height), p);
      canvas.drawLine(Offset(0, size.height * i / 3), Offset(size.width, size.height * i / 3), p);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => false;
}
