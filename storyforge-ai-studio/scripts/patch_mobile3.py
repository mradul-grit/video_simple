"""Mobile audit patch 3: the last edits of patch 2, plus small cleanups."""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
M = "mobile"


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
    n, k = re.subn(pattern, repl, s, count=1, flags=re.S)
    if k != 1:
        raise SystemExit(f"{rel}: pattern not found {pattern[:80]!r}")
    wr(rel, n)


sub(f"{M}/lib/core/providers.dart", "import 'auth_interceptor.dart';\n", "")

LP = f"{M}/lib/core/db/local_projects.dart"
s = rd(LP)
if "v2:$projectId" not in s:
    rx(LP, r"await \(db\.delete\(db\.editDocs\)\.\.where\(\(d\) => d\.projectId\.equals\(projectId\)\)\)\.go\(\);", "await (db.delete(db.editDocs)\n          ..where((d) => d.projectId.equals(projectId) | d.projectId.equals('v2:$projectId')))\n        .go();")

SI = f"{M}/lib/features/auth/sign_in_screen.dart"
sub(SI, "        TextButton(onPressed: onChange, child: const Text('Change server')),", "        if (kDebugMode) TextButton(onPressed: onChange, child: const Text('Change server')),")
sub(SI, "import 'package:flutter/material.dart';\n", "import 'package:flutter/foundation.dart';\nimport 'package:flutter/material.dart';\n")
