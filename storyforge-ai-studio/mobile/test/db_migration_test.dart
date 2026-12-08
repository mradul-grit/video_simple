import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/db/app_database.dart';
import 'package:storyforge_mobile/features/style/saved_styles.dart';
import 'package:storyforge_mobile/features/style/style_profile.dart';

void main() {
  test('upgrading a version 3 database adds saved styles and keeps existing data', () async {
    final dir = await Directory.systemTemp.createTemp('sf_migrate_');
    final file = File('${dir.path}/old.db');
    // A fresh file is given the version 3 layout before drift looks at user_version.
    final db = AppDatabase(
      NativeDatabase(
        file,
        setup: (raw) {
          raw.execute('''
            CREATE TABLE projects (id TEXT NOT NULL PRIMARY KEY, title TEXT NOT NULL, language TEXT NOT NULL DEFAULT 'auto',
              output_preset TEXT NOT NULL DEFAULT 'reels', created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);
            INSERT INTO projects (id, title, created_at, updated_at) VALUES ('p1', 'Kept', 1700000000, 1700000000);
            PRAGMA user_version = 3;
          ''');
        },
      ),
    );
    try {
      final projects = await db.select(db.projects).get();
      expect(projects.map((p) => p.title), ['Kept']);

      final store = SavedStylesStore(db);
      expect(await store.list(), isEmpty);
      await store.save('Mine', StyleProfile(name: 'ref', analyzedAt: DateTime.utc(2025)));
      final saved = await store.list();
      expect(saved.single.name, 'Mine');
      expect(saved.single.profile.name, 'Mine');
      expect(await db.select(db.projects).get(), hasLength(1));
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}
