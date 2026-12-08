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
import 'package:storyforge_mobile/features/edit/edit_settings.dart';
import 'package:storyforge_mobile/features/projects/clip_importer.dart';
import 'package:storyforge_mobile/features/style/structure_planner.dart';
import 'package:storyforge_mobile/features/style/style_applier.dart' as applier;
import 'package:storyforge_mobile/features/style/style_profile.dart';
import 'package:storyforge_mobile/features/style/transition_planner.dart';

import '../fakes.dart';

/// Five trims at 2-3, 5-6, ... s of a 20 s clip: six segments, five Shot_Boundaries.
final _trims = [
  for (var i = 0; i < 5; i++)
    LengthTrim(id: 'trim_$i', clipId: 'c1', lineIndices: [i], start: 2.0 + i * 3, end: 3.0 + i * 3),
];

StyleProfile _profile() => StyleProfile(
  name: 'ref',
  analyzedAt: DateTime.utc(2025),
  transitions: const TransitionsStyle(
    status: DimensionStatus.matched(),
    rates: {TransitionKind.crossDissolve: 1},
    medianDurationS: {TransitionKind.crossDissolve: 0.2},
  ),
);

List<ShotBoundary> _boundaries(int n) => [
  for (var i = 0; i < n; i++) ShotBoundary(id: 'seg_$i', outgoingLengthS: 3, incomingLengthS: 3),
];

