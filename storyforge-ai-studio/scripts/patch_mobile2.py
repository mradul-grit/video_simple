"""Mobile audit patch 2 (the part of patch 1 after the reformatted dub controller)."""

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


D = f"{M}/lib/features/dub/dub_controller.dart"
rx(D, r"await _saveIndex\(\{\s*\.\.\.await _index\(\),\s*language: \{'job_id': job\.id, 'status': 'running'\},\s*\}\);", "await _update((i) => i[language] = {'job_id': job.id, 'status': 'running'});")
rx(D, r"await File\('\$\{dir\.path\}/segments\.json'\)\.writeAsString\(jsonEncode\(segs\)\);\s*await _saveIndex\(\{\s*\.\.\.await _index\(\),\s*language: \{'job_id': job\.id, 'status': 'ready', 'is_demo': job\.isDemo\},\s*\}\);", "await writeAtomic(File('${dir.path}/segments.json'), jsonEncode(segs));\n      await _update((i) => i[language] = {'job_id': job.id, 'status': 'ready', 'is_demo': job.isDemo});")
rx(D, r"await _saveIndex\(\{\s*\.\.\.await _index\(\),\s*language: \{'job_id': jobId, 'status': 'failed', 'error': error, 'retryable': retryable\},\s*\}\);\s*// fmt: skip", "await _update((i) => i[language] = {'job_id': jobId, 'status': 'failed', 'error': error, 'retryable': retryable});")
rx(D, r"if \(dir\.existsSync\(\)\) dir\.deleteSync\(recursive: true\);\s*await _saveIndex\(\{\.\.\.await _index\(\)\}\.\.remove\(language\)\);", "await deleteTree(dir);\n    await _update((i) => i.remove(language));")
rx(D, r"(    } on ApiException catch \(e\) \{\n      await _fail\(language, job\.id, e\.message, retryable: true\);\n    \})\n  \}", r"\1 on Object {\n      // Disk full or a damaged file: say so instead of staying at \"Downloading\".\n      await _fail(language, job.id, 'The dub could not be saved on this phone. Free some space and try again.', retryable: true);\n    }\n  }")
sub(D, "      var failures = 0;\n      while (ref.mounted) {", "      var failures = 0;\n      var polls = 0;\n      final started = DateTime.now();\n      while (ref.mounted) {\n        if (DateTime.now().difference(started) > const Duration(minutes: 90)) {\n          await _fail(language, jobId, 'Dubbing is taking too long. Try again.', retryable: true);\n          return;\n        }")
sub(D, "          await Future<void>.delayed(const Duration(seconds: 3));\n          continue;\n        }\n        if (job.status != 'completed') {", "          polls++;\n          await Future<void>.delayed(Duration(seconds: (3 + polls ~/ 10).clamp(3, 10)));\n          continue;\n        }\n        if (job.status != 'completed') {")

IL = f"{M}/lib/features/edit/image_library.dart"
sub(IL, "import '../../core/config.dart';\n", "import '../../core/auth_interceptor.dart';\nimport '../../core/config.dart';\nimport '../../core/files.dart';\n")
rx(IL, r"await _index\(d\)\.writeAsString\(jsonEncode\(j\)\);", "await writeAtomic(_index(d), jsonEncode(j));")
rx(IL, r"(  return \(query\) async \{\n    final base = ref\.read\(apiBaseUrlProvider\);)", "  dio.interceptors.add(\n    AuthRetryInterceptor(dio, ({bool force = false}) => ref.read(sessionProvider.notifier).freshToken(force: force)),\n  );\n\\1")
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


SI = f"{M}/lib/features/auth/sign_in_screen.dart"
sub(SI, "        TextButton(onPressed: onChange, child: const Text('Change server')),", "        if (kDebugMode) TextButton(onPressed: onChange, child: const Text('Change server')),")
sub(SI, "import 'package:flutter/material.dart';\n", "import 'package:flutter/foundation.dart';\nimport 'package:flutter/material.dart';\n")
