import 'package:flutter/painting.dart';

/// Caption layout shared by the preview and the export.
///
/// A line-for-line port of backend/app/services/captions.py (wrap + style), measured with the
/// same font file the renderer uses (assets/fonts/DejaVuSans-Bold.ttf). The editor computes the
/// lines once; the preview draws exactly those lines and the manifest sends them to the
/// renderer, which burns them in after checking widths with its own metrics. Checked against
/// the renderer by test/caption_layout_test.dart with a fixture generated from the Python code.

// 1080x1920 canvas geometry (must equal captions.py).
const canvasWidth = 1080.0;
const canvasHeight = 1920.0;
const captionFontSize = 64;
const captionLineStep = 104;
const safeBottomY = 1920 - 480;
const wrapChars = 22;
const borderW = 3;
const boxBorderW = 18;
const maxTextWidth = 880.0;
const maxLines = 3;
const minScale = 0.75;
const maxScale = 1.35;
const ellipsis = '\u2026';
final int safeTopY = _roundHalfEven(1920 * 0.12) + boxBorderW;

/// The renderer accepts client lines up to [maxTextWidth]; wrapping 4 px tighter absorbs
/// sub-pixel differences between Flutter's and FreeType's measurements.
const appTextWidthLimit = maxTextWidth - 4;

const captionFontFamily = 'StoryForgeCaption';

final _control = RegExp('[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff]');

/// Python's round(): halves go to the even neighbour (918.5 -> 918), so geometry matches exactly.
int _roundHalfEven(double x) {
  final f = x.floorToDouble();
  final d = x - f;
  if (d > 0.5) return f.toInt() + 1;
  if (d < 0.5) return f.toInt();
  return f.toInt().isEven ? f.toInt() : f.toInt() + 1;
}

/// Drop control/format characters and collapse whitespace (NFC is applied by the renderer).
String cleanCaption(String text) =>
    text.replaceAll(_control, ' ').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');

typedef Measure = double Function(String line);

/// Pixel width of [line] at [size] in the caption font, plus the outline on both sides.
/// Kerning and ligatures are off, matching the renderer's advance-width measurement, so line
/// breaks are decided identically. (Drawing keeps normal shaping, as FFmpeg's drawtext does.)
double measureCaption(String line, int size) {
  final painter = TextPainter(
    text: TextSpan(
      text: line,
      style: TextStyle(
        fontFamily: captionFontFamily,
        fontSize: size.toDouble(),
        fontFeatures: const [FontFeature.disable('kern'), FontFeature.disable('liga'), FontFeature.disable('clig')],
        letterSpacing: 0,
        height: 1,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width + 2 * borderW;
}

/// Greedy word wrap identical to captions.wrap: each line <= [wrapChars] and <= [limit] px,
/// at most [maxLines]; overflow ends the last line with an ellipsis at a word break.
List<String> wrapCaption(String text, Measure measure, {double limit = appTextWidthLimit}) {
  bool fits(String line) => line.length <= wrapChars && measure(line) <= limit;

  final words = <String>[];
  for (var word in cleanCaption(text).split(' ')) {
    while (word.isNotEmpty && !fits(word)) {
      var cut = 1;
      while (cut < word.length && fits(word.substring(0, cut + 1))) {
        cut++;
      }
      words.add(word.substring(0, cut));
      word = word.substring(cut);
    }
    if (word.isNotEmpty) words.add(word);
  }

  var lines = <String>[];
  for (final word in words) {
    if (lines.isNotEmpty && fits('${lines.last} $word')) {
      lines[lines.length - 1] = '${lines.last} $word';
    } else {
      lines.add(word);
    }
  }
  if (lines.length > maxLines) {
    final last = lines[maxLines - 1].split(' ');
    while (last.length > 1 && !fits('${last.join(' ')}$ellipsis')) {
      last.removeLast();
    }
    var tail = last.join(' ');
    while (tail.isNotEmpty && !fits('$tail$ellipsis')) {
      tail = tail.substring(0, tail.length - 1);
    }
    lines = [...lines.sublist(0, maxLines - 1), '${tail.trimRight()}$ellipsis'];
  }
  return lines;
}

/// Font size and first-line top (canvas px) for a caption, exactly as captions.style.
class CaptionGeometry {
  const CaptionGeometry(this.size, this.step, this.firstY);
  final int size;
  final int step;
  final int firstY;

  double lineTop(int index) => (firstY + index * step).toDouble();
}

int captionSize(double scale) => _roundHalfEven(captionFontSize * scale.clamp(minScale, maxScale));

CaptionGeometry captionGeometry({required double scale, required double? positionY, required int lines}) {
  final size = captionSize(scale);
  final step = _roundHalfEven(size * captionLineStep / captionFontSize);
  final block = lines * step;
  if (positionY == null) return CaptionGeometry(size, step, safeBottomY - block);
  final top = _roundHalfEven(positionY * canvasHeight - block / 2);
  final clamped = top < safeTopY ? safeTopY : top;
  return CaptionGeometry(size, step, clamped > safeBottomY - block ? safeBottomY - block : clamped);
}

/// Lines for [text] at [scale], measured in the caption font.
List<String> layoutCaption(String text, {required double scale}) {
  final size = captionSize(scale);
  return wrapCaption(text, (l) => measureCaption(l, size));
}
