"""Mobile audit patch 4: native copy/space, picker, importer, export safety, preview surface,
atomic audio extraction, crash handlers, release checks, slider coalescing, CI pin."""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
M = "mobile"
K = f"{M}/packages/media_engine/android/src/main/kotlin/dev/storyforge/media_engine"


def rd(rel):
    return (ROOT / rel).read_text(encoding="utf-8").replace("\r\n", "\n")


def wr(rel, s):
    (ROOT / rel).write_text(s, encoding="utf-8", newline="\n")
    print("ok", rel)


def sub(rel, old, new):
    s = rd(rel)
    if new in s:
        print("already", rel)
        return
    if s.count(old) != 1:
        raise SystemExit(f"{rel}: {s.count(old)} matches for {old[:90]!r}")
    wr(rel, s.replace(old, new))


def rx(rel, pattern, repl):
    s = rd(rel)
    if repl and repl in s:
        print("already", rel)
        return
    n, k = re.subn(pattern, lambda m: repl, s, count=1, flags=re.S)
    if k != 1:
        print("skip (pattern gone)", rel)
        return
    if n == s:
        print("already", rel)
    else:
        wr(rel, n)


# ---- pigeon interface
PG = f"{M}/packages/media_engine/pigeon/messages.dart"
sub(
    PG,
    "  /// Cancels a running task. No-op if it already finished.",
    "  /// Free bytes on the volume that holds [path].\n  int freeBytes(String path);\n\n"
    "  /// Copies the video or file behind a content:// URI into app storage at [outPath] (for picks\n"
    "  /// whose access ends with the picker). Fails with NO_SPACE when the phone has no room.\n"
    "  @async\n  String copyToApp(String uri, String outPath);\n\n"
    "  /// Cancels a running task. No-op if it already finished.",
)
MEL = f"{M}/packages/media_engine/lib/media_engine.dart"
sub(
    MEL,
    "  /// Copies a gallery photo to [outPath]",
    "  Future<int> freeBytes(String path) => _api.freeBytes(path);\n\n"
    "  Future<String> copyToApp(String uri, String outPath) => _api.copyToApp(uri, outPath);\n\n"
    "  /// Copies a gallery photo to [outPath]",
)
sub(
    f"{K}/MediaEnginePlugin.kt",
    "    override suspend fun importPhoto(",
    "    override fun freeBytes(path: String): Long = FileCopy.freeBytes(path)\n\n"
    "    override suspend fun copyToApp(uri: String, outPath: String): String =\n"
    "        FileCopy.run(context, Uris.parse(uri), outPath)\n\n"
    "    override suspend fun importPhoto(",
)

# ---- preview: release the surface when Android takes it away; clear stale error handled in Dart
sub(
    f"{K}/PreviewController.kt",
    "            override fun onSurfaceAvailable() = attach()\n",
    "            override fun onSurfaceAvailable() = attach()\n\n"
    "            // Android trims the surface when the app is in the background and memory is short:\n"
    "            // stop drawing into it, or the player keeps a dead surface (black preview on return).\n"
    "            override fun onSurfaceCleanup() {\n"
    "                player?.clearVideoSurface()\n"
    "            }\n",
)

# ---- audio extraction: never leave a half-written file that later retries would upload
AE = f"{K}/AudioExtractor.kt"
sub(
    AE,
    "        val out = File(outPath)\n        out.parentFile?.mkdirs()\n        out.delete()\n",
    "        val final = File(outPath)\n        final.parentFile?.mkdirs()\n        final.delete()\n"
    "        // Written next to the target and renamed only when whole: a killed app leaves no truncated file.\n"
    "        val out = File(\"$outPath.part\")\n        out.delete()\n",
)
sub(
    AE,
    "                    onProgress(1.0)\n                    if (cont.isActive) cont.resume(out.absolutePath)",
    "                    onProgress(1.0)\n                    if (!out.renameTo(final)) {\n                        out.delete()\n"
    "                        if (cont.isActive) {\n                            cont.resumeWithException(FlutterError(\"AUDIO_EXTRACT_FAILED\", \"Couldn't save the audio.\", null))\n                        }\n"
    "                    } else if (cont.isActive) {\n                        cont.resume(final.absolutePath)\n                    }",
)

