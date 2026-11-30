"""Runs the editorial AI pass on the latest completed smoke clip job (inside the api container)."""

from __future__ import annotations

import json
import sys
import time

import httpx

BASE = "http://localhost:8000"


def main() -> int:
    with httpx.Client(base_url=BASE, timeout=60) as c:
        token = c.post("/api/v1/auth/dev-login", json={"email": "smoke@example.com"}).json()["access_token"]
        h = {"Authorization": f"Bearer {token}"}
        clip_id = sys.argv[1]
        r = c.post("/api/v1/project-ai-jobs", headers=h,
                   json={"client_project_id": "smoke-p", "clip_job_ids": [clip_id]})  # fmt: skip
        r.raise_for_status()
        job = r.json()
        started = time.time()
        while job["status"] in ("queued", "running") and time.time() - started < 1500:
            time.sleep(3)
            job = c.get(f"/api/v1/project-ai-jobs/{job['id']}", headers=h).json()
        print(f"STATUS {job['status']} after {time.time() - started:.0f}s code={job['error_code']} msg={job['message']}")
        res = job.get("result") or {}
        print("PROVENANCE", job.get("provenance"))
        print("CUTS", len(res.get("cuts", [])), "CAPTIONS", len(res.get("captions", [])),
              "IMAGES", len(res.get("images", [])), "MOOD", res.get("music_mood"), "DROPPED", res.get("dropped"))  # fmt: skip
        print(json.dumps({k: res.get(k) for k in ("captions", "images", "cuts", "hook")}, ensure_ascii=False)[:1500])
    return 0 if job["status"] == "completed" else 1


if __name__ == "__main__":
    sys.exit(main())
