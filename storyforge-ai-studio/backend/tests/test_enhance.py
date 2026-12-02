"""AI sharpening jobs: consent, limits, the real pipeline (demo enhancer, real FFmpeg/PyAV),
exact timestamps, cleanup, cancellation, GPU retries, purge and account deletion."""

from __future__ import annotations

import subprocess
from datetime import UTC, datetime, timedelta
from pathlib import Path

import httpx
import pytest

from app.ai import enhance as enhance_ai
from app.ai.base import ProviderError
from app.config import settings
from app.db.models import EnhanceJob
from app.services import enhance_video as ev
from app.workers import maintenance


@pytest.fixture()
def demo(monkeypatch):
    monkeypatch.setattr(settings, "enhance_provider", "demo")
    monkeypatch.setattr(
        settings, "enhance_piece_seconds", 1.0
    )  # several pieces even for short clips


def _vfr_clip(
    path: Path, w: int = 160, h: int = 288, seconds: float = 3.2, rotate: int = 0
) -> None:
    """Phone-like: uneven frame times, key frame every second, picture only."""
    src = f"testsrc=size={w}x{h}:rate=30:duration={seconds}"
    cmd = ["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", src,
           "-vf", "setpts='PTS+if(eq(mod(N,7),6),0.4/TB/30,0)'", "-fps_mode", "passthrough",
           "-g", "30",
           "-c:v", "libx264", "-pix_fmt", "yuv420p", "-an"]  # fmt: skip
    if not rotate:
        subprocess.run([*cmd, str(path)], check=True, capture_output=True)
        return
    # Stored as recorded, with the display matrix a phone writes (ffmpeg counts counter-clockwise).
    raw = path.with_name("raw_" + path.name)
    subprocess.run([*cmd, str(raw)], check=True, capture_output=True)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-display_rotation:v:0", str(-rotate),
                    "-i", str(raw),
                    "-c", "copy", str(path)], check=True, capture_output=True)  # fmt: skip


def _create(client, headers, **over):
    body = {
        "client_project_id": "p1",
        "client_clip_id": "c1",
        "duration_seconds": 3.2,
        "video_bytes": 5_000_000,
        "out_w": 320,
        "out_h": 576,
        "strength": "natural",
        "consent": True,
    } | over
    return client.post("/api/v1/enhance-jobs", json=body, headers=headers)


def _run(client, alice, clip: Path) -> dict:
    r = _create(client, alice)
    assert r.status_code == 201, r.text
    job = r.json()
    put = client.put(job["upload_url"], content=clip.read_bytes())
    assert put.status_code == 204, put.text
    r = client.post(f"/api/v1/enhance-jobs/{job['id']}/start", headers=alice)
    assert r.status_code == 202, r.text
    return client.get(f"/api/v1/enhance-jobs/{job['id']}", headers=alice).json()


def test_sharpens_and_keeps_every_frame_at_its_moment(client, alice, demo, storage_root, tmp_path):
    clip = tmp_path / "clip.mp4"
    _vfr_clip(clip)
    job = _run(client, alice, clip)
    assert job["status"] == "completed", job
    assert job["is_demo"] is True and job["message"] == "Demo (not AI)"
    assert job["result_url"] and job["frames"] == 96
    out = tmp_path / "out.mp4"
    out.write_bytes(client.get(job["result_url"]).content)
    facts = ev.probe(out)
    assert (facts.width, facts.height) == (320, 576)
    want = [round(t - ev.first_pts(clip), 3) for t in ev.frame_times(clip)]  # relative to the first
    assert [round(t, 3) for t in ev.frame_times(out)] == want  # sound stays in sync
    # The upload (the user's picture) is gone; only the result stays, until it expires.
    assert not any(storage_root.rglob("upload.mp4"))


