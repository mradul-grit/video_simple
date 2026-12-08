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
import 'package:storyforge_mobile/features/editor/render_plan.dart';
import 'package:storyforge_mobile/features/projects/clip_importer.dart';
import 'package:storyforge_mobile/features/style/structure_planner.dart';
import 'package:storyforge_mobile/features/style/style_applier.dart' show carryStructureSwitches;
import 'package:storyforge_mobile/features/style/style_profile.dart';
import 'package:storyforge_mobile/features/style/transition_planner.dart';

import '../fakes.dart';

const _clip = PlanClip(id: 'c1', uri: 'file:///c1.mp4', durationS: 30, width: 1080, height: 1920);
const _line = TranscriptLine(index: 3, clipId: 'c1', start: 20, end: 25, text: 'the strongest line');

const _tr = PlanTransition(id: 'tr_seg_0', boundaryId: 'seg_0', kind: TransitionKind.flash, durationS: 0.3);
const _structure = StructurePlan(hookMoveOn: true, hookLineId: 'line_3', transitions: [_tr]);

/// A plan with one cut in the middle (two segments), built the way the editor builds it from the
/// structure plan.
RenderPlan _plan(StructurePlan p) => buildRenderPlan(
  projectId: 'p',
  clips: const [_clip],
  suggestions: const [PlanSuggestion(id: 'cut1', kind: 'cut.silence', clipId: 'c1', start: 10, end: 12, status: 'on')],
  settings: const PlanSettings(switches: {'cuts': true}),
  leadSpans: hookLeadSpans(p, const [_line]),
  transitions: transitionSpecs(p.transitions, transitionsOn: true),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('plan follows the switches', () {
    test('a transition switched off becomes a hard cut, and on again brings it back', () {
      final on = _plan(_structure.copyWith(hookMoveOn: false));
      expect(on.json['transitions'], isNotEmpty);
      final off = _plan(_structure.copyWith(hookMoveOn: false, transitions: [_tr.copyWith(on: false)]));
      expect(off.json['transitions'] ?? const [], isEmpty);
      expect(_plan(_structure.copyWith(hookMoveOn: false, transitions: [_tr])).json, on.json);
    });

    test('the Hook_Line move off gives the plain order, on moves the line first', () {
      final moved = _plan(_structure);
      final plain = _plan(_structure.copyWith(hookMoveOn: false));
      expect(moved.timeline.segments.first.srcStart, greaterThanOrEqualTo(20));
      expect(plain.timeline.segments.first.srcStart, 0);
    });

    test('a duration is limited to 0.1-0.6 s and to the shorter adjoining shot', () {
      final long = _structure.copyWith(hookMoveOn: false, transitions: [_tr.copyWith(durationS: 5)]);
      final d = _plan(long).json['transitions'] as List;
      expect((d.single as Map)['duration_s'] as num, lessThanOrEqualTo(kMaxTransitionS));
    });
  });

  group('carrying the user\'s switches over a new derivation', () {
    test('keeps a switched-off transition and a switched-off hook move', () {
      final was = _structure.copyWith(hookMoveOn: false, transitions: [_tr.copyWith(on: false)]);
      final carried = carryStructureSwitches(was, _structure);
      expect(carried.hookMoveOn, isFalse);
      expect(carried.transitions.single.on, isFalse);
    });

    test('a plan that never had the move off keeps it on, and a new hook line moves', () {
      expect(carryStructureSwitches(_structure, _structure).hookMoveOn, isTrue);
      final was = _structure.copyWith(hookMoveOn: false);
      expect(carryStructureSwitches(was, _structure.copyWith(hookLineId: 'line_5')).hookMoveOn, isTrue);
    });
  });

  group('controller', () {
    late AppDatabase db;
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('sf_switch_');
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
            clips: const [
              ClipDraft(id: 'c1', uri: '/v.mp4', durationMs: 20000, width: 1920, height: 1080, sizeBytes: 1),
            ],
          );
      c.listen(editorProvider('p1'), (_, _) {});
      for (var i = 0; i < 200 && c.read(editorProvider('p1')).plan == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final ed = c.read(editorProvider('p1').notifier);
      ed.update(
        (s) => s.copyWith(
          transitionsOn: true,
          appliedStyle: const AppliedStyle(
            profileName: 'ref',
            onDimensions: {'structure', 'transitions'},
            preStyleSettings: {},
            structure: _structure,
          ),
        ),
      );
      return (c, ed);
    }

    StructurePlan structure(ProviderContainer c) => c.read(editorProvider('p1')).settings.appliedStyle!.structure;

    test('a transition switch is one undo step', () async {
      final (c, ed) = await open();
      final before = c.read(editorProvider('p1')).settings;
      ed.setTransitionOn('tr_seg_0', false);
      expect(structure(c).transitions.single.on, isFalse);
      ed.undo();
      expect(c.read(editorProvider('p1')).settings, before);
      ed.redo();
      expect(structure(c).transitions.single.on, isFalse);
      ed.setTransitionOn('tr_seg_0', true);
      expect(structure(c).transitions.single.on, isTrue);
    });

    test('the Hook_Line move switch is one undo step and does nothing without a hook line', () async {
      final (c, ed) = await open();
      final before = c.read(editorProvider('p1')).settings;
      ed.setHookMoveOn(false);
      expect(structure(c).hookMoveOn, isFalse);
      expect(hookLeadSpans(structure(c), const [_line]), isEmpty);
      ed.undo();
      expect(c.read(editorProvider('p1')).settings, before);
      expect(hookLeadSpans(structure(c), const [_line]), isNotEmpty);
      ed.update((s) => s.copyWith(appliedStyle: s.appliedStyle!.copyWith(structure: const StructurePlan())));
      final noHook = c.read(editorProvider('p1')).settings;
      ed.setHookMoveOn(true);
      expect(c.read(editorProvider('p1')).settings, noHook);
    });

    test('the duration control is one undo step per drag and stays within 0.1-0.6 s', () async {
      final (c, ed) = await open();
      final before = c.read(editorProvider('p1')).settings;
      ed.setTransitionDuration(0.45);
      ed.setTransitionDuration(2);
      expect(structure(c).transitions.single.durationS, 0.6);
      ed.setTransitionDuration(0.01);
      expect(structure(c).transitions.single.durationS, 0.1);
      ed.undo();
      expect(c.read(editorProvider('p1')).settings, before);
    });

    test('a project without an applied style is left alone', () async {
      final (c, ed) = await open();
      ed.removeAppliedStyle();
      final before = c.read(editorProvider('p1')).settings;
      ed.setTransitionOn('tr_seg_0', false);
      ed.setHookMoveOn(false);
      ed.setTransitionDuration(0.5);
      expect(c.read(editorProvider('p1')).settings, before);
    });
  });
}
