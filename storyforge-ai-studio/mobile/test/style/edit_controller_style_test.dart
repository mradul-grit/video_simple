import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_engine/media_engine.dart';
import 'package:storyforge_mobile/core/db/app_database.dart';
import 'package:storyforge_mobile/core/db/db_providers.dart';
import 'package:storyforge_mobile/core/db/local_projects.dart';
import 'package:storyforge_mobile/features/edit/edit_controller.dart';
import 'package:storyforge_mobile/features/projects/clip_importer.dart';
import 'package:storyforge_mobile/features/projects/output_format.dart' show originalPreset;
import 'package:storyforge_mobile/features/style/style_profile.dart';

import '../fakes.dart';

const _matched = DimensionStatus.matched();

StyleProfile _profile() => StyleProfile(
  name: 'ref',
  analyzedAt: DateTime.utc(2025),
  pacing: const PacingStyle(status: _matched, medianKeptPauseS: 0.1, avgShotLengthS: 2),
  music: const MusicStyle(status: _matched, hasMusic: true, levelDb: -12, duckClass: 'ducked', duckDepthDb: 10),
  format: const FormatStyle(status: _matched, shapeClass: 'horizontal', durationS: 30),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late Directory root;
  setUp(() {
    root = Directory.systemTemp.createTempSync('sf_style_');
    db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
  });
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await db.close();
    try {
      root.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows: a file may still be open for a moment.
    }
  });

  Future<(ProviderContainer, EditorController)> open() async {
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        projectsDirProvider.overrideWithValue(() async => root),
        mediaEngineProvider.overrideWithValue(MediaEngine(api: FakeMediaEngineHost())),
      ],
    );
    addTearDown(c.dispose);
    await c
        .read(localProjectsRepoProvider)
        .create(
          id: 'p1',
          title: 'T',
          language: 'en',
          preset: 'reels',
          clips: const [ClipDraft(id: 'c1', uri: '/v.mp4', durationMs: 20000, width: 1920, height: 1080, sizeBytes: 1)],
        );
    c.listen(editorProvider('p1'), (_, _) {});
    for (var i = 0; i < 200 && c.read(editorProvider('p1')).plan == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(c.read(editorProvider('p1')).plan, isNotNull);
    return (c, c.read(editorProvider('p1').notifier));
  }

  Future<String?> storedPreset(ProviderContainer c) async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return (await c.read(localProjectsRepoProvider).project('p1'))?.outputPreset;
  }

  test('a project without a style has no transitions and no applied style', () async {
    final (c, _) = await open();
    final st = c.read(editorProvider('p1'));
    expect(st.settings.appliedStyle, isNull);
    expect(st.plan!.json['transitions'] ?? const [], isEmpty);
  });

  test('apply, undo, redo and remove are single steps and the preset follows', () async {
    final (c, ed) = await open();
    final before = c.read(editorProvider('p1')).settings;

    final app = ed.applyStyleProfile(_profile(), {'pacing', 'music', 'format'});
    expect(app.settings.appliedStyle, isNotNull);
    var st = c.read(editorProvider('p1'));
    expect(st.settings.appliedStyle, isNotNull);
    expect(st.canUndo, isTrue);
    expect(await storedPreset(c), originalPreset);

    ed.undo();
    st = c.read(editorProvider('p1'));
    expect(st.settings, before);
    expect(st.canUndo, isFalse);
    expect(await storedPreset(c), 'reels');

    ed.redo();
    expect(c.read(editorProvider('p1')).settings.appliedStyle, isNotNull);
    expect(await storedPreset(c), originalPreset);

    ed.removeAppliedStyle();
    st = c.read(editorProvider('p1'));
    expect(st.settings, before);
    expect(await storedPreset(c), 'reels');

    ed.undo(); // one step brings the style back
    expect(c.read(editorProvider('p1')).settings.appliedStyle, isNotNull);
    expect(await storedPreset(c), originalPreset);
  });

  test('switching a dimension off is one undo step', () async {
    final (c, ed) = await open();
    ed.applyStyleProfile(_profile(), {'pacing', 'music', 'format'});
    final applied = c.read(editorProvider('p1')).settings;
    final r = ed.setStyleDimension('music', on: false);
    expect(r, isNotNull);
    expect(c.read(editorProvider('p1')).settings.appliedStyle!.onDimensions, isNot(contains('music')));
    ed.undo();
    expect(c.read(editorProvider('p1')).settings, applied);
  });
}
