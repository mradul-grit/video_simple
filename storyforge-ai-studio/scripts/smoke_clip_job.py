"""End-to-end check of the audio-only analysis API, run inside the api container:

    docker compose exec -T api python /app/../scripts/smoke_clip_job.py /app/media_data/_smoke.m4a

Signs in with the dev login, creates a clip job, uploads the audio, starts it and polls.
"""

from __future__ import annotations

import sys
import time
from pathlib import Path

import httpx

BASE = "http://localhost:8000"


def main(path: str) -> int:
    audio = Path(path).read_bytes()
    with httpx.Client(base_url=BASE, timeout=60) as c:
        token = c.post("/api/v1/auth/dev-login", json={"email": "smoke@example.com"}).json()[
            "access_token"
        ]
        h = {"Authorization": f"Bearer {token}"}
        job = c.post(
            "/api/v1/analysis-jobs",
            headers=h,
            json={"client_project_id": "smoke-p", "client_clip_id": "smoke-c", "duration_seconds": 45,
                  "audio_bytes": len(audio), "language": "auto"},
        ).raise_for_status().json()  # fmt: skip
        c.put(job["upload_url"], content=audio).raise_for_status()
        c.post(f"/api/v1/analysis-jobs/{job['id']}/start", headers=h).raise_for_status()
        started = time.time()
        while True:
            s = c.get(f"/api/v1/analysis-jobs/{job['id']}", headers=h).json()
            if s["status"] in ("completed", "failed", "cancelled") or time.time() - started > 600:
                break
            time.sleep(2)
        took = time.time() - started
        print(
            f"STATUS {s['status']} after {took:.1f}s stage={s['stage']} code={s['error_code']} msg={s['message']}"
        )
        r = s.get("result") or {}
        if r:
            words = sum(len(x["words"]) for x in r["segments"])
            print(f"RESULT lang={r['language']} p={r['language_probability']:.2f} segments={len(r['segments'])} "
                  f"words={words} pauses={len(r['pauses'])} fillers={len(r['fillers'])} speech={len(r['speech'])}")  # fmt: skip
            print("FIRST", r["segments"][0]["text"][:120] if r["segments"] else "-")
            print("VOICE", r["provenance"].get("voice"))
            for k in ("clean_audio_url", "studio_audio_url"):
                got = c.get(s[k]) if s.get(k) else None
                print(k.upper(), got.status_code if got else None, len(got.content) if got else 0)
            # Uploaded audio must be gone after processing.
            print("UPLOAD_DELETED", not Path(f"/app/media_data/clips").glob(f"*/{job['id']}/upload.m4a").__next__
                  if False else not any(Path("/app/media_data/clips").glob(f"*/{job['id']}/upload.m4a")))  # fmt: skip
    return 0 if s["status"] == "completed" else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
