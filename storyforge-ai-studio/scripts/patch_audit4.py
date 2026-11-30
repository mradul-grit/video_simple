"""Audit patch 4: the remainder of patch 3 (formatter had rewrapped some call sites)."""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def rd(rel):
    return (ROOT / rel).read_text(encoding="utf-8").replace("\r\n", "\n")


def wr(rel, s):
    (ROOT / rel).write_text(s, encoding="utf-8", newline="\n")
    print("ok", rel)


# voices.py: ffmpeg wrapped one argument per line
s = rd("backend/app/services/voices.py")
if '"-protocol_whitelist", "file", "-y"' not in s and '"-protocol_whitelist",\n            "file",' not in s:
    s2, n = re.subn(r'("ffmpeg",\n\s+)("-v",\n\s+"error",\n)', r'\1\2            "-protocol_whitelist",\n            "file",\n', s, count=1)
    if n != 1:
        raise SystemExit("voices.py ffmpeg call not found")
    wr("backend/app/services/voices.py", s2)

s = rd("backend/app/services/dubbing.py")
if '"-protocol_whitelist", "pipe"' not in s:
    wr(
        "backend/app/services/dubbing.py",
        s.replace(
            'cmd = ["ffmpeg", "-v", "error", "-i", "pipe:0"]',
            'cmd = ["ffmpeg", "-v", "error", "-protocol_whitelist", "pipe", "-i", "pipe:0"]',
        ),
    )

s = rd("backend/app/workers/dub_tasks.py")
if "owner_id = voice.upload_key, voice.owner_id" not in s and "upload_key, owner_id = voice.upload_key" not in s:
    s = s.replace("    upload_key = voice.upload_key\n    retrying = False\n", "    upload_key, owner_id = voice.upload_key, voice.owner_id\n    retrying = False\n")
    s = s.replace('storage.delete_prefix(f"voices/{voice.owner_id}/{voice_id}")', 'storage.delete_prefix(f"voices/{owner_id}/{voice_id}")')
    wr("backend/app/workers/dub_tasks.py", s)

s = rd("backend/tests/conftest.py")
if "APP_ENV" not in s:
    wr("backend/tests/conftest.py", s.replace("import os\nimport shutil\n", 'import os\n\nos.environ.setdefault("APP_ENV", "development")  # before app.config is imported\n\nimport shutil\n', 1))

s = rd("backend/tests/test_dubbing.py")
old = 'assert key.startswith(f"clips/{owner}/{c1}/dub/")'
if old in s:
    wr("backend/tests/test_dubbing.py", s.replace(old, 'assert key.startswith(f"dubs/{owner}/{job_id}/")'))
