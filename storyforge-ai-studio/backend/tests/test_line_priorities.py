"""POST/GET /line-priorities-jobs: worker path, own quota bucket, spend cap and AI_BUSY."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta

import pytest

from app.config import settings
from app.db.models import ClipJob, ClipJobStatus, LinePriorityJob, User

URL = "/api/v1/line-priorities-jobs"
SEGMENTS = [
    {"start": 0.0, "end": 2.0, "text": "Hello there"},
    {"start": 2.0, "end": 4.0, "text": "This is the point"},
    {"start": 4.0, "end": 6.0, "text": "Goodbye"},
]


@pytest.fixture(autouse=True)
def _mock_brain(monkeypatch):
    monkeypatch.setattr(settings, "edit_llm_provider", "mock")
    monkeypatch.setattr(settings, "ai_daily_spend_cap_usd", 0)


def _alice_id(session_factory) -> str:
    with session_factory() as db:
        return db.query(User).filter(User.email == "alice@example.com").one().id


def _clip(session_factory, owner: str, project: str = "p1") -> str:
    with session_factory() as db:
        clip = ClipJob(
            owner_id=owner,
            client_project_id=project,
            client_clip_id="c1",
            declared_duration_seconds=6.0,
            status=ClipJobStatus.completed,
            result={"segments": SEGMENTS},
            expires_at=datetime.now(UTC) + timedelta(days=7),
        )
        db.add(clip)
        db.commit()
        return clip.id


def _body(clip_id: str, project: str = "p1") -> dict:
    return {"client_project_id": project, "clip_job_ids": [clip_id]}


def _seed_jobs(session_factory, owner: str, status: str, n: int, age: timedelta = timedelta(0)):
    with session_factory() as db:
        for _ in range(n):
            db.add(
                LinePriorityJob(
                    owner_id=owner,
                    client_project_id="px",
                    clip_job_ids=["x"],
                    status=status,
                    created_at=datetime.now(UTC) - age,
                    expires_at=datetime.now(UTC) + timedelta(days=7),
                )
            )
        db.commit()


def test_job_runs_and_ranks_every_line_once(client, session_factory, alice):
    clip = _clip(session_factory, _alice_id(session_factory))

    r = client.post(URL, json=_body(clip), headers=alice)
    assert r.status_code == 202, r.text
    got = client.get(f"{URL}/{r.json()['id']}", headers=alice).json()

    assert got["status"] == "completed"
    assert sorted(got["result"]["priorities"]) == ["1", "2", "3"]
    assert all(0.0 <= p <= 1.0 for p in got["result"]["priorities"].values())
    assert got["retryable"] is False


def test_other_users_job_and_clips_are_not_found(client, session_factory, alice, bob):
    clip = _clip(session_factory, _alice_id(session_factory))
    job_id = client.post(URL, json=_body(clip), headers=alice).json()["id"]

    assert client.get(f"{URL}/{job_id}", headers=bob).status_code == 404
    assert client.post(URL, json=_body(clip), headers=bob).status_code == 404


def test_sixth_request_in_a_utc_day_is_refused_with_limit_and_reset(client, session_factory, alice):
    owner = _alice_id(session_factory)
    clip = _clip(session_factory, owner)
    _seed_jobs(session_factory, owner, "completed", 5)

    r = client.post(URL, json=_body(clip), headers=alice)

    assert r.status_code == 429
    err = r.json()["error"]
    assert (err["code"], err["limit"], err["retryable"]) == ("DAILY_LIMIT", 5, False)
    assert err["reset_at"].endswith("T00:00:00Z")


def test_fifth_request_is_accepted_and_has_its_own_bucket(client, session_factory, alice):
    owner = _alice_id(session_factory)
    clip = _clip(session_factory, owner)
    _seed_jobs(session_factory, owner, "completed", 4)

    assert client.post(URL, json=_body(clip), headers=alice).status_code == 202


def test_spend_cap_refuses_before_anything_is_queued(client, session_factory, alice, monkeypatch):
    owner = _alice_id(session_factory)
    clip = _clip(session_factory, owner)
    monkeypatch.setattr(settings, "ai_daily_spend_cap_usd", 0.001)
    monkeypatch.setattr(settings, "gemini_cost_per_call_usd", 0.002)
    with session_factory() as db:
        db.add(
            LinePriorityJob(
                owner_id=owner,
                client_project_id="px",
                clip_job_ids=["x"],
                status="completed",
                completed_at=datetime.now(UTC),
                expires_at=datetime.now(UTC) + timedelta(days=7),
            )
        )
        db.commit()

    r = client.post(URL, json=_body(clip), headers=alice)

    assert r.status_code == 429
    assert r.json()["error"]["code"] == "AI_DAILY_CAP"


def test_busy_boundary_at_sixty_seconds(client, session_factory, alice, bob, monkeypatch):
    monkeypatch.setattr(settings, "max_active_line_priorities", 100)
    owner = _alice_id(session_factory)
    clip = _clip(session_factory, owner)
    with session_factory() as db:
        bob_user = User(email="queue@example.com")
        db.add(bob_user)
        db.commit()
        other = bob_user.id
    # 12 jobs ahead x 5 s = 60 s: not over the limit.
    _seed_jobs(session_factory, other, "queued", 6)
    _seed_jobs(session_factory, other, "running", 6)
    assert client.post(URL, json=_body(clip), headers=alice).status_code == 202

    # 13 ahead (the job just made completed, so add one more waiting) = 65 s: busy.
    _seed_jobs(session_factory, other, "queued", 1)
    r = client.post(URL, json=_body(clip), headers=alice)

    assert r.status_code == 429
    err = r.json()["error"]
    assert (err["code"], err["retryable"], err["retry_after_seconds"]) == ("AI_BUSY", True, 65)


def test_reaper_fails_a_stuck_line_priorities_job(session_factory, alice):
    from app.workers import maintenance

    owner = _alice_id(session_factory)
    _seed_jobs(session_factory, owner, "running", 1)
    with session_factory() as db:
        job = db.query(LinePriorityJob).one()
        job.updated_at = datetime.now(UTC) - timedelta(
            minutes=settings.stuck_line_priorities_minutes + 1
        )
        db.commit()

    assert maintenance.reap_stuck_jobs()["line_priority_jobs"] == 1
    with session_factory() as db:
        job = db.query(LinePriorityJob).one()
        assert (job.status, job.error_code) == ("failed", "ANALYSIS_ERROR")
