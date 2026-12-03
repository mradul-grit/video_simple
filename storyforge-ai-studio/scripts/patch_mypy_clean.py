"""Makes `mypy app` pass (CI step). Exact, idempotent replacements; behaviour unchanged."""

from pathlib import Path

b = Path(__file__).resolve().parents[1] / "backend"


def patch(rel: str, pairs: list[tuple[str, str]], count: int = 1) -> None:
    p = b / rel
    s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
    for old, new in pairs:
        if old not in s:
            if new in s:
                continue
            raise SystemExit(f"{rel}: missing {old[:80]!r}")
        s = s.replace(old, new)
    p.write_text(s, encoding="utf-8")
    print("ok", rel)


# Rows changed by an UPDATE: SQLAlchemy 2 types Session.execute() as Result, without rowcount.
patch(
    "app/db/base.py",
    [
        (
            "from collections.abc import Iterator\n",
            "from collections.abc import Iterator\nfrom typing import Any, cast\n",
        ),
        (
            "from sqlalchemy import create_engine\n",
            "from sqlalchemy import create_engine\nfrom sqlalchemy.engine import CursorResult, Result\n",
        ),
    ],
)
p = b / "app/db/base.py"
s = p.read_text(encoding="utf-8")
if "def rows_changed" not in s:
    s = s.rstrip("\n") + (
        "\n\n\ndef rows_changed(result: Result[Any]) -> int:\n"
        '    """Rows an UPDATE changed (Session.execute() is typed as Result, which hides rowcount)."""\n'
        "    return cast(CursorResult[Any], result).rowcount\n"
    )
    p.write_text(s, encoding="utf-8")

for rel, anchor in (
    ("app/api/v1/storage.py", "from app.storage.factory import get_storage\n"),
    ("app/api/v1/enhance.py", "from app.db.models import EnhanceJob\n"),
    ("app/api/v1/clip_jobs.py", "from app.db.models import CLIP_JOB_ACTIVE, ClipJob, ClipJobStatus\n"),
):
    patch(
        rel,
        [
            ("claimed = db.execute(", "claimed = rows_changed(db.execute("),
            (").rowcount", "))"),
            (anchor, anchor + "from app.db.base import rows_changed\n"),
        ],
    )

# Optional dependency, only installed where SENTRY_DSN is used.
patch(
    "pyproject.toml",
    [
        (
            '[[tool.mypy.overrides]]\nmodule = ["celery", "celery.*"]',
            '[[tool.mypy.overrides]]\n# Optional: installed only where SENTRY_DSN is set (see app/logging_setup.py).\n'
            'module = ["sentry_sdk", "sentry_sdk.*"]\nignore_missing_imports = true\n\n'
            '[[tool.mypy.overrides]]\nmodule = ["celery", "celery.*"]',
        )
    ],
)

# A stream without a time base can't be joined by timestamp: say so instead of failing on None.
patch(
    "app/services/enhance_video.py",
    [
        (
            "                s = inp.streams.video[0]\n"
            "                if ostream is None:\n"
            "                    ostream = out.add_stream_from_template(s)\n"
            "                    tb = s.time_base\n"
            "                shift = round(shift_s / tb)\n",
            "                s = inp.streams.video[0]\n"
            "                if s.time_base is None:\n"
            "                    raise EnhanceInputError(\"The sharpened video has no timing.\")\n"
            "                if ostream is None or tb is None:\n"
            "                    ostream = out.add_stream_from_template(s)\n"
            "                    tb = s.time_base\n"
            "                shift = round(shift_s / tb)\n",
        ),
        (
            "    with av.open(str(path)) as c:\n"
            "        s = c.streams.video[0]\n"
            "        return sorted(\n"
            "            float(p.pts * s.time_base) for p in c.demux(s) if p.pts is not None and p.size\n"
            "        )\n",
            "    with av.open(str(path)) as c:\n"
            "        s = c.streams.video[0]\n"
            "        tb = s.time_base\n"
            "        if tb is None:\n"
            "            raise EnhanceInputError(\"This video has no timing.\")\n"
            "        times = sorted(float(p.pts * tb) for p in c.demux(s) if p.pts is not None and p.size)\n"
            "    return times\n",
        ),
    ],
)

patch(
    "app/api/v1/enhance.py",
    [
        (
            '    done = job.status == "completed" and job.result_key and storage.exists(job.result_key)\n',
            '    key = job.result_key if job.status == "completed" else None\n'
            "    done = key is not None and storage.exists(key)\n",
        ),
        (
            "        result_url=storage.signed_url(job.result_key, RESULT_LINK_TTL) if done else None,\n",
            "        result_url=storage.signed_url(key, RESULT_LINK_TTL) if key is not None and done else None,\n",
        ),
    ],
)

patch(
    "app/api/health.py",
    [('    body = {\n        "status": "ready" if is_ready', '    body: dict[str, object] = {\n        "status": "ready" if is_ready')],
)

patch(
    "app/workers/dub_tasks.py",
    [
        (
            "        all_sentences = []\n",
            "        all_sentences: list[Sentence] = []\n",
        ),
        (
            "    from app.services.dubbing import DubMixError, fit, mix, natural_limit, sentences, slots\n",
            "    from app.services.dubbing import (\n        DubMixError,\n        Sentence,\n        fit,\n        mix,\n"
            "        natural_limit,\n        sentences,\n        slots,\n    )\n",
        ),
    ],
)

patch(
    "app/workers/clip_tasks.py",
    [
        (
            "            clip = db.get(ClipJob, jid)\n"
            "            for seg in (clip.result or {}).get(\"segments\", []) if clip else []:\n",
            "            clip = db.get(ClipJob, jid)\n"
            "            if clip is None:\n"
            "                continue\n"
            "            for seg in (clip.result or {}).get(\"segments\", []):\n",
        )
    ],
)

patch(
    "app/api/v1/images.py",
    [
        (
            "    return ImageSearchResponse(query=image_search.normalise_query(q), items=items)\n",
            "    return ImageSearchResponse(\n"
            "        query=image_search.normalise_query(q),\n"
            "        items=[ImageCandidate.model_validate(i) for i in items],\n"
            "    )\n",
        )
    ],
)
print("done")
