import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/db/app_database.dart';
import 'package:storyforge_mobile/core/db/local_projects.dart';
import 'package:storyforge_mobile/core/device_storage.dart';
import 'package:storyforge_mobile/features/style/saved_styles.dart';
import 'package:storyforge_mobile/features/style/style_profile.dart';

import 'fakes.dart';

void main() {
  group('DeviceStorage', () {
    late Directory root;
    late Directory support;
    late Directory temp;
    late AppDatabase db;
    late DeviceStorage storage;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('sf_storage_');
      support = await Directory('${root.path}/support').create();
      temp = await Directory('${root.path}/tmp').create();
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      storage = DeviceStorage(db: db, supportDir: () async => support, tempDir: () async => temp);
    });

    tearDown(() async {
      await db.close();
      await root.delete(recursive: true);
    });

    Future<void> write(String path, int bytes) async {
      final f = File(path);
      await f.parent.create(recursive: true);
      await f.writeAsBytes(List.filled(bytes, 1));
    }

    test('counts projects, exports and temporary files separately', () async {
      await write('${support.path}/projects/p1/thumbs/a.jpg', 1000);
      await write('${support.path}/projects/p2/images/b.png', 500);
      await write('${support.path}/exports/p1_1.mp4', 4000);
      await write('${support.path}/crash.log', 99); // not counted
      await write('${temp.path}/pick/c.mp4', 700);
      final u = await storage.usage();
      expect(u.projects, 1500);
      expect(u.exports, 4000);
      expect(u.cache, 700);
      expect(u.total, 6200);
    });

    test('clearing the cache empties the temp folder only', () async {
      await write('${temp.path}/pick/c.mp4', 700);
      await write('${temp.path}/rec.m4a', 10);
      await write('${support.path}/projects/p1/a.jpg', 1000);
      await storage.clearCache();
      expect(await temp.list().isEmpty, isTrue);
      expect(await temp.exists(), isTrue);
      expect(File('${support.path}/projects/p1/a.jpg').existsSync(), isTrue);
    });

    test('removing all projects clears the database and their files, keeps the crash log', () async {
      final repo = LocalProjects(db);
      await repo.create(
        id: 'p1',
        title: 'One',
        language: 'en',
        preset: 'reel',
        clips: [const ClipDraft(id: 'c1', uri: 'content://x/1', durationMs: 5000, width: 1080, height: 1920)],
      );
      await SavedStylesStore(db).save('Mine', StyleProfile(name: 'ref', analyzedAt: DateTime.utc(2025)));
      await write('${support.path}/projects/p1/a.jpg', 1000);
      await write('${support.path}/exports/p1_1.mp4', 4000);
      await write('${support.path}/crash.log', 99);
      await write('${temp.path}/x.tmp', 5);
      await storage.removeAllProjects();
      expect(await db.select(db.savedStyles).get(), isEmpty);
      expect(await db.select(db.projects).get(), isEmpty);
      expect(await db.select(db.clips).get(), isEmpty);
      expect(Directory('${support.path}/projects').existsSync(), isFalse);
      expect(Directory('${support.path}/exports').existsSync(), isFalse);
      expect(File('${support.path}/crash.log').existsSync(), isTrue);
      expect(await temp.list().isEmpty, isTrue);
      final u = await storage.usage();
      expect(u.total, 0);
    });
  });

  group('Settings: phone storage and sign-out', () {
    FakeDeviceStorage storageOf(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(MaterialApp))).read(deviceStorageProvider)
            as FakeDeviceStorage;

    Future<void> openSettings(WidgetTester tester) async {
      await pumpApp(tester, api: FakeApi());
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
    }

    Future<void> showStorage(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        find.byKey(const Key('remove-all-projects')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows the space used and clears temporary files', (tester) async {
      await openSettings(tester);
      await showStorage(tester);
      expect(find.text('ON THIS PHONE'), findsOneWidget);
      expect(find.text('Exports kept in the app'), findsOneWidget);
      await tester.tap(find.byKey(const Key('clear-cache')));
      await tester.pumpAndSettle();
      expect(storageOf(tester).cacheClears, 1);
      expect(find.text('Temporary files cleared.'), findsOneWidget);
    });

    testWidgets('remove all asks first and does nothing on cancel', (tester) async {
      await openSettings(tester);
      await showStorage(tester);
      await tester.tap(find.byKey(const Key('remove-all-projects')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(storageOf(tester).removals, 0);
      await tester.tap(find.byKey(const Key('remove-all-projects')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('remove-all-confirm')));
      await tester.pumpAndSettle();
      expect(storageOf(tester).removals, 1);
    });

    testWidgets('sign-out keeps local projects unless the box is ticked', (tester) async {
      await openSettings(tester);
      final storage = storageOf(tester);
      await tester.tap(find.byKey(const Key('sign-out')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsWidgets); // still signed in
      await tester.tap(find.byKey(const Key('sign-out')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sign-out-remove-local')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sign-out-confirm')));
      await tester.pumpAndSettle();
      expect(storage.removals, 1);
      expect(find.text('Development sign-in'), findsOneWidget);
    });
  });
}
