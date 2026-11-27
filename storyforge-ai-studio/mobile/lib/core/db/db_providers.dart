import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_database.dart';
import 'local_projects.dart';

/// The one local database. Tests override this with an in-memory database.
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final localProjectsRepoProvider = Provider<LocalProjects>((ref) => LocalProjects(ref.watch(databaseProvider)));

final projectSummariesProvider = StreamProvider.autoDispose<List<ProjectSummary>>(
  (ref) => ref.watch(localProjectsRepoProvider).watchSummaries(),
);

final localProjectProvider = StreamProvider.autoDispose.family<ProjectRow?, String>(
  (ref, id) => ref.watch(localProjectsRepoProvider).watchProject(id),
);

final localClipsProvider = StreamProvider.autoDispose.family<List<ClipRow>, String>(
  (ref, projectId) => ref.watch(localProjectsRepoProvider).watchClips(projectId),
);
