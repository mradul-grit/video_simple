"""Mobile audit patch 1. Idempotent exact-match edits (CRLF tolerant)."""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
M = "mobile"


def rd(rel):
    return (ROOT / rel).read_text(encoding="utf-8").replace("\r\n", "\n")


def wr(rel, s):
    (ROOT / rel).write_text(s, encoding="utf-8", newline="\n")
    print("ok", rel)


def sub(rel, old, new, count=1):
    s = rd(rel)
    if new in s:
        print("already", rel)
        return
    if s.count(old) != count:
        raise SystemExit(f"{rel}: {s.count(old)} matches (want {count}) for {old[:90]!r}")
    wr(rel, s.replace(old, new))


def rx(rel, pattern, repl, flags=re.S):
    s = rd(rel)
    n, k = re.subn(pattern, repl, s, count=1, flags=flags)
    if k != 1:
        raise SystemExit(f"{rel}: pattern not found {pattern[:80]!r}")
    if n != s:
        wr(rel, n)
    else:
        print("already", rel)


# ------------------------------------------------------------------ manifest: backups, storage permission
MF = f"{M}/android/app/src/main/AndroidManifest.xml"
sub(
    MF,
    '    <uses-permission android:name="android.permission.RECORD_AUDIO"/>\n',
    '    <uses-permission android:name="android.permission.RECORD_AUDIO"/>\n'
    "    <!-- Android 9 and older need this to save an export to the gallery. -->\n"
    '    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28"/>\n',
)
sub(
    MF,
    '        android:label="StoryForge"\n',
    '        android:label="StoryForge"\n'
    '        android:allowBackup="false"\n'
    '        android:dataExtractionRules="@xml/data_extraction_rules"\n'
    '        android:fullBackupContent="@xml/backup_rules"\n',
)

# ------------------------------------------------------------------ gradle: real release signing
G = f"{M}/android/app/build.gradle.kts"
sub(
    G,
    '    buildTypes {\n        release {\n            // TODO: Add your own signing config for the release build.\n            // Signing with the debug keys for now, so `flutter run --release` works.\n            signingConfig = signingConfigs.getByName("debug")\n        }\n    }\n}',
    '''    signingConfigs {
        // Upload key: android/key.properties (git-ignored) with storeFile, storePassword, keyAlias,
        // keyPassword. CI writes it from secrets. See docs/ENGINEERING.md, "Releasing".
        if (keystoreProps.isNotEmpty()) {
            create("release") {
                storeFile = rootProject.file(keystoreProps.getProperty("storeFile"))
                storePassword = keystoreProps.getProperty("storePassword")
                keyAlias = keystoreProps.getProperty("keyAlias")
                keyPassword = keystoreProps.getProperty("keyPassword")
            }
        }
    }
    buildTypes {
        release {
            // Local test builds without a key fall back to debug signing; the Play bundle task
            // below refuses to build that way.
            signingConfig = if (keystoreProps.isNotEmpty()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
        }
    }
}

gradle.taskGraph.whenReady {
    if (allTasks.any { it.name == "bundleRelease" } && keystoreProps.isEmpty()) {
        throw GradleException("bundleRelease needs android/key.properties (an upload key). A debug-signed bundle cannot be published.")
    }
}''',
)
rx(G, r"(android \{)", 'val keystoreProps = java.util.Properties().apply {\n    val f = rootProject.file("key.properties")\n    if (f.exists()) f.inputStream().use { load(it) }\n}\n\n\\1')

# ------------------------------------------------------------------ providers: token refresh
P = f"{M}/lib/core/providers.dart"
sub(P, "import 'api_client.dart';\n", "import 'api_client.dart';\nimport 'auth_interceptor.dart';\n")
sub(
    P,
    "final apiProvider = Provider<StoryForgeApi>((ref) => DioStoryForgeApi(baseUrl: ref.watch(apiBaseUrlProvider)));",
    """final apiProvider = Provider<StoryForgeApi>(
  (ref) => DioStoryForgeApi(baseUrl: ref.watch(apiBaseUrlProvider))
    ..enableTokenRefresh(({bool force = false}) => ref.read(sessionProvider.notifier).freshToken(force: force)),
);""",
)
sub(
    P,
    "  void _set(String? token) {\n    _token = token;",
    """  /// A token that is valid now. Real accounts refresh it first when needed; [force] is used after
  /// a 401. A refused refresh ends the session (the user signs in again), a network error does not.
  Future<String?> freshToken({bool force = false}) async {
    if (!_cloud) return _token;
    final t = await ref.read(cloudAuthProvider).freshToken(force: force);
    if (t == null) {
      if (force) unawaited(signOut());
      return _token;
    }
    if (t != _token) _set(t);
    return t;
  }

  void _set(String? token) {
    _token = token;""",
)
sub(P, "import 'package:flutter_riverpod/flutter_riverpod.dart';\n", "import 'dart:async';\n\nimport 'package:flutter_riverpod/flutter_riverpod.dart';\n")

