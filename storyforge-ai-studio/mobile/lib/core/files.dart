import 'dart:async';
import 'dart:io';

/// Writes [text] to [file] so a crash or a second writer can never leave half a file: the text
/// goes to a temporary file in the same folder, which then replaces the target in one step.
Future<void> writeAtomic(File file, String text) async {
  await file.parent.create(recursive: true);
  final tmp = File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
  await tmp.writeAsString(text, flush: true);
  await tmp.rename(file.path);
}

/// Runs async jobs one after another per key (e.g. read-modify-write of one JSON file), so two
/// finishing at the same moment cannot overwrite each other's change.
class KeyedLock {
  final _tails = <String, Future<void>>{};

  Future<T> run<T>(String key, Future<T> Function() job) {
    final prev = _tails[key] ?? Future<void>.value();
    final done = Completer<T>();
    final tail = prev.whenComplete(() async {
      try {
        done.complete(await job());
      } on Object catch (e, st) {
        done.completeError(e, st);
      }
    });
    _tails[key] = tail;
    unawaited(
      tail.whenComplete(() {
        if (identical(_tails[key], tail)) _tails.remove(key);
      }),
    );
    return done.future;
  }
}

/// Deletes [dir]'s contents asynchronously, ignoring files that are already gone.
Future<void> deleteTree(Directory dir) async {
  try {
    if (await dir.exists()) await dir.delete(recursive: true);
  } on FileSystemException {
    // Already gone, or in use: a later cleanup pass picks it up.
  }
}
