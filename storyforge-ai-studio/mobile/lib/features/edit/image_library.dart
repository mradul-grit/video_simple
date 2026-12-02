import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/auth_interceptor.dart';
import '../../core/config.dart';
import '../../core/files.dart';
import '../../core/providers.dart';
import '../projects/clip_importer.dart';
import 'edit_settings.dart';
import 'suggestions.dart';

/// A free picture (CC0 or public domain, no credit needed) found for an image moment.
@immutable
class ImageCandidate {
  const ImageCandidate({
    required this.id,
    required this.url,
    required this.thumbnailUrl,
    required this.width,
    required this.height,
    this.title = '',
    this.creator,
    this.source,
  });

  factory ImageCandidate.fromJson(Map<String, dynamic> j) => ImageCandidate(
    id: j['id'] as String,
    url: j['url'] as String,
    thumbnailUrl: j['thumbnail_url'] as String? ?? j['url'] as String,
    width: (j['width'] as num).toInt(),
    height: (j['height'] as num).toInt(),
    title: j['title'] as String? ?? '',
    creator: j['creator'] as String?,
    source: j['source'] as String?,
  );

  final String id;
  final String url;
  final String thumbnailUrl;
  final int width;
  final int height;
  final String title;
  final String? creator;
  final String? source;

  Map<String, dynamic> toJson() => {
    'id': id,
    'url': url,
    'thumbnail_url': thumbnailUrl,
    'width': width,
    'height': height,
    'title': title,
    'creator': creator,
    'source': source,
  };
}

/// Candidates for one moment.
@immutable
class MomentImages {
  const MomentImages({this.candidates = const [], this.loading = false, this.error});

  final List<ImageCandidate> candidates;
  final bool loading;
  final String? error;
}

@immutable
class ImageLibraryState {
  const ImageLibraryState({this.moments = const {}, this.files = const {}, this.downloading = const {}});

  final Map<String, MomentImages> moments;

  /// Downloaded pictures: candidate id -> local file.
  final Map<String, String> files;
  final Set<String> downloading;

  ImageLibraryState copyWith({
    Map<String, MomentImages>? moments,
    Map<String, String>? files,
    Set<String>? downloading,
  }) => ImageLibraryState(
    moments: moments ?? this.moments,
    files: files ?? this.files,
    downloading: downloading ?? this.downloading,
  );

  /// The candidate [pick] refers to, or the first one found.
  ImageCandidate? candidateFor(String momentId, ImagePick? pick) {
    final list = moments[momentId]?.candidates ?? const [];
    if (list.isEmpty) return null;
    return list.where((c) => c.id == pick?.candidateId).firstOrNull ?? list.first;
  }

  /// The local file to show for a moment, or null while it is not on the phone yet.
  String? fileFor(String momentId, ImagePick? pick) {
    if (pick?.ownPath != null) return pick!.ownPath;
    final c = candidateFor(momentId, pick);
    return c == null ? null : files[c.id];
  }
}

/// Searches the StoryForge server for free pictures (Openverse, CC0/public domain).
typedef ImageSearch = Future<List<ImageCandidate>> Function(String query);

/// Saves [url] to [path].
typedef ImageDownload = Future<void> Function(String url, String path);

/// Picks a photo from the gallery; returns its path or null when cancelled.
typedef PhotoPicker = Future<String?> Function();

final _imageSearchRunner = Provider<Future<List<ImageCandidate>> Function(String, int)>((ref) {
  final dio = Dio(
    BaseOptions(connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 20)),
  );
  dio.interceptors.add(
    AuthRetryInterceptor(dio, ({bool force = false}) => ref.read(sessionProvider.notifier).freshToken(force: force)),
  );
  return (query, limit) async {
    final base = ref.read(apiBaseUrlProvider);
    final token = ref.read(sessionProvider.notifier).currentToken;
    try {
      final r = await dio.get(
        '$base${AppConfig.apiPrefix}/images/search',
        queryParameters: {'q': query, 'limit': limit},
        options: Options(headers: {if (token != null) 'Authorization': 'Bearer $token'}),
      );
      return [for (final i in ((r.data as Map)['items'] as List)) ImageCandidate.fromJson((i as Map).cast())];
    } on DioException catch (e) {
      final detail = (e.response?.data is Map) ? (e.response!.data as Map)['detail'] : null;
      if (e.response == null) throw ApiException("Can't reach the StoryForge server.", isConnection: true);
      throw ApiException(detail?.toString() ?? 'Image search failed (${e.response?.statusCode}).');
    }
  };
});

/// Three pictures for an AI image moment.
final imageSearchProvider = Provider<ImageSearch>((ref) {
  final run = ref.watch(_imageSearchRunner);
  return (query) => run(query, 3);
});

/// A grid of pictures to browse when the user adds one by hand.
final imageBrowseProvider = Provider<ImageSearch>((ref) {
  final run = ref.watch(_imageSearchRunner);
  return (query) => run(query, 24);
});

final imageDownloadProvider = Provider<ImageDownload>((ref) {
  // Pictures come straight from where they are hosted (Flickr, Wikimedia, ...), not via our server.
  final dio = Dio(
    BaseOptions(connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 30)),
  );
  return (url, path) async {
    final tmp = '$path.part';
    final cancel = CancelToken();
    try {
      await dio.download(
        url,
        tmp,
        cancelToken: cancel,
        options: Options(headers: {'User-Agent': 'StoryForge/0.1'}),
        onReceiveProgress: (got, _) {
          if (got > _maxDownloadBytes) cancel.cancel('Picture is too large');
        },
      );
      await File(tmp).rename(path);
    } finally {
      final part = File(tmp);
      if (part.existsSync()) part.deleteSync();
    }
  };
});

