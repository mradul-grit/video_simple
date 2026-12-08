/// The flow state behind "Match a reference" (Requirements 15 to 19): checks, the analysis with its
/// stage and percentage, the Style_Summary data, Apply / Remove / Replace, Saved_Styles and the
/// Line_Priorities for the Structure dimension. It draws nothing; the screens (task 11) read
/// [StyleFlowState] and call the methods.
///
/// The provider is not auto-disposed, so an analysis keeps running when the user leaves the screen
/// and the result is there on return (Requirement 19.8). Nothing is stored while an analysis runs
/// except a marker with no file name and no Uri, so that after the app was closed the flow shows
/// "stopped, try again" (Requirement 19.9).
library;

import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_engine/media_engine.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/db/app_database.dart';
import '../../core/db/db_providers.dart';
import '../analysis/analysis_runner.dart';
import '../edit/edit_controller.dart';
import '../edit/export_state.dart';
import '../projects/clip_importer.dart';
import 'line_priorities_api.dart';
import 'reference_guards.dart';
import 'saved_styles.dart';
import 'style_analyzer.dart';
import 'style_applier.dart' as applier;
import 'style_profile.dart';

/// Where the flow is. The screens switch on this.
enum StylePhase {
  /// Nothing running and nothing to show.
  idle,

  /// The phone is below 15% and not charging: ask before starting ([StyleController.confirmLowBattery]).
  lowBatteryWarning,

  /// An export is running; the analysis starts when it ends (Requirement 19.10).
  waitingForExport,

  /// The analysis is running; see [StyleFlowState.stage] and [StyleFlowState.progress].
  analysing,

  /// A profile is ready for the Style_Summary and is not applied yet.
  ready,

  /// The profile is applied to the project.
  applied,

  /// The analysis could not run or failed; see [StyleFlowState.problem].
  problem,

  /// The user cancelled; the project is unchanged.
  cancelled,

  /// The app was closed during an analysis (Requirement 19.9). Pick the video again.
  stopped,
}

/// Where the Structure dimension stands.
enum StructurePhase {
  /// Structure is off, or the profile is not applied.
  notRequested,

  /// The clip analysis is not finished, so there is nothing to rank (Requirement 15.11).
  waitingForAnalysis,

  /// The rankings are being fetched.
  loading,

  /// The rankings are in use.
  ready,

  /// No answer from the server; applied without the rankings (Requirement 19.7).
  waitingForConnection,

  /// The rankings are missing for [StructureInfo.reason]; [StructureInfo.tryAgain] says if a retry helps.
  unavailable,
}

@immutable
class StructureInfo {
  const StructureInfo({
    this.phase = StructurePhase.notRequested,
    this.reason,
    this.tryAgain = false,
    this.retryAfterSeconds,
  });

  final StructurePhase phase;
  final String? reason;
  final bool tryAgain;
  final int? retryAfterSeconds;
}

const Object _keep = Object();

/// What the Style_Summary and the progress screen draw.
@immutable
class StyleFlowState {
  const StyleFlowState({
    this.phase = StylePhase.idle,
    this.stage = '',
    this.progress = 0,
    this.profile,
    this.onDimensions = const {},
    this.application,
    this.structure = const StructureInfo(),
    this.problem,
    this.notice,
    this.canRetry = false,
  });

  final StylePhase phase;

  /// The analysis stage in plain words, and the fraction (0..1) within it.
  final String stage;
  final double progress;

  /// The measured or saved profile, from [StylePhase.ready] on.
  final StyleProfile? profile;

  /// Dimensions that are switched on. Not_Measured ones are never in it.
  final Set<String> onDimensions;

  /// Statuses and notes of the applied style, from [StylePhase.applied] on.
  final applier.StyleApplication? application;
  final StructureInfo structure;

  /// The reason for [StylePhase.problem] or [StylePhase.stopped]. Its message has no Uri or file name.
  final ReferenceProblem? problem;