# Dio clients: one method to switch the refresh interceptor on
for rel, anchor in (
    (f"{M}/lib/core/api_client.dart", "  final Dio _dio;\n  final String _base;\n"),
    (f"{M}/lib/features/analysis/clip_jobs_api.dart", "  final Dio _dio;\n"),
    (f"{M}/lib/features/dub/dub_api.dart", "  final Dio _dio;\n"),
):
    imp = "import 'package:dio/dio.dart';\n"
    s = rd(rel)
    if "enableTokenRefresh" in s:
        print("already", rel)
        continue
    prefix = "../../core/" if "features" in rel else ""
    s = s.replace(imp, imp + f"\nimport '{prefix}auth_interceptor.dart';\n", 1)
    if s.count(anchor) != 1:
        raise SystemExit(f"{rel}: anchor not found")
    s = s.replace(
        anchor,
        anchor
        + "\n  /// Keeps signed-in calls working across token expiry (see AuthRetryInterceptor).\n"
        + "  void enableTokenRefresh(TokenRefresh refresh) => _dio.interceptors.add(AuthRetryInterceptor(_dio, refresh));\n",
        1,
    )
    wr(rel, s)

sub(
    f"{M}/lib/features/analysis/clip_jobs_api.dart",
    "ClipJobsApi(baseUrl: ref.watch(apiBaseUrlProvider), token: () => ref.read(sessionProvider.notifier).currentToken)",
    "(ClipJobsApi(baseUrl: ref.watch(apiBaseUrlProvider), token: () => ref.read(sessionProvider.notifier).currentToken)\n    ..enableTokenRefresh(({bool force = false}) => ref.read(sessionProvider.notifier).freshToken(force: force)))",
)
sub(
    f"{M}/lib/features/dub/dub_api.dart",
    "DubApi(baseUrl: ref.watch(apiBaseUrlProvider), token: () => ref.read(sessionProvider.notifier).currentToken)",
    "(DubApi(baseUrl: ref.watch(apiBaseUrlProvider), token: () => ref.read(sessionProvider.notifier).currentToken)\n    ..enableTokenRefresh(({bool force = false}) => ref.read(sessionProvider.notifier).freshToken(force: force)))",
)

# fake cloud auth in tests implements the new method
sub(
    f"{M}/test/fakes.dart",
    "  @override\n  Future<String?> restore() async => token;\n",
    "  @override\n  Future<String?> restore() async => token;\n  @override\n  Future<String?> freshToken({bool force = false}) async => token;\n",
)

# ------------------------------------------------------------------ analysis polling: deadline, backoff, stale job ids
A = f"{M}/lib/features/analysis/analysis_runner.dart"
sub(A, "    final store = ref.read(analysisStoreProvider);\n    var misses = 0;\n    while (!_disposed) {", "    final store = ref.read(analysisStoreProvider);\n    var misses = 0;\n    var polls = 0;\n    final started = DateTime.now();\n    while (!_disposed) {\n      if (DateTime.now().difference(started) > const Duration(minutes: 25)) {\n        // The server never finished: stop polling and offer Retry (a new job replaces this one).\n        await store.clearJob(projectId, clipId);\n        _set(\n          clipId,\n          const ClipAnalysisState(\n            phase: ClipPhase.failed,\n            error: 'The server is taking too long. Try again.',\n            retryable: true,\n          ),\n        );\n        return;\n      }")
sub(A, "      await Future<void>.delayed(const Duration(milliseconds: 1500));\n    }\n  }\n}", "      // Poll fast at first, then ease off: a queue of waiting users must not become a request flood.\n      polls++;\n      await Future<void>.delayed(Duration(milliseconds: (1500 + polls * 150).clamp(1500, 6000)));\n    }\n  }\n}")
sub(A, "    try {\n      final existing = await store.jobId(projectId, clip.id);", "    var queued = false;\n    try {\n      final existing = await store.jobId(projectId, clip.id);")
sub(A, "      await api.start(job.id);\n      _set(clip.id, const ClipAnalysisState(phase: ClipPhase.analysing));", "      await api.start(job.id);\n      queued = true;\n      _set(clip.id, const ClipAnalysisState(phase: ClipPhase.analysing));")
sub(A, "    } catch (e) {\n      _set(clip.id, ClipAnalysisState(phase: ClipPhase.failed, error: _describe(e)));\n      return null;\n    }", "    } catch (e) {\n      // A job that never started must not be resumed (and polled for ever) next time.\n      if (!queued) await store.clearJob(projectId, clip.id).catchError((Object _) {});\n      _set(clip.id, ClipAnalysisState(phase: ClipPhase.failed, error: _describe(e)));\n      return null;\n    }")

