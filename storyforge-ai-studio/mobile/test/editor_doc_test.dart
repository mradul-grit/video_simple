import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/editor/autosave.dart';
import 'package:storyforge_mobile/features/editor/edit_plan.dart';
import 'package:storyforge_mobile/features/editor/editor_doc.dart';

import 'app_flow_test.dart' show demoAnalysis;

void main() {
  final server = EditorDoc.fromAnalysis(demoAnalysis());

  group('EditHistory', () {
    test('push, undo, redo and the redo branch is dropped by a new edit', () {
      final h = EditHistory(server);
      expect(h.canUndo, isFalse);
      final a = server.withCut('c1', const CutEdit(start: 4, end: 6, accepted: true));
      final b = a.withStyle(const CaptionStyle(position: CaptionPosition.top));
      expect(h.push(a), isTrue);
      expect(h.push(b), isTrue);
      expect(h.push(b.withStyle(b.style)), isFalse); // no-op change is not a step
      expect(h.undo(), isTrue);
      expect(h.current.sameContentAs(a), isTrue);
      expect(h.redo(), isTrue);
      expect(h.current.sameContentAs(b), isTrue);
      h.undo();
      h.push(a.withCaption('k1', const CaptionEdit(text: 'x', shown: true)));
      expect(h.canRedo, isFalse);
    });

    test('history is bounded', () {
      final h = EditHistory(server);
      for (var i = 0; i < EditHistory.limit + 20; i++) {
        h.push(server.withCut('c1', CutEdit(start: 4, end: 6 + i / 1000, accepted: true)));
      }
      var steps = 0;
      while (h.undo()) {
        steps++;
      }
      expect(steps, EditHistory.limit);
    });
  });

  test('document JSON round-trips', () {
    final doc = server
        .withCut('c2', const CutEdit(start: 10.5, end: 12, accepted: false))
        .withCaption('k1', const CaptionEdit(text: 'Café 100%', shown: true))
        .withStyle(const CaptionStyle(position: CaptionPosition.middle, size: CaptionSize.large));
    expect(EditorDoc.fromJson(doc.toJson()).sameContentAs(doc), isTrue);
  });

  group('resolveDraft', () {
    test('no draft or a synced draft keeps the server copy (but the local style)', () {
      expect(resolveDraft(server, null).restored, isFalse);
      final local = server
          .withCut('c1', const CutEdit(start: 4, end: 6, accepted: true))
          .withStyle(const CaptionStyle(size: CaptionSize.small));
      final r = resolveDraft(server, {'synced': true, 'doc': local.toJson()});
      expect(r.restored, isFalse);
      expect(r.doc.cuts['c1']!.accepted, isNull);
      expect(r.doc.style.size, CaptionSize.small);
    });

    test('an unsynced draft wins for entries that still exist', () {
      final local = server.withCut('c1', const CutEdit(start: 4, end: 7, accepted: true));
      final json = local.toJson();
      (json['cuts'] as Map)['ghost'] = {'start': 0.0, 'end': 1.0, 'accepted': true};
      final r = resolveDraft(server, {'synced': false, 'doc': json});
      expect(r.restored, isTrue);
      expect(r.doc.cuts['c1'], const CutEdit(start: 4, end: 7, accepted: true));
      expect(r.doc.cuts.containsKey('ghost'), isFalse);
    });

    test('a malformed draft is ignored', () {
      expect(resolveDraft(server, {'doc': 'nonsense'}).restored, isFalse);
    });
  });

  group('buildManifest captions', () {
    Map<String, dynamic> build(List<CaptionItem> caps, {double? y, double scale = 1}) => buildManifest(
      projectId: 'p',
      mediaId: 'm',
      keep: const [TimeRange(0, 10)],
      captions: caps,
      captionY: y,
      captionScale: scale,
      sourceDuration: 10,
    );

    test('no captions means no caption track', () {
      expect((build(const [])['tracks'] as List), hasLength(1));
    });

    test('only grounded, non-empty, in-range captions are exported, clamped to the source', () {
      final m = build(
        [
          const CaptionItem(start: 1, end: 3, text: ' Keep me ', segmentIds: ['s']),
          const CaptionItem(start: 1, end: 3, text: 'ungrounded', segmentIds: []),
          const CaptionItem(start: 1, end: 3, text: '   ', segmentIds: ['s']),
          CaptionItem(start: 1, end: 3, text: 'x' * (maxCaptionChars + 1), segmentIds: const ['s']),
          const CaptionItem(start: 12, end: 14, text: 'after the end', segmentIds: ['s']),
          const CaptionItem(start: 9, end: 14, text: 'runs past the end', segmentIds: ['s']),
        ],
        y: 0.5,
        scale: 0.8,
      );
      final items = ((m['tracks'] as List).last as Map)['items'] as List;
      expect(((m['tracks'] as List).last as Map)['type'], 'editorial_caption');
      expect([for (final i in items) i['text']], ['Keep me', 'runs past the end']);
      expect(items.last['end'], 10.0);
      expect(items.first['position'], {'x': 0.5, 'y': 0.5});
      expect(items.first['scale'], 0.8);
    });

    test('default style sends no position or scale (renderer default)', () {
      final items =
          (((build([
                            const CaptionItem(start: 1, end: 3, text: 'a', segmentIds: ['s']),
                          ])['tracks']
                          as List)
                      .last
                  as Map)['items']
              as List);
      expect(items.single.containsKey('position'), isFalse);
      expect(items.single.containsKey('scale'), isFalse);
    });
  });
}