  /// A one-line message about the last save, rename, delete or Apply (plain words), or null.
  final String? notice;

  /// "Try again" can re-run the same reference now. False after a restart: the video is picked again.
  final bool canRetry;

  /// True while an analysis is running or waiting; a second one cannot start (Requirement 19.11).
  bool get busy =>
      phase == StylePhase.analysing || phase == StylePhase.waitingForExport || phase == StylePhase.lowBatteryWarning;

  /// The Not_Matched list of the Style_Summary (Requirement 14).
  List<NotMatchedItem> get notMatched => profile?.notMatched ?? const [];

  /// Whether the switch of [dimension] is on.
  bool isOn(String dimension) => onDimensions.contains(dimension);

  /// Dimensions the switch can be used for: the measured ones (Requirement 16.3).
  bool canSwitch(String dimension) => profile?.dimensions[dimension]?.status.isNotMeasured == false;

  /// Status of [dimension] for the summary: the applied one when there is one, else the profile's.
  DimensionStatus? statusOf(String dimension) =>
      application?.statuses[dimension] ?? profile?.dimensions[dimension]?.status;

  StyleFlowState copyWith({
    StylePhase? phase,
    String? stage,
    double? progress,
    Object? profile = _keep,
    Set<String>? onDimensions,
    Object? application = _keep,
    StructureInfo? structure,
    Object? problem = _keep,
    Object? notice = _keep,
    bool? canRetry,
  }) => StyleFlowState(
    phase: phase ?? this.phase,
    stage: stage ?? this.stage,
    progress: progress ?? this.progress,
    profile: identical(profile, _keep) ? this.profile : profile as StyleProfile?,
    onDimensions: onDimensions ?? this.onDimensions,
    application: identical(application, _keep) ? this.application : application as applier.StyleApplication?,
    structure: structure ?? this.structure,
    problem: identical(problem, _keep) ? this.problem : problem as ReferenceProblem?,
    notice: identical(notice, _keep) ? this.notice : notice as String?,
    canRetry: canRetry ?? this.canRetry,
  );
}

/// The dimensions to switch on for [profile]: every measured one (Requirement 16.3).
Set<String> defaultOnDimensions(StyleProfile profile) => {
  for (final e in profile.dimensions.entries)
    if (!e.value.status.isNotMeasured) e.key,
};

/// Problem_Message code when the phone has less than 100 MB free (Requirement 20.5).
const String kLowStorageCode = 'LOW_STORAGE';

/// Problem_Message code when another analysis is already running (Requirement 19.11).
const String kAnalysisBusyCode = 'ANALYSIS_BUSY';

/// Allows one style analysis at a time across the app (Requirement 19.11).
class StyleAnalysisGate {
  String? _owner;

  /// The project that holds the gate, or null.
  String? get owner => _owner;

  bool tryAcquire(String projectId) {
    if (_owner != null) return false;
    _owner = projectId;
    return true;
  }

  void release(String projectId) {
    if (_owner == projectId) _owner = null;
  }
}

final styleAnalysisGateProvider = Provider<StyleAnalysisGate>((ref) => StyleAnalysisGate());

final styleAnalyzerProvider = Provider<StyleAnalyzer>((ref) => StyleAnalyzer(engine: ref.watch(mediaEngineProvider)));

/// Free bytes in the app's storage. Replaceable in tests.
final referenceFreeBytesProvider = Provider<Future<int> Function()>((ref) {
  final engine = ref.watch(mediaEngineProvider);
  return () async => engine.freeBytes((await getApplicationSupportDirectory()).path);
});

/// The key of the "analysis was running" marker in the `EditDocs` table. It holds no Uri or name.
String _markerKey(String projectId) => 'style-run:$projectId';

class _Request {
  const _Request(this.uri, this.fileName, this.styleName);
  final String uri;
  final String? fileName;
  final String styleName;
}

