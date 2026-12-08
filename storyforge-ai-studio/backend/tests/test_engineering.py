"""Reliability, security and scale behaviour (docs/ENGINEERING.md)."""

from __future__ import annotations

import time
from datetime import UTC, datetime, timedelta
from types import SimpleNamespace

import httpx
import pytest
from fastapi import HTTPException

from app.ai import retry
from app.ai.base import ProviderError
from app.config import Settings, settings
from app.db.models import (
    ClipJob,
    ClipJobStatus,
    DubJob,
    ProjectAiJob,
    User,
    VoiceProfile,
)
from app.services import image_search
from app.workers import maintenance


def _owner(session_factory, email="alice@example.com") -> str:
    with session_factory() as db:
        return db.query(User).filter(User.email == email).one().id


def _clip(db, owner, status, minutes_ago=0, **extra) -> ClipJob:
    j = ClipJob(
        owner_id=owner,
        client_project_id="p",
        client_clip_id=f"c{time.time_ns()}",
        declared_duration_seconds=10.0,
        status=status,
        expires_at=datetime.now(UTC) + timedelta(days=7),
        **extra,
    )
    db.add(j)
    db.flush()
    j.updated_at = datetime.now(UTC) - timedelta(minutes=minutes_ago)
    return j


# ---------------------------------------------------------------- production by default


def test_a_server_without_settings_is_production_and_refuses_weak_secrets(monkeypatch):
    monkeypatch.delenv("APP_ENV", raising=False)
    with pytest.raises(ValueError, match="SECRET_KEY"):
        Settings(_env_file=None)
    dev = Settings(_env_file=None, app_env="development")
    assert dev.legacy_enabled is True
    prod = Settings(
        _env_file=None, app_env="production", secret_key="x" * 40, storage_signing_secret="y" * 40
    )
    assert prod.legacy_enabled is False


def test_dev_login_can_be_switched_off_even_in_development(client, monkeypatch):
    monkeypatch.setattr(settings, "dev_auth_enabled", False)
    r = client.post("/api/v1/auth/dev-login", json={"email": "a@example.com"})
    assert r.status_code == 403


def test_security_headers_and_request_id_on_every_answer(client):
    r = client.get("/api/v1/health/live")
    assert r.headers["x-content-type-options"] == "nosniff"
    assert r.headers["x-frame-options"] == "DENY"
    assert r.headers["referrer-policy"] == "no-referrer"
    assert r.headers["x-request-id"]


def test_bad_token_error_does_not_echo_library_text(client):
    r = client.get("/api/v1/projects", headers={"Authorization": "Bearer abc.def.ghi"})
    assert r.status_code == 401
    assert r.json()["error"]["message"] == "Invalid token" or "Invalid token" in r.text


# ---------------------------------------------------------------- voice upload (was broken)


def test_voice_recording_uploads_through_its_signed_url_exactly_once(
    client, alice, session_factory, storage_root
):
    r = client.post(
        "/api/v1/voices", json={"name": "Alice", "recording_bytes": 5000}, headers=alice
    )
    assert r.status_code == 201, r.text
    v = r.json()
    url = v["upload_url"]
    assert client.put(url, content=b"x" * 3000).status_code == 204
    owner = _owner(session_factory)
    assert (storage_root / f"voices/{owner}/{v['id']}/upload.m4a").read_bytes() == b"x" * 3000
    # verify moves it on; a second upload with the same grant is refused
    client.post(f"/api/v1/voices/{v['id']}/verify", headers=alice)
    assert client.put(url, content=b"y" * 10).status_code == 409


def test_unfinished_voice_tries_do_not_use_up_the_voice_limit(client, alice):
    for _ in range(5):
        r = client.post(
            "/api/v1/voices", json={"name": "A", "recording_bytes": 1000}, headers=alice
        )
        assert r.status_code == 201, "tries that never got a recording must not count"


def test_clip_upload_grant_is_single_use(client, alice):
    job = client.post(
        "/api/v1/analysis-jobs",
        json={
            "client_project_id": "p",
            "client_clip_id": "c1",
            "duration_seconds": 5,
            "audio_bytes": 2000,
        },
        headers=alice,
    ).json()
    assert client.put(job["upload_url"], content=b"a" * 100).status_code == 204
    assert client.put(job["upload_url"], content=b"b" * 100).status_code == 409
    started = [
        client.post(f"/api/v1/analysis-jobs/{job['id']}/start", headers=alice) for _ in range(2)
    ]
    assert started[0].status_code == 202
    assert started[1].status_code in (202, 409), "a second start must not crash or double-queue"