# ------------------------------------------------------------------ editor ticker: stop when idle, fewer rebuilds
E = f"{M}/lib/features/edit/editor_v2_screen.dart"
sub(E, "    if ((p - _position).abs() > 0.015) setState(() => _position = p);", "    if ((p - _position).abs() > 0.04) setState(() => _position = p); // ~25 updates a second\n    if (!s.playing && !_scrubbing && DateTime.now().difference(_stateAt).inMilliseconds > 400 && _ticker.isActive) {\n      _ticker.stop(); // paused: no frame is requested until playback starts again\n    }")
sub(E, "      _state = s;\n      _stateAt = DateTime.now();\n    });", "      _state = s;\n      _stateAt = DateTime.now();\n      if (s.playing && !_ticker.isActive) _ticker.start();\n    });")
sub(E, "    _state = PreviewState(positionMs: (s * 1000).round(), durationMs: _state.durationMs, playing: _state.playing, ended: false);\n    _stateAt = DateTime.now();\n    setState(() => _position = s);", "    _state = PreviewState(positionMs: (s * 1000).round(), durationMs: _state.durationMs, playing: _state.playing, ended: false);\n    _stateAt = DateTime.now();\n    setState(() => _position = s);\n    if (_state.playing && !_ticker.isActive) _ticker.start();")
sub(E, "      unawaited(_engine.setPlan(json).catchError((Object e) {\n        if (mounted) setState(() => _previewError = '$e');\n      }));", "      unawaited(\n        _engine\n            .setPlan(json)\n            .then((_) {\n              if (mounted && _previewError != null) setState(() => _previewError = null);\n            })\n            .catchError((Object e) {\n              if (mounted) setState(() => _previewError = '$e');\n            }),\n      );")

# ------------------------------------------------------------------ images: bounded decodes, own photos through the native importer
IM = f"{M}/lib/features/edit/images_sheet.dart"
sub(IM, "Image.file(File(lib.files[c.id]!), fit: BoxFit.cover, errorBuilder: _broken)", "Image.file(File(lib.files[c.id]!), fit: BoxFit.cover, cacheWidth: 320, errorBuilder: _broken)")
sub(IM, "Image.network(c.thumbnailUrl, fit: BoxFit.cover, errorBuilder: _broken)", "Image.network(c.thumbnailUrl, fit: BoxFit.cover, cacheWidth: 320, errorBuilder: _broken)")
sub(IM, "Image.file(File(pick!.ownPath!), fit: BoxFit.cover, errorBuilder: _broken)", "Image.file(File(pick!.ownPath!), fit: BoxFit.cover, cacheWidth: 320, errorBuilder: _broken)")