class StyleController extends Notifier<StyleFlowState> {
  StyleController(this.projectId);

  final String projectId;

  _Request? _last;
  String? _taskId;
  Completer<void>? _exportWait;
  bool _cancelled = false;
  int _run = 0;

  @override
  StyleFlowState build() {
    unawaited(_checkStopped());
    return const StyleFlowState();
  }

  // ---- analysis ----

  /// Starts the analysis of [uri]. Does nothing while one is running or waiting. Checks storage
  /// (100 MB) and battery (below 15% and not charging asks first, see [confirmLowBattery]).
  Future<void> start(String uri, {String? fileName, String styleName = kDefaultStyleName}) =>
      _begin(_Request(uri, fileName, styleName), lowBatteryConfirmed: false);

  /// Starts the analysis the battery warning was shown for.
  Future<void> confirmLowBattery() {
    final r = _last;
    if (state.phase != StylePhase.lowBatteryWarning || r == null) return Future.value();
    return _begin(r, lowBatteryConfirmed: true);
  }

  /// "Try again": analyses the same reference again from the start (Requirement 19.4). Does nothing
  /// when the reference is not known any more (after a restart): pick the video again.
  Future<void> retry() {
    final r = _last;
    if (r == null || state.busy) return Future.value();
    return _begin(r, lowBatteryConfirmed: false);
  }

  Future<void> _begin(_Request r, {required bool lowBatteryConfirmed}) async {
    if (state.busy && !(lowBatteryConfirmed && state.phase == StylePhase.lowBatteryWarning)) return;
    _last = r;
    final gate = ref.read(styleAnalysisGateProvider);
    if (gate.owner != null && gate.owner != projectId) {
      _problem(kAnalysisBusyCode, 'Another style analysis is running. Wait for it to finish.', retryable: true);
      return;
    }

    // Storage first (Requirement 20.5), then battery (Requirement 20.10).
    try {
      final free = await ref.read(referenceFreeBytesProvider)();
      if (!ref.mounted) return;
      if (!hasRoomForReference(free)) {
        _problem(
          kLowStorageCode,
          'Not enough free space. The analysis needs 100 MB; free some space and try again.',
          retryable: true,
        );
        return;
      }
    } on Object {
      // The phone does not say: go on.
    }
    if (!lowBatteryConfirmed) {
      try {
        final b = await ref.read(mediaEngineProvider).batteryState();
        if (!ref.mounted) return;
        if (shouldWarnLowBattery(percent: b.percent, charging: b.charging)) {
          state = state.copyWith(phase: StylePhase.lowBatteryWarning, problem: null, canRetry: true);
          return;
        }
      } on Object {
        // Unknown battery never warns.
      }
    }

    if (!gate.tryAcquire(projectId)) {
      _problem(kAnalysisBusyCode, 'Another style analysis is running. Wait for it to finish.', retryable: true);
      return;
    }
    final run = ++_run;
    _cancelled = false;
    try {
      await _writeMarker();
      if (!await _waitForExport(run)) {
        if (ref.mounted && run == _run) state = state.copyWith(phase: StylePhase.cancelled, canRetry: true);
        return;
      }
      if (!ref.mounted || run != _run) return;
      final taskId = _taskId = MediaEngine.newTaskId();
      state = state.copyWith(
        phase: StylePhase.analysing,
        stage: '',
        progress: 0,
        problem: null,
        notice: null,
        canRetry: true,
      );
      final result = await ref
          .read(styleAnalyzerProvider)
          .run(
            r.uri,
            fileName: r.fileName,
            styleName: r.styleName,
            taskId: taskId,
            onStage: (stage, p) {
              if (ref.mounted && run == _run && state.phase == StylePhase.analysing) {
                state = state.copyWith(stage: stage, progress: p.clamp(0.0, 1.0).toDouble());
              }
            },
          );
      if (!ref.mounted || run != _run) return;
      _taskId = null;
      state = switch (result) {
        ReferenceOk(:final profile) => state.copyWith(
          phase: StylePhase.ready,
          profile: profile,
          onDimensions: defaultOnDimensions(profile),
          application: null,
          structure: const StructureInfo(),
          problem: null,
          progress: 1,
        ),
        ReferenceProblem() => state.copyWith(phase: StylePhase.problem, problem: result, canRetry: true),
        ReferenceCancelled() => state.copyWith(phase: StylePhase.cancelled, canRetry: true),
      };
    } finally {
      gate.release(projectId);
      if (run == _run) await _clearMarker();
    }
  }