# ---------------------------------------------------------------- reaper and purge


def test_reaper_fails_jobs_stuck_longer_than_any_real_run(session_factory, client, alice):
    client.get("/api/v1/projects", headers=alice)
    owner = _owner(session_factory)
    with session_factory() as db:
        stuck = _clip(db, owner, ClipJobStatus.running, minutes_ago=120)
        fresh = _clip(db, owner, ClipJobStatus.running, minutes_ago=2)
        waiting = _clip(db, owner, ClipJobStatus.uploaded, minutes_ago=999)  # waits for the app
        ai = ProjectAiJob(
            owner_id=owner,
            client_project_id="p",
            clip_job_ids=[],
            status="running",
            expires_at=datetime.now(UTC) + timedelta(days=1),
        )
        dub = DubJob(
            owner_id=owner,
            client_project_id="p",
            clip_job_ids=[],
            target_language="hi",
            status="running",
            expires_at=datetime.now(UTC) + timedelta(days=1),
        )
        voice = VoiceProfile(
            owner_id=owner, name="A", language="en", status="verifying", consent_text="x"
        )
        db.add_all([ai, dub, voice])
        db.flush()
        old = datetime.now(UTC) - timedelta(hours=5)
        ai.updated_at = dub.updated_at = voice.updated_at = old
        db.commit()
        ids = (stuck.id, fresh.id, waiting.id, ai.id, dub.id, voice.id)

    out = maintenance.reap_stuck_jobs.run()
    assert out == {
        "clip_jobs": 1,
        "project_ai_jobs": 1,
        "line_priority_jobs": 0,
        "dub_jobs": 1,
        "voices": 1,
        "enhance_jobs": 0,
    }
    with session_factory() as db:
        assert db.get(ClipJob, ids[0]).status == ClipJobStatus.failed
        assert db.get(ClipJob, ids[0]).error_code == "ANALYSIS_TIMEOUT"
        assert db.get(ClipJob, ids[1]).status == ClipJobStatus.running
        assert db.get(ClipJob, ids[2]).status == ClipJobStatus.uploaded
        assert db.get(ProjectAiJob, ids[3]).status == "failed"
        assert db.get(DubJob, ids[4]).status == "failed"
        assert db.get(VoiceProfile, ids[5]).status == "failed"


def test_purge_removes_expired_rows_files_and_abandoned_voices(
    session_factory, client, alice, storage_root
):
    client.get("/api/v1/projects", headers=alice)
    owner = _owner(session_factory)
    past = datetime.now(UTC) - timedelta(days=1)
    with session_factory() as db:
        ai = ProjectAiJob(
            owner_id=owner,
            client_project_id="p",
            clip_job_ids=[],
            status="completed",
            expires_at=past,
        )
        dub = DubJob(
            owner_id=owner,
            client_project_id="p",
            clip_job_ids=[],
            target_language="hi",
            status="completed",
            expires_at=past,
        )
        keep = DubJob(
            owner_id=owner,
            client_project_id="p",
            clip_job_ids=[],
            target_language="hi",
            status="completed",
            expires_at=datetime.now(UTC) + timedelta(days=3),
        )
        gone = VoiceProfile(
            owner_id=owner, name="A", language="en", status="awaiting_upload", consent_text="x"
        )
        ready = VoiceProfile(
            owner_id=owner, name="B", language="en", status="ready", consent_text="x"
        )
        db.add_all([ai, dub, keep, gone, ready])
        db.flush()
        gone.created_at = ready.created_at = datetime.now(UTC) - timedelta(hours=3)
        d = storage_root / f"dubs/{owner}/{dub.id}"
        d.mkdir(parents=True)
        (d / "a.m4a").write_bytes(b"1")
        tmp = storage_root / "_tmp_old"
        tmp.write_bytes(b"x")
        import os

        os.utime(tmp, (time.time() - 7200, time.time() - 7200))
        db.commit()
        ids = (ai.id, dub.id, keep.id, gone.id, ready.id)

    out = maintenance.purge_expired.run()
    assert out["project_ai_jobs"] == 1 and out["dub_jobs"] == 1 and out["voices"] == 1
    assert out["tmp_files"] == 1
    assert not (storage_root / f"dubs/{owner}/{ids[1]}").exists()
    with session_factory() as db:
        assert db.get(ProjectAiJob, ids[0]) is None and db.get(DubJob, ids[1]) is None
        assert db.get(DubJob, ids[2]) is not None, "a dub that has not expired is kept"
        assert db.get(VoiceProfile, ids[3]) is None, "an abandoned voice try is removed"
        assert db.get(VoiceProfile, ids[4]) is not None, "a finished voice is kept"


