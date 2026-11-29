import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Mean brightness and colour of a frame (0..1), for auto exposure and white balance.
typedef ClipStats = ({double luma, double r, double g, double b});

/// Measures a thumbnail. Only the middle 60 % is used: that is where the speaker is.
Future<ClipStats?> measureThumbnail(String path) async {
  final file = File(path);
  if (!file.existsSync()) return null;
  try {
    final codec = await ui.instantiateImageCodec(await file.readAsBytes(), targetWidth: 96);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final w = image.width, h = image.height;
    image.dispose();
    codec.dispose();
    if (data == null) return null;
    return _mean(data.buffer.asUint8List(), w, h);
  } on Object {
    return null;
  }
}

ClipStats? _mean(Uint8List px, int w, int h) {
  double r = 0, g = 0, b = 0;
  var n = 0;
  final x0 = (w * 0.2).round(), x1 = (w * 0.8).round();
  final y0 = (h * 0.2).round(), y1 = (h * 0.8).round();
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      final i = (y * w + x) * 4;
      r += px[i];
      g += px[i + 1];
      b += px[i + 2];
      n++;
    }
  }
  if (n == 0) return null;
  r /= n * 255;
  g /= n * 255;
  b /= n * 255;
  return (luma: 0.2126 * r + 0.7152 * g + 0.0722 * b, r: r, g: g, b: b);
}