def test_consent_and_limits(client, alice, demo, monkeypatch):
    assert _create(client, alice, consent=False).status_code == 422
    assert _create(client, alice, out_w=3840, out_h=2160).status_code == 422  # above 2K
    assert _create(client, alice, out_w=321).status_code == 422
    assert _create(client, alice, duration_seconds=301).status_code == 413
    monkeypatch.setattr(settings, "max_enhance_minutes_per_day", 1)
    assert _create(client, alice, duration_seconds=50).status_code == 201
    r = _create(client, alice, duration_seconds=20)
    assert r.status_code == 429 and "Daily limit" in r.json()["detail"]


def test_two_at_a_time(client, alice, demo):
    assert _create(client, alice).status_code == 201
    assert _create(client, alice).status_code == 201
    assert _create(client, alice).status_code == 429


def test_not_offered_without_a_provider(client, alice, monkeypatch):
    monkeypatch.setattr(settings, "enhance_provider", "off")
    assert _create(client, alice).status_code == 503
    info = client.get("/api/v1/system/info").json()["enhance"]
    assert info["available"] is False


def test_system_info_tells_the_app(client, demo):
    info = client.get("/api/v1/system/info").json()["enhance"]
    assert info == {"available": True, "demo": True, "max_seconds": 300, "max_minutes_per_day": 20}


def test_upload_grant_is_single_use_and_private(client, alice, bob, demo, tmp_path):
    clip = tmp_path / "c.mp4"
    _vfr_clip(clip, seconds=1.0)
    job = _create(client, alice).json()
    assert client.put(job["upload_url"], content=clip.read_bytes()).status_code == 204
    assert client.put(job["upload_url"], content=clip.read_bytes()).status_code == 409
    assert client.get(f"/api/v1/enhance-jobs/{job['id']}", headers=bob).status_code == 404
    assert client.post(f"/api/v1/enhance-jobs/{job['id']}/start", headers=bob).status_code == 404


def test_start_needs_the_upload(client, alice, demo):
    job = _create(client, alice).json()
    r = client.post(f"/api/v1/enhance-jobs/{job['id']}/start", headers=alice)
    assert r.status_code == 409 and "Upload" in r.json()["detail"]


def test_unreadable_upload_fails_clearly_and_is_deleted(client, alice, demo, storage_root):
    job = _create(client, alice).json()
    client.put(job["upload_url"], content=b"not a video at all" * 100)
    client.post(f"/api/v1/enhance-jobs/{job['id']}/start", headers=alice)
    j = client.get(f"/api/v1/enhance-jobs/{job['id']}", headers=alice).json()
    assert j["status"] == "failed" and j["error_code"] == "INPUT_UNSUPPORTED"
    assert j["retryable"] is False
    assert not any(storage_root.rglob("upload.mp4"))


def test_above_1080p_is_refused(client, alice, demo, tmp_path):
    clip = tmp_path / "big.mp4"
    _vfr_clip(clip, w=1920, h=1088, seconds=0.5)
    j = _run(client, alice, clip)
    assert j["status"] == "failed" and "already sharp" in j["message"]


def test_rotated_phone_clip_comes_back_upright(client, alice, demo, tmp_path):
    clip = tmp_path / "rot.mp4"
    _vfr_clip(clip, w=288, h=160, seconds=1.0, rotate=90)  # stored landscape, shown portrait
    facts = ev.probe(clip)
    assert (facts.width, facts.height, facts.rotation) == (160, 288, 90)
    j = _run(client, alice, clip)
    assert j["status"] == "completed", j


def test_cancel_and_delete_remove_everything(client, alice, demo, storage_root, tmp_path):
    clip = tmp_path / "c.mp4"
    _vfr_clip(clip, seconds=1.0)
    job = _create(client, alice).json()
    client.put(job["upload_url"], content=clip.read_bytes())
    r = client.post(f"/api/v1/enhance-jobs/{job['id']}/cancel", headers=alice)
    assert r.json()["status"] == "cancelled"
    assert not any(storage_root.rglob("upload.mp4"))
    j = _run(client, alice, clip)
    assert client.delete(f"/api/v1/enhance-jobs/{j['id']}", headers=alice).status_code == 204
    assert not any(storage_root.rglob("result.mp4"))


