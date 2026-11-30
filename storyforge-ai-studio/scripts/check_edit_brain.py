"""Checks the editorial validator on a real stored transcript (run inside the api container).

    docker compose exec -T api python /tmp/check_edit_brain.py <clip_job_id>
"""

from __future__ import annotations

import sys

from app.ai.edit_brain import DemoEditBrain, Line, to_suggestions, validate
from app.db.base import SessionLocal
from app.db.models import ClipJob


def main(job_id: str) -> int:
    db = SessionLocal()
    j = db.get(ClipJob, job_id)
    segs = j.result["segments"]
    lines = [Line(i + 1, j.client_clip_id, s["start"], s["end"], s["text"]) for i, s in enumerate(segs)]
    raw = {
        "retakes": [{"lines": [1, 2], "keep": 2, "reason": "x"}, {"lines": [99], "keep": 99, "reason": "bad"}],
        "offtopic": [{"from": 3, "to": 3, "reason": "aside"}],
        "hook": 2,
        "captions": [{"line": 2, "text": "Good storyteller online"}, {"line": 1, "text": lines[0].text}],
        "images": [{"line": 4, "query": "online journey laptop", "why": "x"}],
        "music_mood": "upbeat",
    }
    s = to_suggestions(validate(raw, lines), lines)
    caps = [c["text"] for c in s["captions"]]
    print("LINES", len(lines), "CUTS", len(s["cuts"]), "CAPTIONS", caps, "DROPPED", s["dropped"])
    print("IMAGES", s["images"], "HOOK", s["hook"], "MOOD", s["music_mood"])
    demo = to_suggestions(validate(DemoEditBrain().analyse(lines), lines), lines)
    print("DEMO_CAPTIONS", len(demo["captions"]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