  /// Waits while an export runs. False when the user cancelled the wait.
  Future<bool> _waitForExport(int run) async {
    final running = ref.read(exportRunningProvider);
    if (!running.value) return true;
    if (!ref.mounted) return false;
    state = state.copyWith(phase: StylePhase.waitingForExport, problem: null, notice: null, canRetry: true);
    final wait = _exportWait = Completer<void>();
    void onChange() {
      if (!running.value && !wait.isCompleted) wait.complete();
    }

    running.addListener(onChange);
    try {
      await wait.future;
    } finally {
      running.removeListener(onChange);
      _exportWait = null;
    }
    return ref.mounted && run == _run && !_cancelled;
  }

  /// Cancel: stops the analysis (the phone stops within 2 seconds) or the wait for an export. The
  /// project is unchanged (Requirement 19.2).
  Future<void> cancel() async {
    if (state.phase == StylePhase.lowBatteryWarning) {
      state = state.copyWith(phase: StylePhase.cancelled, canRetry: true);
      return;
    }
    if (!state.busy) return;
    _cancelled = true;
    final wait = _exportWait;
    if (wait != null && !wait.isCompleted) wait.complete();
    final id = _taskId;
    if (id != null) {
      try {
        await ref.read(mediaEngineProvider).cancel(id);
      } on Object {
        // The analysis ends on its own.
      }
    }
  }

  /// Back to nothing: leaves the problem, cancelled or stopped screen.
  void dismiss() {
    if (state.busy) return;
    state = state.copyWith(phase: StylePhase.idle, problem: null, notice: null);
  }

  void _problem(String code, String message, {required bool retryable}) {
    if (!ref.mounted) return;
    state = state.copyWith(
      phase: StylePhase.problem,
      problem: ReferenceProblem(code: code, message: message, retryable: retryable),
      canRetry: true,
    );
  }

  Future<void> _checkStopped() async {
    try {
      final db = ref.read(databaseProvider);
      final row =
          await (db.select(db.editDocs)..where((d) => d.projectId.equals(_markerKey(projectId)))).getSingleOrNull();
      if (row == null || !ref.mounted) return;
      await _clearMarker();
      if (ref.mounted && state.phase == StylePhase.idle) {
        state = state.copyWith(
          phase: StylePhase.stopped,
          problem: const ReferenceProblem(
            code: 'STOPPED',
            message: 'The analysis stopped when the app was closed. Pick the video again and try again.',
            retryable: true,
          ),
          canRetry: false,
        );
      }
    } on Object {
      // No marker to read: the entry point shows its normal state.
    }
  }

  Future<void> _writeMarker() async {
    try {
      final db = ref.read(databaseProvider);
      await db
          .into(db.editDocs)
          .insertOnConflictUpdate(
            EditDocsCompanion(
              projectId: Value(_markerKey(projectId)),
              json: const Value('{}'),
              updatedAt: Value(DateTime.now()),
            ),
          );
    } on Object {
      // Without the marker a restart shows the normal state.
    }
  }

  Future<void> _clearMarker() async {
    try {
      final db = ref.read(databaseProvider);
      await (db.delete(db.editDocs)..where((d) => d.projectId.equals(_markerKey(projectId)))).go();
    } on Object {
      // Nothing to clear.
    }
  }

