// B2 smoke check on a real device: real picker results -> importer (engine probe + thumbnails)
// -> Drift file database -> reorder -> close and reopen the database -> order is kept.
// Needs files/b1/{short,long}.mp4 in the app's internal storage (scripts/b1-copy-clips.ps1).
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_engine/media_engine.dart';
import 'package:storyforge_mobile/core/db/app_database.dart';
import 'package:storyforge_mobile/core/db/local_projects.dart';
import 'package:storyforge_mobile/features/projects/clip_importer.dart';

const _dir = '/data/user/0/dev.storyforge.storyforge_mobile/files/b1';

ClipDraft _draft(String id, int? at) =>
    ClipDraft(id: id, uri: id, durationMs: 1000, width: 10, height: 10, recordedAtMs: at);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('local projects: import, order and persistence', (tester) async {
    final ready = File('$_dir/ready');
    for (var i = 0; i < 180 && !ready.existsSync(); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    expect(ready.existsSync(), isTrue, reason: 'clips were not copied in');

    // Recording-time sort: known times ascending, unknown keep pick order and go last.
    final sorted = sortByRecordingTime([
      _draft('a', 300),
      _draft('b', null),
      _draft('c', 100),
      _draft('d', 200),
      _draft('e', null),
    ]);
    expect(sorted.map((c) => c.id), ['c', 'd', 'a', 'b', 'e']);

    await File('$_dir/short.mp4').copy('$_dir/short2.mp4');
    final importer = ClipImporter(
      engine: MediaEngine(),
      projectsDir: () => Directory('$_dir/projects').create(recursive: true),
    );
    const projectId = 'proj-1';
    final picked = <PickedVideo>[
      (uri: '$_dir/long.mp4', name: 'long.mp4'),
      (uri: '$_dir/short.mp4', name: 'short.mp4'),
      (uri: '$_dir/short2.mp4', name: 'short2.mp4'),
      (uri: '$_dir/short.mp4', name: 'short.mp4'), // duplicate pick
      (uri: '$_dir/nope.mp4', name: 'nope.mp4'), // unreadable
    ];
    final result = await importer.import(projectId: projectId, picked: picked);
    // ignore: avoid_print
    print('IMPORT clips ${result.clips.length}, failed ${result.failed}, dupes ${result.skippedDuplicates}');
    expect(result.clips, hasLength(3));
    expect(result.failed, ['nope.mp4']);
    expect(result.skippedDuplicates, 1);
    for (final c in result.clips) {
      expect(c.durationMs, greaterThan(0));
      expect(File(c.thumbnailPath!).existsSync(), isTrue);
    }

    final dbFile = File('$_dir/b2_test.sqlite');
    if (dbFile.existsSync()) dbFile.deleteSync();
    var db = AppDatabase(NativeDatabase(dbFile));
    var repo = LocalProjects(db);
    final ordered = sortByRecordingTime(result.clips);
    await repo.create(id: projectId, title: 'B2 check', language: 'auto', preset: 'reels', clips: ordered);

    final ids = ordered.map((c) => c.id).toList();
    final newOrder = [ids[2], ids[0], ids[1]];
    await repo.reorder(projectId, newOrder);
    expect((await repo.clips(projectId)).map((c) => c.id), newOrder);

    // "Kill the app": close and reopen the database file.
    await db.close();
    db = AppDatabase(NativeDatabase(dbFile));
    repo = LocalProjects(db);
    final after = await repo.clips(projectId);
    // ignore: avoid_print
    print('REOPENED order ${after.map((c) => c.displayName).toList()}');
    expect(after.map((c) => c.id), newOrder);
    expect(after.map((c) => c.position), [0, 1, 2]);

    final summary = (await repo.watchSummaries().first).single;
    expect(summary.clipCount, 3);
    expect(summary.thumbnailPath, isNotNull);

    // Removing a clip renumbers; deleting the project cascades.
    await repo.removeClip(projectId, newOrder[1]);
    expect((await repo.clips(projectId)).map((c) => c.position), [0, 1]);
    await repo.delete(projectId);
    expect(await repo.clips(projectId), isEmpty);
    await db.close();
  }, timeout: const Timeout(Duration(minutes: 8)));
}
