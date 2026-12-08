import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/db/db_providers.dart';
import '../editor/edit_plan.dart';
import 'style_profile.dart';

/// Most Saved_Styles kept on the phone (Requirement 18.6).
const int kMaxSavedStyles = 50;

/// Longest and shortest name of a Saved_Style, in characters (Requirement 18.1).
const int kSavedStyleNameMin = 1;
const int kSavedStyleNameMax = 40;

/// Why a Saved_Style action was refused. [message] is worded for the user.
class SavedStyleException implements Exception {
  const SavedStyleException(this.code, this.message);

  static const invalidName = 'INVALID_NAME';
  static const limitReached = 'LIMIT_REACHED';
  static const notFound = 'NOT_FOUND';

  final String code;
  final String message;

  @override
  String toString() => 'SavedStyleException($code: $message)';
}

/// A style kept under a name. [profile] carries the same [name].
class SavedStyle {
  const SavedStyle({required this.id, required this.name, required this.profile, required this.createdAt});

  final String id;
  final String name;
  final StyleProfile profile;
  final DateTime createdAt;
}

/// Saved_Styles kept only on this phone, in the local database. No network calls.
class SavedStylesStore {
  SavedStylesStore(this._db, {DateTime Function()? now, String Function()? newId})
    : _now = now ?? DateTime.now,
      _newId = newId ?? newUuid;

  final AppDatabase _db;
  final DateTime Function() _now;
  final String Function() _newId;

  /// The name without surrounding spaces. Throws [SavedStyleException] when it is not 1 to 40
  /// characters.
  static String validateName(String raw) {
    final name = raw.trim();
    final n = name.runes.length;
    if (n < kSavedStyleNameMin || n > kSavedStyleNameMax) {
      throw const SavedStyleException(
        SavedStyleException.invalidName,
        'Give the style a name of 1 to $kSavedStyleNameMax characters.',
      );
    }
    return name;
  }

  /// Saves [profile] under [name]. Asks the user to delete a style first when 50 exist.
  Future<SavedStyle> save(String name, StyleProfile profile) async {
    final clean = validateName(name);
    return _db.transaction(() async {
      final count = await _db.savedStyles.count().getSingle();
      if (count >= kMaxSavedStyles) {
        throw const SavedStyleException(
          SavedStyleException.limitReached,
          'You have $kMaxSavedStyles saved styles. Delete one before saving another.',
        );
      }
      final named = profile.copyWith(name: clean);
      final row = SavedStylesCompanion.insert(
        id: _newId(),
        name: clean,
        profileJson: StyleProfilePrinter.print(named),
        createdAt: _now(),
      );
      await _db.into(_db.savedStyles).insert(row);
      return SavedStyle(id: row.id.value, name: clean, profile: named, createdAt: row.createdAt.value);
    });
  }

  /// Every Saved_Style, newest first. A row whose JSON cannot be read is left out.
  Future<List<SavedStyle>> list() async => _decode(await _query().get());

  /// Same as [list], updated when a style is saved, renamed or deleted.
  Stream<List<SavedStyle>> watch() => _query().watch().map(_decode);

  Future<SavedStyle?> get(String id) async {
    final row = await (_db.select(_db.savedStyles)..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : _toSaved(row);
  }

  Future<void> rename(String id, String name) async {
    final clean = validateName(name);
    final changed = await (_db.update(_db.savedStyles)
      ..where((t) => t.id.equals(id))).write(SavedStylesCompanion(name: Value(clean)));
    if (changed == 0) {
      throw const SavedStyleException(SavedStyleException.notFound, 'This saved style no longer exists.');
    }
  }

  Future<void> delete(String id) => (_db.delete(_db.savedStyles)..where((t) => t.id.equals(id))).go();

  Future<int> count() => _db.savedStyles.count().getSingle();

  SimpleSelectStatement<$SavedStylesTable, SavedStyleRow> _query() =>
      _db.select(_db.savedStyles)..orderBy([(t) => OrderingTerm.desc(t.createdAt), (t) => OrderingTerm.desc(t.rowId)]);

  List<SavedStyle> _decode(List<SavedStyleRow> rows) {
    final out = <SavedStyle>[];
    for (final r in rows) {
      final s = _toSaved(r);
      if (s != null) out.add(s);
    }
    return out;
  }

  /// The row's name is the one the user sees; the profile takes it too.
  SavedStyle? _toSaved(SavedStyleRow r) {
    try {
      final p = StyleProfileParser.parse(r.profileJson).copyWith(name: r.name);
      return SavedStyle(id: r.id, name: r.name, profile: p, createdAt: r.createdAt);
    } on ParseError {
      return null;
    }
  }
}

final savedStylesStoreProvider = Provider<SavedStylesStore>((ref) => SavedStylesStore(ref.watch(databaseProvider)));

final savedStylesProvider = StreamProvider.autoDispose<List<SavedStyle>>(
  (ref) => ref.watch(savedStylesStoreProvider).watch(),
);