# ---- importer: open-document picker (persistable access) and a copy when access is still temporary
CI = f"{M}/lib/features/projects/clip_importer.dart"
sub(
    CI,
    "      type: FileType.media,\n",
    "      // The document picker (not the gallery shortcut) so access can be kept across restarts.\n"
    "      type: FileType.custom,\n"
    "      allowedExtensions: const ['mp4', 'mov', 'm4v', 'mkv', 'webm', '3gp', 'jpg', 'jpeg', 'png', 'webp', 'heic', 'heif'],\n",
)
rx(
    CI,
    r"        final isImage = info\.isImage \?\? false;\n        // A photo's copy is what the project uses; the gallery original is not needed again\.\n        final uri = isImage \? info\.uri : p\.uri;",
    "        final isImage = info.isImage ?? false;\n"
    "        var uri = isImage ? info.uri : p.uri;\n"
    "        if (!isImage && !persisted && uri.startsWith('content://')) {\n"
    "          // Access ends when the app is closed: keep a copy so the project still opens tomorrow.\n"
    "          final ext = RegExp(r'\\.(\\w{2,4})$').firstMatch(p.name ?? '')?.group(1)?.toLowerCase() ?? 'mp4';\n"
    "          try {\n"
    "            uri = await engine.copyToApp(uri, '$base/media/$id.$ext');\n"
    "            persisted = true;\n"
    "          } on PlatformException catch (e) {\n"
    "            if (e.code == 'NO_SPACE') rethrow; // say so: this video cannot be kept\n"
    "          }\n"
    "        }",
)
sub(CI, "import 'package:android_file_picker/android_file_picker.dart';\n", "import 'package:android_file_picker/android_file_picker.dart';\nimport 'package:flutter/services.dart' show PlatformException;\n")

# ---- export: repos read up front, one export at a time, enough room first
EF = f"{M}/lib/features/edit/export_flow.dart"
sub(
    EF,
    "Future<ExportRow?> runExport(BuildContext context, WidgetRef ref, {required String projectId, required RenderPlan plan}) async {\n  final engine = ref.read(mediaEngineProvider);\n",
    "var _exportRunning = false;\n\n"
    "/// Why an export could not start; the message is shown to the user.\n"
    "class ExportRefused implements Exception {\n  const ExportRefused(this.message);\n  final String message;\n  @override\n  String toString() => message;\n}\n\n"
    "Future<ExportRow?> runExport(BuildContext context, WidgetRef ref, {required String projectId, required RenderPlan plan}) async {\n"
    "  if (_exportRunning) {\n"
    "    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('An export is already running. Wait for it to finish.')));\n"
    "    return null;\n"
    "  }\n"
    "  _exportRunning = true;\n"
    "  // Everything the finished export needs is read now: the editor may be closed by then, and a\n"
    "  // WidgetRef from a closed screen cannot be used.\n"
    "  final engine = ref.read(mediaEngineProvider);\n"
    "  final exportsRepo = ref.read(localExportsRepoProvider);\n"
    "  final title = (await ref.read(localProjectsRepoProvider).project(projectId))?.title ?? 'Video';\n",
)
sub(
    EF,
    "      await engine.pause();\n      final base = await getApplicationSupportDirectory();\n",
    "      await engine.pause();\n      await engine.disposePreview(); // frees its decoders for the export's own\n"
    "      final base = await getApplicationSupportDirectory();\n"
    "      // 12 Mbit/s video + audio, about 1.6 MB per output second; the gallery copy needs the same again.\n"
    "      final need = (plan.durationS * 1.6e6).round();\n"
    "      final free = await engine.freeBytes(base.path);\n"
    "      if (free < need * 2 + 100 * 1024 * 1024) {\n"
    "        final mb = ((need * 2 + 100 * 1024 * 1024) / 1e6).ceil();\n"
    "        throw ExportRefused('Not enough free space. This video needs about $mb MB; free some space and try again.');\n"
    "      }\n",
)
rx(EF, r"      final project = await ref\.read\(localProjectsRepoProvider\)\.project\(projectId\);\n", "")
sub(EF, "        await ref\n            .read(localExportsRepoProvider)\n            .add(", "        await exportsRepo\n            .add(")
sub(EF, "              title: project?.title ?? 'Video',", "              title: title,")
sub(EF, "    } catch (e) {\n      error = e;\n      result.complete(null);\n    }\n  }\n\n  unawaited(work());", "    } catch (e) {\n      error = e;\n      result.complete(null);\n    } finally {\n      _exportRunning = false;\n    }\n  }\n\n  unawaited(work());")

