import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/db/app_database.dart';
import '../../core/db/db_providers.dart';
import 'editor_doc.dart';

/// Local, per-project copy of the edit. Written on every change so an app kill or a
/// dropped connection never loses work (local-first).
abstract interface class DraftStore {
  Future<Map<String, dynamic>?> load(String projectId);
  Future<void> save(String projectId, Map<String, dynamic> draft);
}

/// Keeps the editor snapshot in the local database (table `edit_docs`).
class DriftDraftStore implements DraftStore {
  DriftDraftStore(this.db);

  final AppDatabase db;

  @override
  Future<Map<String, dynamic>?> load(String projectId) async {
    final row = await (db.select(db.editDocs)..where((d) => d.projectId.equals(projectId))).getSingleOrNull();
    if (row == null) return null;
    try {
      return (jsonDecode(row.json) as Map).cast<String, dynamic>();
    } on FormatException {
      return null; // a corrupt draft is ignored, the server copy still loads
    }
  }

  @override
  Future<void> save(String projectId, Map<String, dynamic> draft) => db
      .into(db.editDocs)
      .insertOnConflictUpdate(
        EditDocsCompanion.insert(projectId: projectId, json: jsonEncode(draft), updatedAt: DateTime.now()),
      );
}

class MemoryDraftStore implements DraftStore {
  final drafts = <String, Map<String, dynamic>>{};

  @override
  Future<Map<String, dynamic>?> load(String projectId) async => drafts[projectId];

  @override
  Future<void> save(String projectId, Map<String, dynamic> draft) async =>
      drafts[projectId] = jsonDecode(jsonEncode(draft)) as Map<String, dynamic>;
}

final draftStoreProvider = Provider<DraftStore>((ref) => DriftDraftStore(ref.watch(databaseProvider)));

enum SaveState {
  saved('Saved'),
  saving('Saving\u2026'),
  pending('Unsaved changes'),
  offline('Saved on this device'),
  failed("Couldn't save a change");

  const SaveState(this.label);
  final String label;
}

/// Saves [EditorDoc] snapshots: locally at once, then to the server after a short pause.
///
/// The server is updated through the existing review endpoints, one PATCH per changed cut
/// or caption. Caption style lives in the draft and in the export manifest.
class Autosave extends ChangeNotifier {
  Autosave({
    required this.api,
    required this.store,
    required this.projectId,
    required EditorDoc synced,
    this.delay = const Duration(milliseconds: 700),
  }) : _synced = synced;

  final StoryForgeApi api;
  final DraftStore store;
  final String projectId;
  final Duration delay;

  EditorDoc _synced; // what the server is known to hold
  EditorDoc? _latest;
  Timer? _timer;
  Future<void>? _running;
  bool _disposed = false;

  SaveState state = SaveState.saved;
  String? lastError;

  /// The server gained items (story analysis finished): they are already saved there.
  void absorbServer(EditorDoc server) => _synced = _synced.withMissingFrom(server);

  /// Record [doc]: write the local draft now and schedule a server sync.
  void changed(EditorDoc doc) {
    _latest = doc;
    _writeDraft(doc, synced: false);
    _set(SaveState.pending);
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(flush()));
  }

  /// Push everything pending to the server. Safe to call repeatedly; returns when idle.
  Future<void> flush() async {
    _timer?.cancel();
    while (_running != null) {
      await _running;
    }
    final doc = _latest;
    if (doc == null) return;
    final run = _sync(doc);
    _running = run;
    try {
      await run;
    } finally {
      _running = null;
    }
  }

  Future<void> _sync(EditorDoc doc) async {
    _set(SaveState.saving);
    try {
      for (final e in doc.cuts.entries) {
        final before = _synced.cuts[e.key];
        final now = e.value;
        if (before == now) continue;
        final boundsChanged = before == null || before.start != now.start || before.end != now.end;
        // The API has no "unreviewed" state; for the export, unreviewed and kept are the same.
        await api.reviewCut(
          projectId,
          e.key,
          accepted: now.accepted ?? false,
          start: boundsChanged ? now.start : null,
          end: boundsChanged ? now.end : null,
        );
        _synced = _synced.withCut(e.key, now);
      }
      for (final e in doc.captions.entries) {
        final before = _synced.captions[e.key];
        final now = e.value;
        if (before == now) continue;
        await api.editCaption(
          projectId,
          e.key,
          text: before?.text != now.text ? now.text : null,
          accepted: before?.shown != now.shown ? now.shown : null,
        );
        _synced = _synced.withCaption(e.key, now);
      }
      _synced = _synced.withStyle(doc.style);
      if (identical(_latest, doc)) {
        _latest = null;
        await _writeDraft(doc, synced: true);
        _set(SaveState.saved);
      }
      lastError = null;
    } on ApiException catch (e) {
      lastError = e.message;
      final transient = e.statusCode == null || e.statusCode! >= 500;
      if (transient) {
        // Offline or server trouble: the draft is safe on the device; retry shortly.
        _set(SaveState.offline);
        if (!_disposed) {
          _timer?.cancel();
          _timer = Timer(const Duration(seconds: 5), () => unawaited(flush()));
        }
      } else {
        // The server refused this edit (e.g. a re-analysis removed the cut). Retrying the
        // same request cannot succeed, so stop and tell the user.
        _latest = null;
        _set(SaveState.failed);
      }
    }
  }

  Future<void> _writeDraft(EditorDoc doc, {required bool synced}) =>
      store.save(projectId, {'doc': doc.toJson(), 'synced': synced, 'saved_at': DateTime.now().toIso8601String()});

  void _set(SaveState s) {
    if (_disposed || state == s) return;
    state = s;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    if (_latest != null) unawaited(_sync(_latest!)); // best effort; the draft is already saved
    super.dispose();
  }
}

/// Open state for the editor: the server copy, overlaid with a local draft when that draft
/// holds edits the server never received.
({EditorDoc doc, bool restored}) resolveDraft(EditorDoc server, Map<String, dynamic>? draft) {
  if (draft == null || draft['doc'] is! Map) return (doc: server, restored: false);
  final local = EditorDoc.fromJson((draft['doc'] as Map).cast());
  if (draft['synced'] == true) {
    return (doc: server.withStyle(local.style), restored: false); // server wins; keep style
  }
  final merged = EditorDoc(
    cuts: {
      ...server.cuts,
      for (final e in local.cuts.entries)
        if (server.cuts.containsKey(e.key)) e.key: e.value,
    },
    captions: {
      ...server.captions,
      for (final e in local.captions.entries)
        if (server.captions.containsKey(e.key)) e.key: e.value,
    },
    style: local.style,
  );
  return (doc: merged, restored: !merged.sameContentAs(server));
}
