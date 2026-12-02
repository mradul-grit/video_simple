"""End-to-end check of AI sharpening against a running dev stack (real GPU service).

    backend\\.venv\\Scripts\\python.exe scripts\\smoke_enhance_job.py path\\to\\picture-only.mp4

Signs in with a development account, creates a job, uploads, starts, follows progress, downloads
the result and checks frame count, timestamps and size against the upload.
"""

from __future__ import annotations

import subprocess
import sys
import time
from pathlib import Path

import httpx

BASE = "http://127.0.0.1:8000"
API = f"{BASE}/api/v1"


def times(path: Path) -> list[float]:
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts_time",
         "-of", "csv=p=0", str(path)], capture_output=True, text=True, check=True,
    ).stdout  # fmt: skip
    t = sorted(float(x.strip(",")) for x in out.split() if x.strip(", "))
    return [round(v - t[0], 3) for v in t]


def size(path: Path) -> tuple[int, int]:
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height",
         "-of", "csv=p=0", str(path)], capture_output=True, text=True, check=True,
    ).stdout.strip()  # fmt: skip
    w, h = out.split(",")[:2]
    return int(w), int(h)


def main() -> None:
    src = Path(sys.argv[1])
    out_w, out_h = (int(x) for x in (sys.argv[2] if len(sys.argv) > 2 else "1080x1920").split("x"))
    c = httpx.Client(timeout=60)
    token = c.post(f"{API}/auth/dev-login", json={"email": "enhance-smoke@example.com"}).json()["access_token"]
    h = {"Authorization": f"Bearer {token}"}
    body = {
        "client_project_id": "smoke",
        "client_clip_id": "c1",
        "duration_seconds": 5,
        "video_bytes": src.stat().st_size,
        "out_w": out_w,
        "out_h": out_h,
        "strength": "natural",
        "consent": True,
    }
    job = c.post(f"{API}/enhance-jobs", json=body, headers=h).json()
    assert job.get("upload_url"), job
    r = c.put(f"{BASE}{job['upload_url']}", content=src.read_bytes(), headers={"Content-Type": "video/mp4"})
    assert r.status_code == 204, r.text
    c.post(f"{API}/enhance-jobs/{job['id']}/start", headers=h).raise_for_status()
    started, last = time.time(), None
    while True:
        j = c.get(f"{API}/enhance-jobs/{job['id']}", headers=h).json()
        line = f"{j['status']} {j['progress']}% {j.get('message')}"
        if line != last:
            print(f"{time.time() - started:7.1f}s {line}", flush=True)
            last = line
        if j["status"] in ("completed", "failed", "cancelled", "expired"):
            break
        time.sleep(5)
    assert j["status"] == "completed", j
    dst = src.with_name(src.stem + "_ai.mp4")
    dst.write_bytes(c.get(f"{BASE}{j['result_url']}").content)
    a, b = times(src), times(dst)
    print("frames", len(a), "->", len(b), "| same timestamps:", a == b, "| size", size(dst), "| bytes", dst.stat().st_size)
    print("total", round(time.time() - started, 1), "s")
    c.delete(f"{API}/enhance-jobs/{job['id']}", headers=h)


if __name__ == "__main__":
    main()