# ---- global error handlers, release-config guard
MAIN = f"{M}/lib/main.dart"
sub(
    MAIN,
    "Future<void> main() async {\n  WidgetsFlutterBinding.ensureInitialized();\n",
    "Future<void> main() async {\n  CrashReporter.instance.guard(() => unawaited(_start()));\n}\n\nFuture<void> _start() async {\n  WidgetsFlutterBinding.ensureInitialized();\n  CrashReporter.instance.install();\n"
    "  if (kReleaseMode && AppConfig.apiBaseUrl.contains('10.0.2.2')) {\n"
    "    // A release build without --dart-define=SF_API_BASE_URL can never connect (plain HTTP is blocked).\n"
    "    runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('This build has no server address. Rebuild with SF_API_BASE_URL.')))));\n"
    "    return;\n  }\n",
)
sub(MAIN, "import 'package:flutter/material.dart';\n", "import 'dart:async';\n\nimport 'package:flutter/foundation.dart';\nimport 'package:flutter/material.dart';\n")
sub(MAIN, "import 'core/providers.dart';\n", "import 'core/config.dart';\nimport 'core/crash_reporter.dart';\nimport 'core/providers.dart';\n")

# ---- slider drags are one undo step, not dozens
EC = f"{M}/lib/features/edit/edit_controller.dart"
sub(
    EC,
    "  void update(EditSettings Function(EditSettings s) change) {\n    _history.push(change(_history.current));",
    "  String? _lastKey;\n  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);\n\n"
    "  /// Applies a change. Changes with the same [coalesce] key within a second (a slider being\n"
    "  /// dragged) replace each other instead of filling the undo history.\n"
    "  void update(EditSettings Function(EditSettings s) change, {String? coalesce}) {\n"
    "    final next = change(_history.current);\n"
    "    final now = DateTime.now();\n"
    "    if (coalesce != null && coalesce == _lastKey && now.difference(_lastAt).inMilliseconds < 1000) {\n"
    "      _history.replaceCurrent(next);\n"
    "    } else {\n"
    "      _history.push(next);\n"
    "    }\n"
    "    _lastKey = coalesce;\n    _lastAt = now;",
)
sub(
    f"{M}/lib/features/edit/edit_settings.dart",
    "  void push(EditSettings s) {",
    "  /// Overwrites the newest entry (a continuing slider drag).\n  void replaceCurrent(EditSettings s) {\n    if (_index == 0) return push(s);\n    _items[_index] = s;\n  }\n\n  void push(EditSettings s) {",
)
SH = f"{M}/lib/features/edit/sheets.dart"
for old, new in (
    ("onChanged: (v) => ctl.update((s) => s.copyWith(subtitleScale: v)),", "onChanged: (v) => ctl.update((s) => s.copyWith(subtitleScale: v), coalesce: 'subtitleScale'),"),
    ("onChanged: (v) => ctl.update((s) => s.copyWith(lightStrength: v)),", "onChanged: (v) => ctl.update((s) => s.copyWith(lightStrength: v), coalesce: 'lightStrength'),"),
    ("onChanged: (v) => ctl.update((s) => s.copyWith(musicVolume: v)),", "onChanged: (v) => ctl.update((s) => s.copyWith(musicVolume: v), coalesce: 'musicVolume'),"),
):
    sub(SH, old, new)

# ---- CI uses the Flutter this project needs
WF = ".github/workflows/storyforge-ci.yml"
if (ROOT.parent / WF).exists():
    p = ROOT.parent / WF
    s = p.read_text(encoding="utf-8")
    n = re.sub(r"flutter-version:\s*['\"]?3\.29\.2['\"]?", "flutter-version: '3.50.1'", s)
    if n != s:
        p.write_text(n, encoding="utf-8", newline="\n")
        print("ok", WF)