  // ---- saved styles ----

  /// Shows a Saved_Style's dimensions for this project without a reference video (Requirement 18.4).
  void useSaved(SavedStyle saved) {
    if (state.busy) return;
    state = state.copyWith(
      phase: StylePhase.ready,
      profile: saved.profile,
      onDimensions: defaultOnDimensions(saved.profile),
      application: null,
      structure: const StructureInfo(),
      problem: null,
      notice: null,
      canRetry: false,
    );
  }

  /// Saves the current profile under [name]. Returns false and sets [StyleFlowState.notice] when the
  /// name is not 1 to 40 characters or 50 styles exist (Requirements 18.1 and 18.6).
  Future<bool> saveStyle(String name) async {
    final p = state.profile;
    if (p == null) return false;
    try {
      final saved = await ref.read(savedStylesStoreProvider).save(name, p);
      if (!ref.mounted) return true;
      state = state.copyWith(profile: saved.profile, notice: 'Saved as \u201c${saved.name}\u201d.');
      return true;
    } on SavedStyleException catch (e) {
      if (ref.mounted) state = state.copyWith(notice: e.message);
      return false;
    }
  }

  Future<bool> renameSaved(String id, String name) async {
    try {
      await ref.read(savedStylesStoreProvider).rename(id, name);
      return true;
    } on SavedStyleException catch (e) {
      if (ref.mounted) state = state.copyWith(notice: e.message);
      return false;
    }
  }

  Future<void> deleteSaved(String id) => ref.read(savedStylesStoreProvider).delete(id);

  // ---- summary switches, apply, remove ----

  /// Switches [dimension] on or off. Before Apply this only changes the pending set; after Apply it
  /// is one undo step in the editor (Requirements 16.5 and 16.6). A Not_Measured dimension stays off.
  void setDimension(String dimension, {required bool on}) {
    final p = state.profile;
    if (p == null || !state.canSwitch(dimension)) return;
    final next = {...state.onDimensions};
    if (on ? !next.add(dimension) : !next.remove(dimension)) return;
    if (state.phase == StylePhase.applied) {
      final app = ref.read(editorProvider(projectId).notifier).setStyleDimension(dimension, on: on);
      state = state.copyWith(onDimensions: next, application: app ?? state.application);
      if (dimension == 'structure') unawaited(requestPriorities());
    } else {
      state = state.copyWith(onDimensions: next);
    }
  }

  /// Applies the profile with the switched-on dimensions as one undo step, replacing an applied
  /// style (Requirements 15.3 and 17.4). Works offline: the Structure rankings follow when they
  /// arrive, without a new undo step.
  void apply() {
    final p = state.profile;
    if (p == null || (state.phase != StylePhase.ready && state.phase != StylePhase.applied)) return;
    final editor = ref.read(editorProvider(projectId).notifier);
    final app = editor.applyStyleProfile(p, state.onDimensions, prioritiesMissingReason: _waitingReason);
    state = state.copyWith(phase: StylePhase.applied, application: app, notice: null, structure: const StructureInfo());
    unawaited(requestPriorities());
  }

  static const _waitingReason = 'the line rankings have not arrived yet';

  /// Removes the applied style as one undo step (Requirement 17.2). The profile stays for a new Apply.
  void remove() {
    if (state.phase != StylePhase.applied) return;
    ref.read(editorProvider(projectId).notifier).removeAppliedStyle();
    state = state.copyWith(
      phase: StylePhase.ready,
      application: null,
      structure: const StructureInfo(),
      onDimensions: defaultOnDimensions(state.profile!),
    );
  }

  // ---- reopened project ----

