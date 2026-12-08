import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_database.g.dart';

/// Local store for projects. The phone owns the edit (see docs/ARCHITECTURE_V2.md).

@DataClassName('ProjectRow')
class Projects extends Table {
  TextColumn get id => text()();
  TextColumn get title => text().withLength(min: 1, max: 500)();
  TextColumn get language => text().withDefault(const Constant('auto'))();
  TextColumn get outputPreset => text().withDefault(const Constant('reels'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('ClipRow')
class Clips extends Table {
  TextColumn get id => text()();
  TextColumn get projectId => text().references(Projects, #id, onDelete: KeyAction.cascade)();

  /// 0-based position in the joined video.
  IntColumn get position => integer()();

  /// content:// URI from the picker (never copied) or an absolute path.
  TextColumn get uri => text()();
  TextColumn get displayName => text().nullable()();
  IntColumn get durationMs => integer()();
  IntColumn get width => integer()();
  IntColumn get height => integer()();
  IntColumn get rotation => integer().withDefault(const Constant(0))();
  RealColumn get fps => real().withDefault(const Constant(30))();
  BoolColumn get hasAudio => boolean().withDefault(const Constant(true))();
  BoolColumn get isHdr => boolean().withDefault(const Constant(false))();
  IntColumn get recordedAtMs => integer().nullable()();
  IntColumn get sizeBytes => integer().nullable()();
  TextColumn get thumbnailPath => text().nullable()();

  /// False when the picker gave no lifetime grant: the clip may need to be picked again later.
  BoolColumn get accessPersisted => boolean().withDefault(const Constant(false))();

  /// A still photo, copied into the project as a JPEG; [durationMs] is how long it shows.
  BoolColumn get isImage => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Cloud AI output per clip (transcript, pauses, ...), stored as JSON with its provenance.
@DataClassName('AnalysisResultRow')
class AnalysisResults extends Table {
  TextColumn get id => text()();
  TextColumn get projectId => text().references(Projects, #id, onDelete: KeyAction.cascade)();
  TextColumn get clipId => text().nullable().references(Clips, #id, onDelete: KeyAction.cascade)();
  TextColumn get kind => text()();
  TextColumn get json => text()();
  TextColumn get provenance => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One toggle-able item of the suggested edit (see "Suggestion model" in ARCHITECTURE_V2.md).
@DataClassName('SuggestionRow')
class Suggestions extends Table {
  TextColumn get id => text()();
  TextColumn get projectId => text().references(Projects, #id, onDelete: KeyAction.cascade)();
  TextColumn get clipId => text().nullable().references(Clips, #id, onDelete: KeyAction.cascade)();

  /// cut.silence, cut.filler, cut.retake, cut.offtopic, subtitle, caption, image, music, zoom
  TextColumn get kind => text()();
  RealColumn get startSeconds => real()();
  RealColumn get endSeconds => real()();
  TextColumn get payload => text().withDefault(const Constant('{}'))();
  RealColumn get confidence => real().nullable()();
  TextColumn get reason => text().nullable()();

  /// 'default' follows the category switch; 'on' / 'off' override it.
  TextColumn get status => text().withDefault(const Constant('default'))();
  TextColumn get provenance => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Editor snapshot per project. Keyed by a plain id (no foreign key) because the editor still
/// opens server-backed projects until B6 moves analysis to local projects.
@DataClassName('EditDocRow')
class EditDocs extends Table {
  TextColumn get projectId => text()();
  TextColumn get json => text()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {projectId};
}

/// A finished export kept on this phone. The file lives in app storage; [galleryUri] is set once
/// it is saved to the gallery.
@DataClassName('ExportRow')
class Exports extends Table {
  TextColumn get id => text()();
  TextColumn get projectId => text().nullable().references(Projects, #id, onDelete: KeyAction.setNull)();
  TextColumn get title => text()();
  TextColumn get path => text()();
  TextColumn get galleryUri => text().nullable()();
  IntColumn get durationMs => integer()();
  IntColumn get sizeBytes => integer()();
  IntColumn get width => integer()();
  IntColumn get height => integer()();
  TextColumn get thumbnailPath => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A matched style kept on this phone under a user-given name, reusable in any project. No
/// foreign key to [Projects]. [profileJson] is a schema-versioned `StyleProfile`.
@DataClassName('SavedStyleRow')
class SavedStyles extends Table {
  TextColumn get id => text()();
  TextColumn get name => text().withLength(min: 1, max: 40)();
  TextColumn get profileJson => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [Projects, Clips, AnalysisResults, Suggestions, EditDocs, Exports, SavedStyles])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? driftDatabase(name: 'storyforge'));

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) await m.createTable(exports);
      if (from < 3) await m.addColumn(clips, clips.isImage);
      if (from < 4) await m.createTable(savedStyles);
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
