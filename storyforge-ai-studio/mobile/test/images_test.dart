import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/features/analysis/analysis_runner.dart' show ProjectAi;
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/edit/image_library.dart';
import 'package:storyforge_mobile/features/edit/suggestions.dart';
import 'package:storyforge_mobile/features/editor/render_plan.dart';
import 'package:storyforge_mobile/features/projects/clip_importer.dart';

ImageCandidate cand(String id) => ImageCandidate(
  id: id,
  url: 'https://live.staticflickr.com/$id.jpg',
  thumbnailUrl: 'https://api.openverse.org/v1/images/$id/thumb/',
  width: 1024,
  height: 768,
);

void main() {
  group('image moments', () {
    const ai = ProjectAi(
      cuts: [],
      captions: [],
      images: [
        {'clip_id': 'c1', 'start': 4.0, 'end': 5.2, 'query': 'masala chai', 'why': 'She names the drink'},
        {'clip_id': 'c1', 'start': 10.0, 'end': 22.0, 'query': 'patna railway station', 'why': ''},
        {'clip_id': 'gone', 'start': 1.0, 'end': 2.0, 'query': 'x'},
        {'clip_id': 'c1', 'start': 1.0, 'end': 2.0, 'query': '  '},
      ],
    );

    test('come from the AI pass for known clips with a query', () {
      final items = aiItems(ai, {'c1'}).where((i) => i.kind == 'image').toList();
      expect(items.map((i) => i.id), ['image:c1:4.00', 'image:c1:10.00']);
      expect(items.first.payload['query'], 'masala chai');
      expect(items.first.label, 'masala chai');
    });

    test('stay up for the spoken line, within the layout limits', () {
      final items = aiItems(ai, {'c1'}).where((i) => i.kind == 'image').toList();
      expect(imageEnd(items[0], ImageLayout.full), 6.5, reason: '1.2 s line, at least 2.5 s');
      expect(imageEnd(items[1], ImageLayout.full), 13.5, reason: 'long line, at most 3.5 s');
      expect(imageEnd(items[1], ImageLayout.card), 15.0);
    });

    test('follow the Images switch and per-moment overrides', () {
      final m = aiItems(ai, {'c1'}).firstWhere((i) => i.kind == 'image');
      expect(itemOn(m, const EditSettings()), isFalse, reason: 'off until switched on');
      expect(itemOn(m, const EditSettings(images: true)), isTrue);
      expect(itemOn(m, EditSettings(images: true, overrides: {m.id: false})), isFalse);
    });
  });

  test('picks survive a save and load, and count as a change for undo', () {
    final s = EditSettings(
      images: true,
      imagePicks: {
        'image:c1:4.00': const ImagePick(candidateId: 'a', layout: ImageLayout.card),
        'image:c1:10.00': const ImagePick(ownPath: '/p/own_1.jpg'),
      },
    );
    final back = EditSettings.fromJson(s.toJson());
    expect(back.imagePicks['image:c1:4.00']!.layout, ImageLayout.card);
    expect(back.imagePicks['image:c1:10.00']!.ownPath, '/p/own_1.jpg');
    expect(back, s);
    expect(s == s.copyWith(imagePicks: {}), isFalse);
  });

  test('the chosen file: own photo, else the picked or first candidate once downloaded', () {
    final lib = ImageLibraryState(
      moments: {
        'm': MomentImages(candidates: [cand('a'), cand('b')]),
      },
      files: {'b': '/img/ov_b.jpg'},
    );
    expect(lib.fileFor('m', null), isNull, reason: 'first candidate not downloaded yet');
    expect(lib.fileFor('m', const ImagePick(candidateId: 'b')), '/img/ov_b.jpg');
    expect(lib.fileFor('m', const ImagePick(candidateId: 'gone')), isNull, reason: 'falls back to the first');
    expect(lib.fileFor('m', const ImagePick(ownPath: '/me.jpg')), '/me.jpg');
    expect(lib.fileFor('other', null), isNull);
  });

  group('image library', () {
    late Directory root;
    late List<String> searches;
    late List<String> downloads;
    late Set<String> brokenUrls;

    ProviderContainer container() {
      final c = ProviderContainer(
        overrides: [
          projectsDirProvider.overrideWithValue(() async => root),
          imageSearchProvider.overrideWithValue((q) async {
            searches.add(q);
            if (q == 'nothing') return [];
            return [cand('${q}1'), cand('${q}2'), cand('${q}3')];
          }),
          imageDownloadProvider.overrideWithValue((url, path) async {
            downloads.add(url);
            if (brokenUrls.contains(url)) throw const SocketException('gone');
            await File(path).writeAsBytes([1, 2, 3]);
          }),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    EditItem moment(String id, String query) =>
        EditItem(id: id, kind: 'image', clipId: 'c1', start: 0, end: 2, label: query, payload: {'query': query});

    setUp(() {
      root = Directory.systemTemp.createTempSync('sf_images_');
      searches = [];
      downloads = [];
      brokenUrls = {};
    });
    tearDown(() => root.deleteSync(recursive: true));

    test('searches once per moment, downloads, and remembers both after a restart', () async {
      final c = container();
      final sub = c.listen(imageLibraryProvider('p1'), (_, _) {});
      final lib = c.read(imageLibraryProvider('p1').notifier);
      final moments = [moment('m1', 'tea'), moment('m2', 'nothing')];
      await lib.ensureCandidates(moments);
      await lib.ensureCandidates(moments);
      expect(searches, ['tea', 'nothing']);
      final st = c.read(imageLibraryProvider('p1'));
      expect(st.moments['m1']!.candidates.map((x) => x.id), ['tea1', 'tea2', 'tea3']);
      expect(st.moments['m2']!.error, contains('Use your own photo'));

      await lib.download(st.moments['m1']!.candidates.first);
      final file = c.read(imageLibraryProvider('p1')).files['tea1'];
      expect(file, endsWith('/p1/images/ov_tea1.jpg'));
      expect(File(file!).existsSync(), isTrue);
      sub.close();

      // A new app run: nothing is searched or downloaded again.
      final c2 = container();
      final sub2 = c2.listen(imageLibraryProvider('p1'), (_, _) {});
      final lib2 = c2.read(imageLibraryProvider('p1').notifier);
      await lib2.ensureCandidates([moment('m1', 'tea')]);
      final st2 = c2.read(imageLibraryProvider('p1'));
      String unix(String? p) => p!.replaceAll(r'\', '/'); // host tests may run on Windows
      expect(unix(st2.files['tea1']), unix(file));
      expect(unix(st2.fileFor('m1', null)), unix(file));
      expect(searches, ['tea', 'nothing']);
      sub2.close();
    });

    test('a failed original falls back to the thumbnail; a total failure waits for a retry', () async {
      final c = container();
      final sub = c.listen(imageLibraryProvider('p1'), (_, _) {});
      final lib = c.read(imageLibraryProvider('p1').notifier);
      final a = cand('a'), b = cand('b');
      brokenUrls = {a.url, b.url, b.thumbnailUrl};

      await lib.download(a);
      expect(downloads, [a.url, a.thumbnailUrl]);
      expect(c.read(imageLibraryProvider('p1')).files['a'], isNotNull);

      await lib.download(b);
      expect(lib.downloadFailed('b'), isTrue);
      downloads.clear();
      await lib.download(b);
      expect(downloads, isEmpty, reason: 'no automatic retry loop');
      brokenUrls = {};
      await lib.download(b, retry: true);
      expect(c.read(imageLibraryProvider('p1')).files['b'], isNotNull);
      sub.close();
    });
  });

  test('the plan carries the picture, its layout and its timing across cuts', () {
    final plan = buildRenderPlan(
      projectId: 'p',
      clips: const [PlanClip(id: 'c1', uri: 'file:///c1.mp4', durationS: 20, width: 1080, height: 1920)],
      suggestions: const [
        PlanSuggestion(id: 'cut', kind: 'cut.silence', clipId: 'c1', start: 0, end: 2, status: 'on'),
        PlanSuggestion(
          id: 'image:c1:4.00',
          kind: 'image',
          clipId: 'c1',
          start: 4,
          end: 7.5,
          status: 'on',
          payload: {'path': '/img/ov_a.jpg', 'layout': 'card'},
        ),
        PlanSuggestion(id: 'image:c1:9.00', kind: 'image', clipId: 'c1', start: 9, end: 12, status: 'off'),
      ],
    );
    final images = (plan.json['overlays']! as Map)['images'] as List;
    expect(images, hasLength(1));
    final img = images.single as Map;
    expect(img['start'], 2.0, reason: 'the first 2 s were cut');
    expect(img['end'], 5.5);
    expect((img['payload'] as Map)['path'], '/img/ov_a.jpg');
    expect((img['payload'] as Map)['layout'], 'card');
  });
}
