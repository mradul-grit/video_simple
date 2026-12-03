import 'dart:io';

import 'package:android_file_picker/android_file_picker.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_engine/media_engine.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/local_projects.dart';

/// Most clips (videos and photos) one project can hold.
const maxClipsPerProject = 30;

/// Photos are stored with their longest side at most this many pixels (enough for 4K output).
const photoMaxSide = 2560;

final _photoName = RegExp(r'\.(jpe?g|png|webp|heic|heif|bmp)$', caseSensitive: false);

/// Whether a picked file looks like a photo (by its name; probing decides when in doubt).
bool looksLikePhoto(String? name, String uri) => _photoName.hasMatch(name ?? '') || _photoName.hasMatch(uri);

/// What the system picker returned for one video or photo. Videos are never copied; photos are
/// copied into the project as a right-sized JPEG.
typedef PickedVideo = ({String uri, String? name});

/// Opens the system picker for several videos and photos. Replaced with a fake in tests.
final clipPickerProvider = Provider<Future<List<PickedVideo>> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(
      // The document picker (not the gallery shortcut) so access can be kept across restarts.
      type: FileType.custom,
      allowedExtensions: const [
        'mp4',
        'mov',
        'm4v',
        'mkv',
        'webm',
        '3gp',
        'jpg',
        'jpeg',
        'png',
        'webp',
        'heic',
        'heif',
      ],
      androidOptions: const FilePickerAndroidOptions(
        safOptions: AndroidSAFOptions(grant: AndroidSAFGrant.lifetime, copyToCache: false),
      ),
    );
    return [for (final f in files) (uri: f.path ?? f.uri.toString(), name: f.name)];
  },
);

final mediaEngineProvider = Provider<MediaEngine>((ref) => MediaEngine());

/// Where per-project files (thumbnails, later audio and cleaned voice) live.
final projectsDirProvider = Provider<Future<Directory> Function()>(
  (ref) => () async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/projects').create(recursive: true);
  },
);

class ImportResult {
  const ImportResult({
    required this.clips,
    required this.failed,
    required this.skippedDuplicates,
    required this.overLimit,
  });

  final List<ClipDraft> clips;

  /// Display names of videos that could not be read.
  final List<String> failed;
  final int skippedDuplicates;
  final int overLimit;
}

/// Turns picker results into storable clips: grants access, probes, makes a thumbnail.
class ClipImporter {
  ClipImporter({required this.engine, required this.projectsDir});

  final MediaEngine engine;
  final Future<Directory> Function() projectsDir;
  static const _uuid = Uuid();

  /// [existingUris] are the clips already in the project; [room] is how many more fit.
  Future<ImportResult> import({
    required String projectId,
    required List<PickedVideo> picked,
    Set<String> existingUris = const {},
    int room = maxClipsPerProject,
    void Function(int done, int total)? onProgress,
  }) async {
    final seen = {...existingUris};
    final fresh = <PickedVideo>[];
    var dupes = 0;
    for (final p in picked) {
      if (!seen.add(p.uri)) {
        dupes++;
      } else {
        fresh.add(p);
      }
    }
    final accepted = fresh.take(room).toList();
    final over = fresh.length - accepted.length;

    final out = <ClipDraft>[];
    final failed = <String>[];
    for (var i = 0; i < accepted.length; i++) {
      onProgress?.call(i, accepted.length);
      final p = accepted[i];
      try {
        final id = _uuid.v4();
        final base = '${(await projectsDir()).path}/$projectId';
        Future<ClipInfo> photo() => engine.importPhoto(p.uri, '$base/photos/$id.jpg', maxSize: photoMaxSide);
        ClipInfo info;
        var persisted = true;
        if (looksLikePhoto(p.name, p.uri)) {
          info = await photo();
        } else {
          persisted = await engine.takePersistablePermission(p.uri);
          try {
            info = await engine.probe(p.uri);
          } catch (_) {
            info = await photo(); // a photo without a telling name
            persisted = true;
          }
        }
        final isImage = info.isImage ?? false;
        var uri = isImage ? info.uri : p.uri;
        if (!isImage && !persisted && uri.startsWith('content://')) {
          // Access ends when the app is closed: keep a copy so the project still opens tomorrow.
          final ext = RegExp(r'\.(\w{2,4})$').firstMatch(p.name ?? '')?.group(1)?.toLowerCase() ?? 'mp4';
          try {
            uri = await engine.copyToApp(uri, '$base/media/$id.$ext');
            persisted = true;
          } on PlatformException catch (e) {
            if (e.code == 'NO_SPACE') rethrow; // say so: this video cannot be kept
          }
        }
        final thumbs = await engine
            .thumbnails(uri, outDir: '$base/thumbs/$id', count: 1, maxSize: 360)
            .catchError((_) => <String>[]);
        out.add(
          ClipDraft(
            id: id,
            uri: uri,
            isImage: isImage,
            displayName: info.displayName ?? p.name,
            durationMs: info.durationMs,
            width: info.width,
            height: info.height,
            rotation: info.rotation,
            fps: info.fps,
            hasAudio: info.hasAudio,
            isHdr: info.isHdr,
            recordedAtMs: info.createdAtMs,
            sizeBytes: info.sizeBytes,
            thumbnailPath: thumbs.isEmpty ? null : thumbs.first,
            accessPersisted: persisted,
          ),
        );
      } catch (_) {
        failed.add(p.name ?? 'a file');
      }
    }
    onProgress?.call(accepted.length, accepted.length);
    return ImportResult(clips: out, failed: failed, skippedDuplicates: dupes, overLimit: over);
  }

  /// Deletes a project's files (thumbnails and anything else stored for it).
  Future<void> deleteProjectFiles(String projectId) async {
    final dir = Directory('${(await projectsDir()).path}/$projectId');
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}

final clipImporterProvider = Provider<ClipImporter>(
  (ref) => ClipImporter(engine: ref.watch(mediaEngineProvider), projectsDir: ref.watch(projectsDirProvider)),
);