  /// Makes a style that is already applied to the project (stored in the edit settings) usable
  /// after the project was reopened or the app restarted: the profile comes from the record
  /// ([AppliedStyle.profileJson]), is bound to the editor, and the flow goes to [StylePhase.applied]
  /// so the summary switches and "Remove style" work. Does nothing before the editor has loaded,
  /// without an applied style, while an analysis runs, or while a new reference waits for Apply.
  /// Returns true when the style is usable.
  bool restoreApplied() {
    final editorState = ref.read(editorProvider(projectId));
    final a = editorState.settings.appliedStyle;
    if (!editorState.loaded || a == null || state.busy) return false;
    final editor = ref.read(editorProvider(projectId).notifier);
    if (editor.styleProfile != null && state.phase == StylePhase.applied) return true;
    StyleProfile? profile = editor.styleProfile;
    final text = a.profileJson;
    if (profile == null && text != null) {
      try {
        profile = StyleProfileParser.parse(text);
      } on ParseError {
        profile = null;
      }
    }
    profile ??= state.phase == StylePhase.applied ? state.profile : null;
    if (profile == null) return false;
    final app = editor.restoreStyle(profile);
    if (state.phase != StylePhase.ready) {
      state = state.copyWith(
        phase: StylePhase.applied,
        profile: profile,
        onDimensions: {...a.onDimensions},
        application: app ?? state.application,
        structure: const StructureInfo(),
        problem: null,
        notice: null,
      );
      unawaited(requestPriorities());
    }
    return true;
  }

  // ---- Line_Priorities ----

  /// The finished clip analysis ids in clip order, or null when a video clip has none yet.
  Future<List<String>?> _clipJobIds() async {
    final clips = await ref.read(localProjectsRepoProvider).clips(projectId);
    final store = ref.read(analysisStoreProvider);
    final ids = <String>[];
    for (final c in clips) {
      if (c.isImage) continue;
      final id = await store.doneJobId(projectId, c.id);
      if (id == null) return null;
      ids.add(id);
    }
    return ids.isEmpty ? null : ids;
  }

  /// Asks for the Line_Priorities of the Structure dimension and hands them to the editor
  /// (Requirement 13.13). Also the "Try again" and "clip analysis finished" action. Never throws.
  Future<void> requestPriorities() async {
    final p = state.profile;
    if (p == null || state.phase != StylePhase.applied || !state.isOn('structure')) {
      if (ref.mounted && state.structure.phase != StructurePhase.notRequested) {
        state = state.copyWith(structure: const StructureInfo());
      }
      return;
    }
    if (state.structure.phase == StructurePhase.loading) return;
    state = state.copyWith(structure: const StructureInfo(phase: StructurePhase.loading));
    final ids = await _clipJobIds();
    if (!ref.mounted) return;
    if (ids == null) {
      const reason = 'the clip analysis is not finished yet';
      ref.read(editorProvider(projectId).notifier).setLinePriorities(null, missingReason: reason);
      state = state.copyWith(structure: const StructureInfo(phase: StructurePhase.waitingForAnalysis, reason: reason));
      return;
    }
    final result = await ref.read(linePrioritiesServiceProvider).load(projectId: projectId, clipJobIds: ids);
    if (!ref.mounted || state.phase != StylePhase.applied || !state.isOn('structure')) return;
    final editor = ref.read(editorProvider(projectId).notifier);
    if (result.isAvailable) {
      editor.setLinePriorities(result.priorities);
      state = state.copyWith(structure: const StructureInfo(phase: StructurePhase.ready));
      return;
    }
    editor.setLinePriorities(null, missingReason: result.reason);
    state = state.copyWith(
      structure: StructureInfo(
        phase: result.waitingForConnection ? StructurePhase.waitingForConnection : StructurePhase.unavailable,
        reason: result.reason,
        tryAgain: result.tryAgain,
        retryAfterSeconds: result.retryAfterSeconds,
      ),
    );
  }
}

final styleControllerProvider = NotifierProvider.family<StyleController, StyleFlowState, String>(StyleController.new);
