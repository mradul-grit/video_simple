import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/editor/caption_layout.dart';

/// The preview's caption layout must equal the export renderer's. The fixture is generated from
/// backend/app/services/captions.py by scripts/caption_layout_golden.py using the same font file.
void main() {
  setUpAll(() async {
    final loader = FontLoader(captionFontFamily)
      ..addFont(Future.value(ByteData.sublistView(File('assets/fonts/DejaVuSans-Bold.ttf').readAsBytesSync())));
    await loader.load();
  });

  final golden = jsonDecode(File('test/fixtures/caption_layout_golden.json').readAsStringSync()) as Map;

  test('app wrap limit matches the generator', () {
    expect(golden['app_limit'], appTextWidthLimit);
  });

  for (final s in (golden['samples'] as List).cast<Map>()) {
    final text = s['text'] as String;
    final scale = (s['scale'] as num).toDouble();
    test('"$text" at scale $scale: same lines, widths and geometry as the renderer', () {
      final lines = layoutCaption(text, scale: scale);
      expect(lines, (s['lines'] as List).cast<String>());

      final size = captionSize(scale);
      final expectedWidths = (s['widths'] as List).cast<num>();
      for (var i = 0; i < lines.length; i++) {
        final w = measureCaption(lines[i], size);
        expect(
          (w - expectedWidths[i]).abs(),
          lessThanOrEqualTo(2.0),
          reason: '"${lines[i]}" $w vs ${expectedWidths[i]}',
        );
        expect(w, lessThanOrEqualTo(maxTextWidth), reason: 'the renderer must accept this line');
      }

      for (final g in (s['geometry'] as List).cast<Map>()) {
        final geo = captionGeometry(scale: scale, positionY: (g['y'] as num?)?.toDouble(), lines: lines.length);
        expect([geo.size, geo.step, geo.firstY], [g['size'], g['step'], g['first_y']], reason: 'y=${g['y']}');
      }
    });
  }
}