def test_join_is_exact_across_pieces(tmp_path):
    clip = tmp_path / "c.mp4"
    _vfr_clip(clip, seconds=4.0)
    pieces = ev.split(clip, tmp_path / "p", 1.0)
    assert len(pieces) >= 3
    out = tmp_path / "joined.mp4"
    shift = ev.first_pts(pieces[0])
    n = ev.join(pieces, out, shift_s=shift)
    assert n == len(ev.frame_times(clip))
    # Relative to the first frame (players apply the file's own start offset).
    got, want = ev.frame_times(out), ev.frame_times(clip)
    assert [round(t - got[0], 4) for t in got] == [round(t - want[0], 4) for t in want]


def test_gpu_client_retries_a_cold_start_then_succeeds(monkeypatch, tmp_path):
    src, dst = tmp_path / "in.mp4", tmp_path / "out.mp4"
    src.write_bytes(b"x" * 1000)
    calls = []

    def fake_post(url, data, files, headers, timeout):
        calls.append((url, data, headers))
        if len(calls) < 3:
            return httpx.Response(503, headers={"Retry-After": "0"})
        return httpx.Response(200, content=b"\x00" * 500, headers={"X-Generation-Seconds": "12.5"})

    monkeypatch.setattr(enhance_ai.httpx, "post", fake_post)
    monkeypatch.setattr(enhance_ai.time, "sleep", lambda s: None)
    g = enhance_ai.GpuEnhancer("http://gpu:8100", "tok")
    assert g.enhance(src, dst, out_w=320, out_h=576, rotation=90, strength="strong") == 12.5
    assert dst.read_bytes() == b"\x00" * 500
    url, data, headers = calls[-1]
    assert url == "http://gpu:8100/v1/enhance" and headers["Authorization"] == "Bearer tok"
    assert data["rotation"] == "90" and data["denoise"] == "0.8"


def test_gpu_client_permanent_errors(monkeypatch, tmp_path):
    src = tmp_path / "in.mp4"
    src.write_bytes(b"x")
    monkeypatch.setattr(enhance_ai.httpx, "post", lambda *a, **k: httpx.Response(401))
    g = enhance_ai.GpuEnhancer("http://gpu:8100", "tok")
    with pytest.raises(ProviderError) as e:
        g.enhance(src, tmp_path / "o.mp4", out_w=64, out_h=64, rotation=0, strength="natural")
    assert e.value.code == "AI_NOT_CONFIGURED" and not e.value.retryable
    monkeypatch.setattr(enhance_ai.httpx, "post", lambda *a, **k: httpx.Response(422))
    with pytest.raises(ev.EnhanceInputError):
        g.enhance(src, tmp_path / "o.mp4", out_w=64, out_h=64, rotation=0, strength="natural")


def test_reaper_and_purge(client, alice, demo, session_factory, monkeypatch, storage_root):
    monkeypatch.setattr("app.db.base.SessionLocal", session_factory)
    job = _create(client, alice).json()
    with session_factory() as db:
        j = db.get(EnhanceJob, job["id"])
        j.status, j.updated_at = "running", datetime.now(UTC) - timedelta(hours=3)
        db.commit()
    assert maintenance.reap_stuck_jobs()["enhance_jobs"] == 1
    with session_factory() as db:
        j = db.get(EnhanceJob, job["id"])
        assert j.status == "failed" and j.error_code == "ENHANCE_TIMEOUT"
        j.expires_at = datetime.now(UTC) - timedelta(minutes=1)
        db.commit()
    assert maintenance.purge_expired()["enhance"] == 1
    with session_factory() as db:
        assert db.get(EnhanceJob, job["id"]) is None


def test_account_deletion_removes_jobs_and_files(
    client, alice, demo, session_factory, storage_root, tmp_path
):
    clip = tmp_path / "c.mp4"
    _vfr_clip(clip, seconds=1.0)
    j = _run(client, alice, clip)
    assert j["status"] == "completed"
    assert client.delete("/api/v1/account", headers=alice).status_code == 204
    with session_factory() as db:
        assert db.query(EnhanceJob).count() == 0
    assert not any(storage_root.rglob("result.mp4"))