# ------------------------------------------------------------------ dub controller: atomic writes, serialised index, safer finish
D = f"{M}/lib/features/dub/dub_controller.dart"
sub(D, "import 'dub_api.dart';\n", "import '../../core/files.dart';\nimport 'dub_api.dart';\n")
sub(D, "  final _polling = <String>{};\n", "  final _polling = <String>{};\n  final _lock = KeyedLock();\n")
sub(
    D,
    "  Future<void> _saveIndex(Map<String, dynamic> index) async =>\n      File('${(await _dir()).path}/index.json').writeAsString(jsonEncode(index));",
    "  /// Changes one language's entry. Read-modify-write runs one at a time (two dubs finishing\n  /// together must not erase each other) and the file is replaced atomically.\n  Future<void> _update(void Function(Map<String, dynamic> index) change) => _lock.run('index', () async {\n    final index = await _index();\n    change(index);\n    await writeAtomic(File('${(await _dir()).path}/index.json'), jsonEncode(index));\n  });",
)
sub(D, "      await _saveIndex({...await _index(), language: {'job_id': job.id, 'status': 'running'}});", "      await _update((i) => i[language] = {'job_id': job.id, 'status': 'running'});")
sub(D, "      await File('${dir.path}/segments.json').writeAsString(jsonEncode(segs));\n      await _saveIndex({...await _index(), language: {'job_id': job.id, 'status': 'ready', 'is_demo': job.isDemo}});", "      await writeAtomic(File('${dir.path}/segments.json'), jsonEncode(segs));\n      await _update((i) => i[language] = {'job_id': job.id, 'status': 'ready', 'is_demo': job.isDemo});")
sub(D, "    } on ApiException catch (e) {\n      await _fail(language, job.id, e.message, retryable: true);\n    }\n  }", "    } on ApiException catch (e) {\n      await _fail(language, job.id, e.message, retryable: true);\n    } on Object {\n      // Disk full or a damaged file: say so instead of staying at \"Downloading\".\n      await _fail(language, job.id, 'The dub could not be saved on this phone. Free some space and try again.', retryable: true);\n    }\n  }")
sub(D, "    await _saveIndex({...await _index(), language: {'job_id': jobId, 'status': 'failed', 'error': error,\n        'retryable': retryable}});  // fmt: skip", "    await _update((i) => i[language] = {'job_id': jobId, 'status': 'failed', 'error': error, 'retryable': retryable});")
sub(D, "    final dir = await _dir(language);\n    if (dir.existsSync()) dir.deleteSync(recursive: true);\n    await _saveIndex({...await _index()}..remove(language));", "    await deleteTree(await _dir(language));\n    await _update((i) => i.remove(language));")
# polling: deadline and backoff
sub(D, "    try {\n      var failures = 0;\n      while (ref.mounted) {", "    try {\n      var failures = 0;\n      var polls = 0;\n      final started = DateTime.now();\n      while (ref.mounted) {\n        if (DateTime.now().difference(started) > const Duration(minutes: 90)) {\n          await _fail(language, jobId, 'Dubbing is taking too long. Try again.', retryable: true);\n          return;\n        }")
sub(D, "          await Future<void>.delayed(const Duration(seconds: 3));\n          continue;\n        }\n        if (job.status != 'completed') {", "          polls++;\n          await Future<void>.delayed(Duration(seconds: (3 + polls ~/ 10).clamp(3, 10)));\n          continue;\n        }\n        if (job.status != 'completed') {")

# ------------------------------------------------------------------ image library: atomic index, own photo via engine, auth retry
IL = f"{M}/lib/features/edit/image_library.dart"
sub(IL, "import '../../core/config.dart';\n", "import '../../core/auth_interceptor.dart';\nimport '../../core/config.dart';\nimport '../../core/files.dart';\n")
sub(IL, "    await _index(d).writeAsString(jsonEncode(j));", "    await writeAtomic(_index(d), jsonEncode(j));")
sub(IL, "  return (query) async {\n    final base = ref.read(apiBaseUrlProvider);", "  dio.interceptors.add(\n    AuthRetryInterceptor(dio, ({bool force = false}) => ref.read(sessionProvider.notifier).freshToken(force: force)),\n  );\n  return (query) async {\n    final base = ref.read(apiBaseUrlProvider);")
rx(
    IL,
    r"  /// Copies a gallery photo into the project; returns its path, or null when cancelled\.\n  Future<String\?> importOwnPhoto\(\) async \{.*?\n  \}\n",
    """  /// Brings a gallery photo into the project: upright and at most 2,560 px on its long side (the
  /// native importer), so a 50-megapixel original never reaches the editor. Null when cancelled.
  Future<String?> importOwnPhoto() async {
    final picked = await ref.read(photoPickerProvider)();
    if (picked == null) return null;
    final d = await _images();
    final out = '${d.path}/own_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final info = await ref.read(mediaEngineProvider).importPhoto(picked, out, maxSize: 2560);
    return info.uri;
  }
""",
)
sub(IL, "import '../projects/clip_importer.dart';\n", "import '../projects/clip_importer.dart';\n")

# ------------------------------------------------------------------ preview overlay: aspect from the file once, bounded decode
sub(f"{M}/lib/features/edit/image_overlay_preview.dart", "Image.file(File(img.path), fit: BoxFit.fill, cacheWidth: (cw * dpr).round(), gaplessPlayback: true)", "Image.file(File(img.path), fit: BoxFit.fill, cacheWidth: (cw * dpr).round().clamp(64, 1600), gaplessPlayback: true)")

# ------------------------------------------------------------------ project delete also removes the editor snapshot
sub(f"{M}/lib/core/db/local_projects.dart", "    await (db.delete(db.editDocs)..where((d) => d.projectId.equals(projectId))).go();", "    await (db.delete(db.editDocs)..where((d) => d.projectId.equals(projectId) | d.projectId.equals('v2:$projectId'))).go();")

# ------------------------------------------------------------------ release configuration traps
SI = f"{M}/lib/features/auth/sign_in_screen.dart"
sub(SI, "        TextButton(onPressed: onChange, child: const Text('Change server')),", "        if (kDebugMode) TextButton(onPressed: onChange, child: const Text('Change server')),")
sub(SI, "import 'package:flutter/material.dart';\n", "import 'package:flutter/foundation.dart';\nimport 'package:flutter/material.dart';\n")