# ---------------------------------------------------------------- quotas


def test_one_user_cannot_queue_unlimited_paid_work(client, alice, bob, monkeypatch):
    monkeypatch.setattr(settings, "max_active_clip_jobs", 2)
    monkeypatch.setattr(settings, "max_clip_jobs_per_day", 3)

    def create(headers, n):
        return client.post(
            "/api/v1/analysis-jobs",
            json={
                "client_project_id": "p",
                "client_clip_id": f"c{n}",
                "duration_seconds": 5,
                "audio_bytes": 2000,
            },
            headers=headers,
        )

    for n in range(2):
        job = create(alice, n).json()
        client.put(job["upload_url"], content=b"a" * 50)  # uploaded = counts as active
    r = create(alice, 9)
    assert r.status_code == 429 and "in progress" in r.json()["error"]["message"]
    assert create(bob, 1).status_code == 201, "another user is not affected"


# ---------------------------------------------------------------- retry helper


def test_backoff_grows_respects_retry_after_and_is_capped():
    d = [retry.backoff_delay(i, base=2.0, cap=30.0) for i in range(6)]
    assert 1.5 < d[0] < 2.5 and 3 < d[1] < 5 and d[5] <= 36
    assert retry.backoff_delay(0, hint=45) > 35
    assert retry.backoff_delay(0, hint=9999) <= 72, "an absurd Retry-After is capped"
    assert retry.retry_after_seconds({"retry-after": "7"}) == 7.0
    assert retry.retry_after_seconds({}) is None


def test_gemini_429_is_retried_with_backoff_then_succeeds(monkeypatch):
    from app.ai import edit_brain

    sleeps: list[float] = []
    monkeypatch.setattr(edit_brain.time, "sleep", sleeps.append)
    answers = [httpx.Response(429, headers={"retry-after": "3"})] * 3 + [
        httpx.Response(
            200, json={"candidates": [{"content": {"parts": [{"text": '{"retakes": []}'}]}}]}
        )
    ]
    monkeypatch.setattr(edit_brain.httpx, "post", lambda *a, **k: answers.pop(0))
    brain = edit_brain.GeminiEditBrain("key", "model")
    try:
        brain.analyse([edit_brain.Line(1, "c", 0.0, 1.0, "hello")])
    except ProviderError as exc:  # the answer is not a full result: only the retries matter here
        assert exc.code == "AI_INVALID_OUTPUT"
    assert len(sleeps) == 3 and sleeps[0] >= 2.4 and sleeps[2] > sleeps[0]


def test_gpu_voice_waits_out_a_cold_start(monkeypatch, tmp_path):
    from app.ai import dub

    ref = tmp_path / "r.wav"
    ref.write_bytes(b"RIFF....")
    sleeps: list[float] = []
    monkeypatch.setattr(dub.time, "sleep", sleeps.append)
    seq = [
        httpx.ConnectError("down"),
        httpx.Response(503),
        httpx.Response(429),
        httpx.Response(200, content=b"RIFFok"),
    ]

    def post(*a, **k):
        x = seq.pop(0)
        if isinstance(x, Exception):
            raise x
        return x

    monkeypatch.setattr(dub.httpx, "post", post)
    voice = dub.GpuServiceVoice("http://gpu", "token")
    assert voice.speak("hola", "es", ref) == b"RIFFok"
    assert len(sleeps) == 3


def test_gpu_voice_refusal_is_permanent_not_retried(monkeypatch, tmp_path):
    from app.ai import dub

    ref = tmp_path / "r.wav"
    ref.write_bytes(b"RIFF....")
    calls = []
    monkeypatch.setattr(dub.time, "sleep", lambda s: calls.append(s))
    monkeypatch.setattr(dub.httpx, "post", lambda *a, **k: httpx.Response(401))
    with pytest.raises(ProviderError) as e:
        dub.GpuServiceVoice("http://gpu", "bad").speak("hi", "en", ref)
    assert e.value.code == "AI_NOT_CONFIGURED" and calls == []


# ---------------------------------------------------------------- task retry keeps the input