Map<TransitionKind, int> _counts(List<PlanTransition> ts) => {
  for (final k in TransitionKind.values)
    if (ts.any((t) => t.kind == k)) k: ts.where((t) => t.kind == k).length,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mix helpers', () {
    test('a share change keeps the total at most 1 by scaling the other kinds', () {
      final mix = mixWithShare(
        {TransitionKind.crossDissolve: 0.5, TransitionKind.zoom: 0.3},
        TransitionKind.flash,
        0.6,
      );
      expect(mix.values.fold(0.0, (a, b) => a + b), closeTo(1.0, 1e-9));
      expect(mix[TransitionKind.flash], 0.6);
      expect(mix[TransitionKind.crossDissolve]! / mix[TransitionKind.zoom]!, closeTo(0.5 / 0.3, 1e-9));
    });
  });

  group('record', () {
    test('the user choices round-trip, and a record without them loads and prints unchanged', () {
      const user = UserTransitions(
        mix: {TransitionKind.zoom: 0.4},
        kinds: {'tr_seg_1': TransitionKind.flash},
        durationS: 0.45,
      );
      const a = AppliedStyle(
        profileName: 'r',
        onDimensions: {'transitions'},
        preStyleSettings: {},
        userTransitions: user,
      );
      final back = AppliedStyle.fromJson(a.toJson());
      expect(back, a);
      expect(back.userTransitions.mix![TransitionKind.zoom], 0.4);
      expect(back.userTransitions.kinds['tr_seg_1'], TransitionKind.flash);
      expect(back.userTransitions.durationS, 0.45);
      const plain = AppliedStyle(profileName: 'r', onDimensions: {}, preStyleSettings: {});
      expect(plain.toJson().containsKey('user_transitions'), isFalse);
      expect(AppliedStyle.fromJson(plain.toJson()).userTransitions.isEmpty, isTrue);
    });
  });

  group('a re-apply keeps what the user chose', () {
    applier.StyleApplication run(UserTransitions user) => applier.applyStyle(
      _profile(),
      const EditSettings(),
      onDimensions: {'transitions'},
      inputs: applier.StyleInputs(boundaries: _boundaries(5), userTransitions: user),
    );

    test('without a choice the reference decides; with one the mix, kind and duration win', () {
      final base = run(UserTransitions.empty);
      final baseTs = base.settings.appliedStyle!.structure.transitions;
      expect(_counts(baseTs), {TransitionKind.crossDissolve: 5});
      expect(baseTs.first.durationS, 0.2);

      final id0 = baseTs.first.id;
      final user = UserTransitions(
        mix: const {TransitionKind.zoom: 0.4, TransitionKind.flash: 0.2},
        kinds: {id0: TransitionKind.slidePush},
        durationS: 0.5,
      );
      final again = run(user);
      final a = again.settings.appliedStyle!;
      expect(a.userTransitions, user);
      expect(a.structure.transitions.every((t) => t.durationS == 0.5), isTrue);
      expect(a.structure.transitions.firstWhere((t) => t.id == id0).kind, TransitionKind.slidePush);
      // 5 boundaries: 2 zoom, 1 flash, 2 hard cuts (the first transition's kind was then replaced).
      expect(a.structure.transitions.length, 3);
      expect(again.statuses['transitions']!.isMatched, isTrue);
    });

    test('a controller re-apply passes the stored choices back', () {
      final first = run(const UserTransitions(mix: {TransitionKind.zoom: 0.4}, durationS: 0.35));
      final settings = first.settings;
      final stored = settings.appliedStyle!.userTransitions;
      final second = applier.applyStyle(
        _profile(),
        settings,
        onDimensions: {'transitions'},
        inputs: applier.StyleInputs(boundaries: _boundaries(5), userTransitions: stored),
      );
      expect(second.settings.appliedStyle!.structure, settings.appliedStyle!.structure);
      expect(second.settings.appliedStyle!.userTransitions, stored);
    });

    test('no applied style: the same settings as before', () {
      final r = applier.applyStyle(_profile(), const EditSettings(), onDimensions: <String>{});
      expect(r.settings.appliedStyle!.userTransitions.isEmpty, isTrue);
      expect(r.settings.appliedStyle!.toJson().containsKey('user_transitions'), isFalse);
    });
  });

  group('controller', () {
    late AppDatabase db;
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('sf_mix_');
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
          appliedStyle: AppliedStyle(
            profileName: 'ref',
            onDimensions: const {'structure', 'transitions'},
            preStyleSettings: const {},
            structure: StructurePlan(trims: _trims),
          ),
        ),
      );
      return (c, ed);
    }

    EditorState st(ProviderContainer c) => c.read(editorProvider('p1'));
    AppliedStyle applied(ProviderContainer c) => st(c).settings.appliedStyle!;

    test('a mix change re-plans the transitions as one undo step', () async {
      final (c, ed) = await open();
      expect(st(c).plan!.timeline.segments.length, 6);
      final before = st(c).settings;
      ed.setTransitionShare(TransitionKind.flash, 0.2);
      ed.setTransitionShare(TransitionKind.flash, 0.4);
      expect(_counts(applied(c).structure.transitions), {TransitionKind.flash: 2});
      expect(applied(c).userTransitions.mix![TransitionKind.flash], 0.4);
      ed.undo();
      expect(st(c).settings, before);
      ed.redo();
      expect(_counts(applied(c).structure.transitions), {TransitionKind.flash: 2});
    });

    test('a transition switched off stays off, and the duration and a picked kind are stored', () async {
      final (c, ed) = await open();
      ed.setTransitionShare(TransitionKind.zoom, 0.2);
      final id = applied(c).structure.transitions.single.id;
      ed.setTransitionOn(id, false);
      ed.setTransitionShare(TransitionKind.zoom, 1);
      expect(applied(c).structure.transitions.length, 5);
      expect(applied(c).structure.transitions.firstWhere((t) => t.id == id).on, isFalse);
      expect(applied(c).structure.transitions.where((t) => !t.on).length, 1);
      ed.setTransitionDuration(0.45);
      ed.setTransitionKind(id, TransitionKind.flash);
      final u = applied(c).userTransitions;
      expect(u.durationS, 0.45);
      expect(u.kinds[id], TransitionKind.flash);
      // A new mix gives new kinds but keeps the duration.
      ed.setTransitionShare(TransitionKind.zoom, 0.6);
      expect(applied(c).userTransitions.kinds, isEmpty);
      expect(applied(c).structure.transitions.every((t) => t.durationS == 0.45), isTrue);
      // All hard cuts: no transitions, and the controls stay reachable (transitions stay on).
      ed.setTransitionShare(TransitionKind.zoom, 0);
      expect(applied(c).structure.transitions, isEmpty);
      expect(st(c).settings.transitionsOn, isTrue);
    });

    test('without an applied style a mix change does nothing', () async {
      final (c, ed) = await open();
      ed.removeAppliedStyle();
      final before = st(c).settings;
      ed.setTransitionShare(TransitionKind.flash, 0.5);
      expect(st(c).settings, before);
    });

    test('trim rows show their words, shortened, and switch independently', () async {
      final (c, ed) = await open();
      final trims = st(c).items.where((i) => i.kind == 'cut.trim').toList();
      expect(trims.length, 5);
      final before = st(c).settings;
      expect(st(c).isOn(trims[1]), isTrue);
      expect(st(c).isOn(trims[2]), isTrue);
      ed.toggleItem(trims[1]);
      expect(st(c).isOn(trims[1]), isFalse);
      expect(st(c).isOn(trims[2]), isTrue);
      expect(st(c).plan!.timeline.segments.length, 5);
      ed.undo();
      expect(st(c).settings, before);
      expect(st(c).plan!.timeline.segments.length, 6);
    });
  });

  group('trim row words', () {
    test('the words of the trimmed lines are the label, with an ellipsis when long', () {
      final lines = [
        const TranscriptLine(index: 1, clipId: 'c1', start: 2, end: 3, text: 'um so basically'),
        const TranscriptLine(index: 2, clipId: 'c1', start: 3, end: 4, text: 'that was the point'),
        TranscriptLine(index: 3, clipId: 'c1', start: 5, end: 6, text: 'x' * 200),
      ];
      final items = structureItems(
        StructurePlan(
          trims: [
            const LengthTrim(id: 'a', clipId: 'c1', lineIndices: [1, 2], start: 2, end: 4),
            const LengthTrim(id: 'b', clipId: 'c1', lineIndices: [3], start: 5, end: 6),
            const LengthTrim(id: 'c', clipId: 'c1', lineIndices: [9], start: 7, end: 8),
          ],
        ),
        lines: lines,
      );
      expect(items[0].label, 'um so basically that was the point');
      expect(items[1].label.length, kTrimWordsMaxChars + 1);
      expect(items[1].label.endsWith('\u2026'), isTrue);
      expect(items[2].label, 'Trimmed line');
    });
  });
}
