import 'dart:io';
import 'dart:ui' as ui;

import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:media_engine/media_engine.dart';
import 'user_media.dart';

/// One file chosen on the phone.
typedef PickedMedia = ({String uri, String name});

const _videoExt = {'mp4', 'mov', 'm4v', 'mkv', 'webm', '3gp'};
const _imageExt = {'jpg', 'jpeg', 'png', 'webp', 'heic', 'heif'};

MediaKind? kindOfName(String nameOrPath) {
  final e = nameOrPath.split('?').first.split('.').last.toLowerCase();
  if (e == 'gif') return MediaKind.gif;
  if (_videoExt.contains(e)) return MediaKind.video;
  if (_imageExt.contains(e)) return MediaKind.image;
  return null;
}

/// Opens the system picker for one video, photo or GIF. Replaced in tests.
final mediaPickerProvider = Provider<Future<PickedMedia?> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [..._videoExt, ..._imageExt, 'gif'],
      androidOptions: const FilePickerAndroidOptions(
        safOptions: AndroidSAFOptions(grant: AndroidSAFGrant.lifetime, copyToCache: false),
      ),
    );
    final f = files.firstOrNull;
    return f == null ? null : (uri: f.path ?? f.uri.toString(), name: f.name);
  },
);

/// What was brought in: a file inside the project (or a video the phone lets us keep reading) and
/// the facts the editor needs.
class ImportedMedia {
  const ImportedMedia({
    required this.kind,
    required this.path,
    required this.width,
    required this.height,
    required this.title,
    this.hasAudio = false,
    this.durationS = 0,
  });

  final MediaKind kind;
  final String path;
  final int width;
  final int height;
  final String title;
  final bool hasAudio;
  final double durationS;
}

/// Photos become right-sized upright JPEGs, GIFs are copied, videos are kept where they are when
/// the phone lets the app keep reading them and copied into the project otherwise.
/// Throws a [MediaImportError] with a message for the user.
Future<ImportedMedia> importDeviceMedia(MediaEngine engine, String overlaysDir, PickedMedia p) async {
  final kind = kindOfName(p.name) ?? kindOfName(p.uri);
  if (kind == null) throw const MediaImportError('That file type is not supported. Choose a video, photo or GIF.');
  final base = overlaysDir;
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final title = p.name;
  try {
    switch (kind) {
      case MediaKind.image:
        final info = await engine.importPhoto(p.uri, '$base/$stamp.jpg', maxSize: 2560);
        return ImportedMedia(kind: kind, path: info.uri, width: info.width, height: info.height, title: title);
      case MediaKind.gif:
        final path = await engine.copyToApp(p.uri, '$base/$stamp.gif');
        if (await File(path).length() > 40 * 1024 * 1024) {
          await File(path).delete();
          throw const MediaImportError('That GIF is too large (over 40 MB).');
        }
        final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
        final frame = (await codec.getNextFrame()).image;
        final size = (frame.width, frame.height);
        frame.dispose();
        codec.dispose();
        return ImportedMedia(kind: kind, path: path, width: size.$1, height: size.$2, title: title);
      case MediaKind.video:
        final info = await engine.probe(p.uri);
        if (info.durationMs <= 0 || info.width <= 0) throw const MediaImportError('This video can\'t be read.');
        var path = p.uri;
        final persisted = await engine.takePersistablePermission(p.uri);
        if (!persisted && p.uri.startsWith('content://')) {
          final ext = p.name.contains('.') ? p.name.split('.').last.toLowerCase() : 'mp4';
          path = await engine.copyToApp(p.uri, '$base/$stamp.$ext');
        }
        final turned = info.rotation % 180 == 90;
        return ImportedMedia(
          kind: kind,
          path: path,
          width: turned ? info.height : info.width,
          height: turned ? info.width : info.height,
          title: title,
          hasAudio: info.hasAudio,
          durationS: info.durationMs / 1000,
        );
    }
  } on MediaImportError {
    rethrow;
  } on Object catch (e) {
    final text = '$e';
    if (text.contains('NO_SPACE')) {
      throw const MediaImportError('Not enough free space on this phone to add this file.');
    }
    throw MediaImportError('That file could not be added. ${text.length > 80 ? '' : text}'.trim());
  }
}

class MediaImportError implements Exception {
  const MediaImportError(this.message);
  final String message;
  @override
  String toString() => message;
}