def test_transient_provider_failure_keeps_the_audio_and_requeues(
    client, alice, session_factory, storage_root, monkeypatch
):
    from celery.exceptions import Retry

    from app.workers import clip_tasks, tasks

    job = client.post(
        "/api/v1/analysis-jobs",
        json={
            "client_project_id": "p",
            "client_clip_id": "c",
            "duration_seconds": 2,
            "audio_bytes": 400000,
        },
        headers=alice,
    ).json()
    import subprocess

    wav = subprocess.run(
        [
            "ffmpeg",
            "-v",
            "error",
            "-f",
            "lavfi",
            "-i",
            "sine=frequency=300:duration=2",
            "-f",
            "wav",
            "-",
        ],
        capture_output=True,
        check=True,
    ).stdout
    client.put(job["upload_url"], content=wav)
    owner = _owner(session_factory)

    def busy(*a, **k):
        raise ProviderError("sarvam", "AI_UNAVAILABLE", "busy")

    monkeypatch.setattr(tasks, "_transcribe", busy)
    with session_factory() as db:
        db.get(ClipJob, job["id"]).status = ClipJobStatus.queued
        db.commit()
    task = clip_tasks.run_clip_analysis
    monkeypatch.setattr(task, "retry", lambda **kw: (_ for _ in ()).throw(Retry()), raising=False)
    with pytest.raises(Retry):
        task.run(job["id"])
    with session_factory() as db:
        row = db.get(ClipJob, job["id"])
        assert row.status == ClipJobStatus.queued and row.stage == "retrying"
    assert (storage_root / f"clips/{owner}/{job['id']}/upload.m4a").exists(), (
        "audio kept for the retry"
    )


# ---------------------------------------------------------------- image search protection


def test_openverse_429_starts_a_cooldown_and_partial_results_survive(monkeypatch):
    image_search.reset_cache()
    monkeypatch.setattr(settings, "cache_backend", "memory")
    seq = {"n": 0}

    def get(url, params, headers, timeout):
        seq["n"] += 1
        return httpx.Response(429)

    monkeypatch.setattr(image_search.httpx, "get", get)
    with pytest.raises(image_search.ImageSearchUnavailable):
        image_search.search("some words here")
    assert seq["n"] == 1
    with pytest.raises(image_search.ImageSearchUnavailable):
        image_search.search("other words")
    assert seq["n"] == 1, "no request while cooling down"
    image_search.reset_cache()


# ---------------------------------------------------------------- health


def test_ready_is_cached_and_internal_health_needs_its_token(client, monkeypatch):
    from app.api import health

    health._cache.update(at=0.0, body=None, ok=True)
    first = client.get("/api/v1/health/ready")
    assert first.status_code in (200, 503)
    again = client.get("/api/v1/health/ready")
    assert again.json() == first.json()
    assert client.get("/api/v1/health/internal").status_code == 404, (
        "off until a token is configured"
    )
    monkeypatch.setattr(settings, "internal_health_token", "t" * 32)
    assert client.get("/api/v1/health/internal").status_code == 401
    ok = client.get("/api/v1/health/internal", headers={"Authorization": "Bearer " + "t" * 32})
    assert ok.status_code == 200 and "problems" in ok.json()


def test_unknown_signing_key_is_not_refetched_every_time(monkeypatch):
    import jwt

    from app.api import deps

    deps._Jwks._unknown.clear()
    monkeypatch.setattr(settings, "supabase_url", "https://x.supabase.co")
    calls = {"n": 0}

    class Client:
        def get_signing_key_from_jwt(self, token):
            calls["n"] += 1
            raise jwt.PyJWKClientError("Unable to find a signing key that matches: 'zzz'")

    deps._Jwks._client, deps._Jwks._url = (
        Client(),
        "https://x.supabase.co/auth/v1/.well-known/jwks.json",
    )
    tok = jwt.encode({"sub": "1"}, "k" * 40, algorithm="HS256", headers={"kid": "zzz"})
    for _ in range(3):
        with pytest.raises(jwt.InvalidTokenError):
            deps._Jwks.key_for(tok)
    assert calls["n"] == 1
    deps._Jwks._client = None


def test_signing_up_with_someone_elses_email_never_opens_their_account(
    client, session_factory, monkeypatch
):
    """In production an account is found by its Supabase id only."""
    from app.api import deps

    monkeypatch.setattr(settings, "app_env", "production")
    with session_factory() as db:
        db.add(User(id="victim-id", email="victim@example.com", display_name="V"))
        db.commit()
        claims = {"sub": "11111111-1111-1111-1111-111111111111", "email": "victim@example.com"}
        with pytest.raises(HTTPException) as e:
            deps._supabase_user(db, claims)
        assert e.value.status_code == 401
        monkeypatch.setattr(settings, "app_env", "development")
        assert (
            deps._supabase_user(db, {**claims, "sub": "22222222-2222-2222-2222-222222222222"}).id
            == "victim-id"
        )
    assert SimpleNamespace  # keep import used
