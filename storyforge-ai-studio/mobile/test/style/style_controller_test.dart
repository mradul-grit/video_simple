import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_engine/media_engine.dart';
import 'package:storyforge_mobile/core/db/app_database.dart';
import 'package:storyforge_mobile/core/db/db_providers.dart';
import 'package:storyforge_mobile/core/db/local_projects.dart';
import 'package:storyforge_mobile/features/edit/edit_controller.dart';
import 'package:storyforge_mobile/features/edit/export_state.dart';
import 'package:storyforge_mobile/features/projects/clip_importer.dart';
import 'package:storyforge_mobile/features/style/style_controller.dart';

import '../fakes.dart';

Future<void> _until(bool Function() ok) async {
  for (var i = 0; i < 300 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late Directory root;
  late FakeMediaEngineHost host;
  late ValueNotifier<bool> exporting;
  late int freeBytes;

  setUp(() {
    root = Directory.systemTemp.createTempSync('sf_stylectl_');
    db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    host = FakeMediaEngineHost();
    exporting = ValueNotifier(false);
    freeBytes = 1 << 30;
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

  Future<ProviderContainer> open() async {
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        projectsDirProvider.overrideWithValue(() async => root),
        mediaEngineProvider.overrideWithValue(MediaEngine(api: host)),
        exportRunningProvider.overrideWithValue(exporting),
        referenceFreeBytesProvider.overrideWithValue(() async => freeBytes),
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
    c.listen(styleControllerProvider('p1'), (_, _) {});
    return c;
  }

  test('a measured reference becomes a ready profile with every measured dimension on', () async {
    final c = await open();
    final ctl = c.read(styleControllerProvider('p1').notifier);
    await ctl.start('content://ref', styleName: 'Mine');
    final s = c.read(styleControllerProvider('p1'));
    expect(s.phase, StylePhase.ready);
    expect(s.profile!.name, 'Mine');
    expect(s.onDimensions, defaultOnDimensions(s.profile!));
    for (final k in s.profile!.dimensions.keys) {
      expect(s.canSwitch(k), !s.profile!.dimensions[k]!.status.isNotMeasured);
    }
    expect(host.analyzedUris, ['content://ref']);
    expect(await db.select(db.editDocs).get(), isEmpty, reason: 'the run marker is removed');
  });

  test('less than 100 MB free gives a retryable problem and no analysis', () async {
    final c = await open();
    freeBytes = 10 * 1024 * 1024;
    await c.read(styleControllerProvider('p1').notifier).start('content://ref');
    final s = c.read(styleControllerProvider('p1'));
    expect(s.phase, StylePhase.problem);
    expect(s.problem!.code, kLowStorageCode);
    expect(host.analyzedUris, isEmpty);
  });

  test('the analysis waits for a running export, and Cancel while waiting leaves the project alone', () async {
    final c = await open();
    final ctl = c.read(styleControllerProvider('p1').notifier);
    exporting.value = true;
    final run = ctl.start('content://ref');
    await _until(() => c.read(styleControllerProvider('p1')).phase == StylePhase.waitingForExport);
    expect(c.read(styleControllerProvider('p1')).phase, StylePhase.waitingForExport);
    expect(c.read(styleControllerProvider('p1')).busy, isTrue);
    expect(host.analyzedUris, isEmpty);
    exporting.value = false;
    await run;
    expect(c.read(styleControllerProvider('p1')).phase, StylePhase.ready);

    exporting.value = true;
    final run3 = ctl.retry();
    await _until(() => c.read(styleControllerProvider('p1')).phase == StylePhase.waitingForExport);
    await ctl.cancel();
    await run3;
    expect(c.read(styleControllerProvider('p1')).phase, StylePhase.cancelled);
    expect(host.analyzedUris.length, 1, reason: 'the cancelled wait never analysed');
  });

  test('only one analysis runs at a time across projects', () async {
    final c = await open();
    final gate = c.read(styleAnalysisGateProvider);
    expect(gate.tryAcquire('other'), isTrue);
    await c.read(styleControllerProvider('p1').notifier).start('content://ref');
    final s = c.read(styleControllerProvider('p1'));
    expect(s.phase, StylePhase.problem);
    expect(s.problem!.code, kAnalysisBusyCode);
    expect(host.analyzedUris, isEmpty);
  });

  test('a failed analysis shows the problem and Try again runs the same reference again', () async {
    final c = await open();
    final ctl = c.read(styleControllerProvider('p1').notifier);
    host.referenceError = PlatformException(code: 'REF_TOO_WARM');
    await ctl.start('content://ref');
    expect(c.read(styleControllerProvider('p1')).phase, StylePhase.problem);
    expect(c.read(styleControllerProvider('p1')).problem!.retryable, isTrue);
    host.referenceError = null;
    await ctl.retry();
    expect(c.read(styleControllerProvider('p1')).phase, StylePhase.ready);
    expect(host.analyzedUris, ['content://ref', 'content://ref']);
  });

  test('a leftover run marker shows the analysis as stopped', () async {
    final c = await open();
    await db
        .into(db.editDocs)
        .insert(EditDocsCompanion.insert(projectId: 'style-run:p2', json: '{}', updatedAt: DateTime.now()));
    c.listen(styleControllerProvider('p2'), (_, _) {});
    await _until(() => c.read(styleControllerProvider('p2')).phase == StylePhase.stopped);
    final s = c.read(styleControllerProvider('p2'));
    expect(s.phase, StylePhase.stopped);
    expect(s.canRetry, isFalse);
  });

  test('apply and remove are editor undo steps; Structure waits for the clip analysis', () async {
    final c = await open();
    c.listen(editorProvider('p1'), (_, _) {});
    await _until(() => c.read(editorProvider('p1')).plan != null);
    final ctl = c.read(styleControllerProvider('p1').notifier);
    await ctl.start('content://ref');
    expect(c.read(editorProvider('p1')).canUndo, isFalse);

    ctl.apply();
    var s = c.read(styleControllerProvider('p1'));
    expect(s.phase, StylePhase.applied);
    expect(s.application, isNotNull);
    expect(c.read(editorProvider('p1')).settings.appliedStyle, isNotNull);
    expect(c.read(editorProvider('p1')).canUndo, isTrue);
    await _until(() => c.read(styleControllerProvider('p1')).structure.phase != StructurePhase.loading);
    s = c.read(styleControllerProvider('p1'));
    expect(s.structure.phase, StructurePhase.waitingForAnalysis);

    ctl.remove();
    s = c.read(styleControllerProvider('p1'));
    expect(s.phase, StylePhase.ready);
    expect(c.read(editorProvider('p1')).settings.appliedStyle, isNull);
  });

  test('a reopened project gets its applied style back from the stored record', () async {
    final c = await open();
    c.listen(editorProvider('p1'), (_, _) {});
    await _until(() => c.read(editorProvider('p1')).plan != null);
    await c.read(styleControllerProvider('p1').notifier).start('content://ref', styleName: 'Mine');
    c.read(styleControllerProvider('p1').notifier).apply();
    final stored = c.read(editorProvider('p1')).settings.appliedStyle!;
    expect(stored.profileJson, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 600)); // the edit is saved

    // "Restart": the editor and the style flow start from nothing.
    c.invalidate(editorProvider('p1'));
    c.invalidate(styleControllerProvider('p1'));
    await _until(() => c.read(editorProvider('p1')).loaded);
    expect(c.read(styleControllerProvider('p1')).phase, StylePhase.idle);
    expect(c.read(editorProvider('p1')).settings.appliedStyle, isNotNull);

    expect(c.read(styleControllerProvider('p1').notifier).restoreApplied(), isTrue);
    final s = c.read(styleControllerProvider('p1'));
    expect(s.phase, StylePhase.applied);
    expect(s.profile!.name, 'Mine');
    expect(s.onDimensions, stored.onDimensions);
    expect(c.read(editorProvider('p1').notifier).styleProfile, isNotNull);
    await _until(() => c.read(styleControllerProvider('p1')).structure.phase != StructurePhase.loading);

    // The switches work again: one undo step in the editor.
    c.read(styleControllerProvider('p1').notifier).remove();
    expect(c.read(editorProvider('p1')).settings.appliedStyle, isNull);
  });

  test('save rejects an empty name with a plain message', () async {
    final c = await open();
    final ctl = c.read(styleControllerProvider('p1').notifier);
    await ctl.start('content://ref');
    expect(await ctl.saveStyle('  '), isFalse);
    expect(c.read(styleControllerProvider('p1')).notice, contains('1 to 40'));
    expect(await ctl.saveStyle('Warm'), isTrue);
    expect(c.read(styleControllerProvider('p1')).profile!.name, 'Warm');
  });
}
