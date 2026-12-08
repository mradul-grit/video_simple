import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'db/app_database.dart';
import 'db/db_providers.dart';
import 'files.dart';

/// Space StoryForge uses on this phone, in bytes.
class StorageUsage {
  const StorageUsage({required this.projects, required this.exports, required this.cache});

  /// Thumbnails, photos, added media, dubs and pictures of every project.
  final int projects;

  /// Finished videos kept in the app (gallery copies are not counted).
  final int exports;

  /// Temporary files that can always be deleted.
  final int cache;

  int get total => projects + exports + cache;
}

/// What the app keeps on this phone, and the two ways to free it: clearing temporary files, and
/// removing every local project (for a shared phone, or before handing it on).
class DeviceStorage {
  DeviceStorage({required this.db, required this.supportDir, required this.tempDir});

  final AppDatabase db;
  final Future<Directory> Function() supportDir;
  final Future<Directory> Function() tempDir;

  Future<StorageUsage> usage() async {
    final base = (await supportDir()).path;
    final sizes = await Future.wait([
      _size(Directory('$base/projects')),
      _size(Directory('$base/exports')),
      _size(await tempDir()),
    ]);
    return StorageUsage(projects: sizes[0], exports: sizes[1], cache: sizes[2]);
  }

  /// Deletes temporary files (picker copies, recordings in progress, image downloads).
  Future<void> clearCache() async {
    final temp = await tempDir();
    if (!await temp.exists()) return;
    await for (final e in temp.list(followLinks: false)) {
      if (e is Directory) {
        await deleteTree(e);
      } else {
        try {
          await e.delete();
        } on FileSystemException {
          // In use or already gone.
        }
      }
    }
  }

  /// Removes every project, clip, edit and export from this phone, with their files. Videos the
  /// user saved to the gallery and the originals they picked are not touched.
  Future<void> removeAllProjects() async {
    await db.transaction(() async {
      // Children first, so it works whether or not foreign keys cascade.
      await db.delete(db.suggestions).go();
      await db.delete(db.analysisResults).go();
      await db.delete(db.clips).go();
      await db.delete(db.editDocs).go();
      await db.delete(db.exports).go();
      await db.delete(db.projects).go();
      await db.delete(db.savedStyles).go();
    });
    final base = (await supportDir()).path;
    await deleteTree(Directory('$base/projects'));
    await deleteTree(Directory('$base/exports'));
    await clearCache();
  }

  static Future<int> _size(Directory dir) async {
    var total = 0;
    try {
      if (!await dir.exists()) return 0;
      await for (final e in dir.list(recursive: true, followLinks: false)) {
        if (e is File) {
          try {
            total += await e.length();
          } on FileSystemException {
            // Deleted while counting.
          }
        }
      }
    } on FileSystemException {
      // Unreadable folder: count what was seen.
    }
    return total;
  }
}

final deviceStorageProvider = Provider<DeviceStorage>(
  (ref) => DeviceStorage(
    db: ref.watch(databaseProvider),
    supportDir: getApplicationSupportDirectory,
    tempDir: getTemporaryDirectory,
  ),
);

final storageUsageProvider = FutureProvider.autoDispose<StorageUsage>(
  (ref) => ref.watch(deviceStorageProvider).usage(),
);