const _maxDownloadBytes = 15 * 1024 * 1024;

final photoPickerProvider = Provider<PhotoPicker>(
  (ref) => () async => (await FilePicker.pickFile(type: FileType.image))?.path,
);

/// Pictures for a project's image moments: search results are kept with the project, so they
/// survive restarts and work offline once downloaded. Files live in `<project>/images/`.
class ImageLibraryController extends Notifier<ImageLibraryState> {
  ImageLibraryController(this.projectId);

  final String projectId;
  Directory? _dir;
  final Set<String> _failedDownloads = {};
  Future<void>? _loading;

  @override
  ImageLibraryState build() {
    unawaited(_ensureLoaded());
    return const ImageLibraryState();
  }

  Future<Directory> _images() async =>
      _dir ??= Directory('${(await ref.read(projectsDirProvider)()).path}/$projectId/images')
        ..createSync(recursive: true);

  File _index(Directory d) => File('${d.path}/candidates.json');

  Future<void> _ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    final d = await _images();
    final moments = <String, MomentImages>{};
    final files = <String, String>{};
    try {
      final f = _index(d);
      if (f.existsSync()) {
        final j = (jsonDecode(await f.readAsString()) as Map).cast<String, dynamic>();
        for (final e in j.entries) {
          moments[e.key] = MomentImages(
            candidates: [for (final c in e.value as List) ImageCandidate.fromJson((c as Map).cast())],
          );
        }
      }
    } on Object {
      // A damaged index: search again.
    }
    for (final f in d.listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (name.startsWith('ov_') && !name.endsWith('.part')) files[name.substring(3).split('.').first] = f.path;
    }
    if (!ref.mounted) return;
    state = state.copyWith(moments: {...moments, ...state.moments}, files: {...files, ...state.files});
  }

  Future<void> _saveIndex() async {
    final d = await _images();
    final j = {
      for (final e in state.moments.entries)
        if (e.value.candidates.isNotEmpty) e.key: [for (final c in e.value.candidates) c.toJson()],
    };
    await writeAtomic(_index(d), jsonEncode(j));
  }

  /// Searches for every moment that has no candidates yet. Safe to call often.
  Future<void> ensureCandidates(Iterable<EditItem> moments, {bool retry = false}) async {
    await _ensureLoaded();
    final todo = [
      for (final m in moments)
        if (state.moments[m.id] case final have
            when have == null || (!have.loading && have.candidates.isEmpty && (retry || have.error == null)))
          m,
    ];
    if (todo.isEmpty) return;
    _setMoments({for (final m in todo) m.id: const MomentImages(loading: true)});
    final search = ref.read(imageSearchProvider);
    await Future.wait(
      todo.map((m) async {
        MomentImages result;
        try {
          final found = await search(m.payload['query'] as String? ?? m.label);
          result =
              found.isEmpty
                  ? const MomentImages(error: 'No free pictures found for this moment. Use your own photo.')
                  : MomentImages(candidates: found);
        } on Object catch (e) {
          result = MomentImages(error: e is ApiException ? e.message : 'Image search failed.');
        }
        if (ref.mounted) _setMoments({m.id: result});
      }),
    );
    if (ref.mounted) await _saveIndex();
  }

  void _setMoments(Map<String, MomentImages> changes) =>
      state = state.copyWith(moments: {...state.moments, ...changes});

  /// Downloads [c] unless it is on the phone, on its way, or failed before (unless [retry]).
  Future<void> download(ImageCandidate c, {bool retry = false}) async {
    if (state.files.containsKey(c.id) || state.downloading.contains(c.id)) return;
    if (_failedDownloads.contains(c.id) && !retry) return;
    _failedDownloads.remove(c.id);
    state = state.copyWith(downloading: {...state.downloading, c.id});
    final d = await _images();
    final ext =
        RegExp(r'\.(jpe?g|png|webp)$', caseSensitive: false).firstMatch(Uri.parse(c.url).path)?.group(1) ?? 'jpg';
    final path = '${d.path}/ov_${c.id}.${ext.toLowerCase()}';
    final get = ref.read(imageDownloadProvider);
    String? saved;
    for (final url in {c.url, c.thumbnailUrl}) {
      try {
        await get(url, path);
        saved = path;
        break;
      } on Object {
        // Try the smaller copy Openverse keeps before giving up.
      }
    }
    if (!ref.mounted) return;
    if (saved == null) _failedDownloads.add(c.id);
    state = state.copyWith(
      files: saved == null ? null : {...state.files, c.id: saved},
      downloading: {...state.downloading}..remove(c.id),
    );
  }

  bool downloadFailed(String candidateId) => _failedDownloads.contains(candidateId);

  /// Brings a gallery photo into the project: upright and at most 2,560 px on its long side (the
  /// native importer), so a 50-megapixel original never reaches the editor. Null when cancelled.
  Future<String?> importOwnPhoto() async {
    final picked = await ref.read(photoPickerProvider)();
    if (picked == null) return null;
    final d = await _images();
    final out = '${d.path}/own_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final info = await ref.read(mediaEngineProvider).importPhoto(picked, out, maxSize: 2560);
    return info.uri;
  }
}

final imageLibraryProvider = NotifierProvider.autoDispose.family<ImageLibraryController, ImageLibraryState, String>(
  ImageLibraryController.new,
);
