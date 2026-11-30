"""AI voice and dubbing: consent, timing, the pipeline and the API."""

from __future__ import annotations

import shutil
import subprocess
import wave
from datetime import UTC, datetime, timedelta
from pathlib import Path
from types import SimpleNamespace

import pytest

from app.ai import dub
from app.ai.base import ProviderError
from app.config import settings
from app.db.models import ClipJob, ClipJobStatus, DubJob, User, VoiceProfile
from app.services import dubbing, voices

needs_ffmpeg = pytest.mark.skipif(shutil.which("ffmpeg") is None, reason="ffmpeg not installed")


def tone(seconds: float, freq: int = 440) -> bytes:
    return subprocess.run(
        [
            "ffmpeg",
            "-v",
            "error",
            "-f",
            "lavfi",
            "-i",
            f"sine=frequency={freq}:duration={seconds}",
            "-ac",
            "1",
            "-ar",
            "24000",
            "-f",
            "wav",
            "-",
        ],
        capture_output=True,
        check=True,
    ).stdout


def seconds_of(path: Path) -> float:
    r = subprocess.run(
        ["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
        capture_output=True,
        text=True,
    )
    return float(r.stdout)


# ---------------------------------------------------------------- consent


def test_consent_sentence_names_the_person():
    assert voices.consent_text("en", "Priya").startswith(
        "My name is Priya. I agree that StoryForge"
    )
    assert "मेरा नाम Priya है" in voices.consent_text("hi", "Priya")


@pytest.mark.parametrize(
    ("heard", "ok"),
    [
        (
            "My name is Priya. I agree that StoryForge may create an AI version of my voice, "
            "to dub videos that I make myself.",
            True,
        ),
        (
            "my name is pria i agree that story forge may create an a i version of my voice "
            "to dub videos that i make myself",
            True,
        ),  # ASR slips and a misheard name
        ("Hello everyone, welcome to my channel, today we talk about tea.", False),
        ("", False),
    ],
)
def test_consent_must_actually_be_said(heard, ok):
    assert (voices.consent_score(heard, "en") >= voices.CONSENT_THRESHOLD) is ok


def test_hindi_consent_is_checked_in_devanagari():
    heard = (
        "मेरा नाम प्रिया है। मेरी सहमति है कि स्टोरीफोर्ज मेरी आवाज़ का AI रूप बनाए, "
        "सिर्फ़ मेरे अपने वीडियो डब करने के लिए।"
    )
    assert voices.consent_score(heard, "hi") >= voices.CONSENT_THRESHOLD


@needs_ffmpeg
def test_sample_is_trimmed_levelled_and_too_short_is_refused(tmp_path):
    src = tmp_path / "rec.wav"
    src.write_bytes(tone(6))
    assert voices.prepare_sample(src, tmp_path / "s.wav") == pytest.approx(6, abs=0.3)
    with wave.open(str(tmp_path / "s.wav")) as w:
        assert (w.getnchannels(), w.getframerate()) == (1, 24000)
    short = tmp_path / "short.wav"
    short.write_bytes(tone(2))
    with pytest.raises(voices.SampleError, match="too short"):
        voices.prepare_sample(short, tmp_path / "s2.wav")


# ---------------------------------------------------------------- timing


def test_long_sentences_are_split_and_slots_end_before_the_next_sentence():
    long = " ".join(["word"] * 200)  # ~1,000 characters
    result = {
        "segments": [
            {"start": 0, "end": 10, "text": long},
            {"start": 12, "end": 14, "text": "Short one."},
        ]
    }
    s = dubbing.sentences("c1", result, first_index=5)
    assert [x.index for x in s] == [5, 6, 7]
    assert all(len(x.text) <= dubbing.MAX_LINE_CHARS for x in s)
    room = dubbing.slots(s, clip_duration=20)
    assert room[5] == (0, pytest.approx(5 - dubbing.GAP_S))
    assert room[6][0] + room[6][1] == pytest.approx(12 - dubbing.GAP_S)
    assert room[7] == (12, 8)  # the last sentence may use the rest of the clip


@needs_ffmpeg
def test_fitting_speeds_up_at_most_1_3x_then_trims():
    samples, tempo = dubbing.fit(tone(2.0), available=3.0)
    assert tempo == 1.0 and len(samples) / dubbing.RATE == pytest.approx(2.0, abs=0.02)
    samples, tempo = dubbing.fit(tone(2.4), available=2.0)
    assert tempo == pytest.approx(1.2, abs=0.01)
    assert len(samples) / dubbing.RATE == pytest.approx(2.0, abs=0.03)
    samples, tempo = dubbing.fit(tone(4.0), available=2.0)
    assert tempo == dubbing.MAX_SPEEDUP
    assert len(samples) / dubbing.RATE == pytest.approx(2.0, abs=0.01)
    assert samples[-1] == 0  # faded out, no click


@needs_ffmpeg
def test_mix_places_each_line_at_its_time_in_a_clip_length_track(tmp_path):
    a, _ = dubbing.fit(tone(1.0), 2.0)
    b, _ = dubbing.fit(tone(1.0, 880), 2.0)
    out = tmp_path / "dub.m4a"
    dubbing.mix([(0.5, a), (4.0, b)], clip_duration=7.0, out_path=out)
    assert seconds_of(out) == pytest.approx(7.0, abs=0.06)
    pcm = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(out), "-ac", "1", "-ar", "8000", "-f", "s16le", "-"],
        capture_output=True,
        check=True,
    ).stdout
    from array import array

    s = array("h")
    s.frombytes(pcm[: len(pcm) // 2 * 2])

    def loud(t0, t1):
        return max(abs(v) for v in s[int(t0 * 8000) : int(t1 * 8000)])

    assert loud(0.0, 0.4) < 200 and loud(0.7, 1.3) > 2000
    assert loud(2.0, 3.8) < 200 and loud(4.2, 4.8) > 2000


@needs_ffmpeg
def test_run_on_speech_past_the_text_is_cut_before_fitting():
    # A 2 s line that the model kept talking through for 6 s.
    limit = dubbing.natural_limit("Hola a todos, hoy vamos.", 15.0)
    assert 2.5 < limit < 4.0
    samples, tempo = dubbing.fit(tone(6.0), available=10.0, natural=limit)
    assert tempo == 1.0
    assert len(samples) / dubbing.RATE == pytest.approx(limit, abs=0.02)
    assert samples[-1] == 0


@needs_ffmpeg
def test_words_added_after_a_pause_are_cut():
    gap = subprocess.run(
        [
            "ffmpeg",
            "-v",
            "error",
            "-f",
            "lavfi",
            "-i",
            "anullsrc=r=24000:cl=mono",
            "-t",
            "0.5",
            "-f",
            "wav",
            "-",
        ],
        capture_output=True,
        check=True,
    ).stdout
    line, _ = dubbing.fit(tone(1.0), 10)
    pause, _ = dubbing.fit(gap, 10)
    extra, _ = dubbing.fit(tone(1.2, 660), 10)
    run_on = line + pause + extra  # the line, a pause, then invented words
    cut = dubbing.trim_run_on(run_on, expected=1.0)
    assert len(cut) / dubbing.RATE == pytest.approx(1.04, abs=0.03)
    # A pause early in the line (before 60% of it) is part of the line and stays.
    early = dubbing.trim_run_on(line[: dubbing.RATE // 4] + pause + line, expected=1.5)
    assert len(early) == dubbing.RATE // 4 + len(pause) + len(line)


# ---------------------------------------------------------------- providers


def test_translation_keeps_every_line_and_rejects_incomplete_answers():
    lines = [dub.Line(i, f"line {i}", 2.0) for i in range(20)]
    got = dub.parse_translation(
        {"lines": [{"i": i, "text": f"  linea   {i} "} for i in range(20)]}, lines
    )
    assert got[3] == "linea 3"
    with pytest.raises(ProviderError):
        dub.parse_translation({"lines": [{"i": 0, "text": "x"}]}, lines)


def test_translation_prompt_gives_each_line_a_length_budget():
    p = dub.translation_prompt([dub.Line(0, "Hello there", 2.0)], "en", "hi")
    assert "TARGET language: Hindi" in p and '"max_chars": 26' in p


def test_providers_follow_settings_and_never_fall_back_silently():
    s = SimpleNamespace(
        dub_provider="gpu",
        dub_gpu_url="",
        dub_gpu_token="",
        dub_gpu_timeout_seconds=5,
        dub_translator="",
        gemini_api_key="",
        gemini_model="m",
    )
    with pytest.raises(ProviderError, match="not set up"):
        dub.get_dub_voice(s)
    assert isinstance(dub.get_translator(s), dub.DemoTranslator)
    s.gemini_api_key = "k"
    assert isinstance(dub.get_translator(s), dub.GeminiTranslator)


# ---------------------------------------------------------------- pipeline and API


@pytest.fixture()
def queued(monkeypatch):
    """Run background tasks inline instead of through Celery."""
    from app.api.v1 import dubbing as api

    calls: list[tuple[str, str]] = []
    monkeypatch.setattr(api, "_queue", lambda name, ident: calls.append((name, ident)))
    return calls


def _user_id(session_factory, email="alice@example.com") -> str:
    with session_factory() as db:
        return db.query(User).filter(User.email == email).one().id


def _ready_voice(session_factory, storage_root, owner: str) -> str:
    with session_factory() as db:
        v = VoiceProfile(
            owner_id=owner,
            name="Alice",
            language="en",
            status="ready",
            consent_text=voices.consent_text("en", "Alice"),
            consented_at=datetime.now(UTC),
        )
        db.add(v)
        db.flush()
        v.sample_key = f"voices/{owner}/{v.id}/sample.wav"
        path = storage_root / v.sample_key
        path.parent.mkdir(parents=True)
        path.write_bytes(tone(5))
        db.commit()
        return v.id


def _analysed_clip(
    session_factory, owner: str, clip_id: str, segments: list[dict], duration=8.0
) -> str:
    with session_factory() as db:
        c = ClipJob(
            owner_id=owner,
            client_project_id="p1",
            client_clip_id=clip_id,
            declared_duration_seconds=duration,
            status=ClipJobStatus.completed,
            expires_at=datetime.now(UTC) + timedelta(days=7),
            result={"duration_s": duration, "language": "en", "segments": segments},
        )
        db.add(c)
        db.commit()
        return c.id


def test_voice_creation_asks_for_the_consent_sentence_and_needs_the_recording(
    client, alice, queued
):
    r = client.post(
        "/api/v1/voices",
        json={"name": "Alice", "language": "en", "recording_bytes": 200_000},
        headers=alice,
    )
    assert r.status_code == 201, r.text
    v = r.json()
    assert v["status"] == "awaiting_upload" and v["upload_url"]
    assert v["consent_text"].startswith("My name is Alice.")
    r = client.post(f"/api/v1/voices/{v['id']}/verify", headers=alice)
    assert r.status_code == 409 and "Upload the recording" in r.json()["detail"]
    assert queued == []


@needs_ffmpeg
def test_verification_accepts_the_consent_and_refuses_anything_else(
    client, alice, session_factory, storage_root, queued, monkeypatch
):
    from app.workers import dub_tasks, tasks

    heard = {"text": ""}
    monkeypatch.setattr(
        tasks, "_transcribe", lambda *a, **k: SimpleNamespace(segments=[{"text": heard["text"]}])
    )
    ids = []
    for _ in range(2):
        v = client.post(
            "/api/v1/voices", json={"name": "Alice", "recording_bytes": 100_000}, headers=alice
        ).json()
        owner = _user_id(session_factory)
        (storage_root / f"voices/{owner}/{v['id']}").mkdir(parents=True)
        (storage_root / f"voices/{owner}/{v['id']}/upload.m4a").write_bytes(tone(7))
        assert client.post(f"/api/v1/voices/{v['id']}/verify", headers=alice).status_code == 202
        ids.append(v["id"])

    heard["text"] = voices.consent_text("en", "Alice")
    assert dub_tasks.verify_voice.run(ids[0])["status"] == "ready"
    heard["text"] = "Subscribe to my channel for more videos about cooking."
    assert dub_tasks.verify_voice.run(ids[1])["status"] == "failed"

    good, bad = (client.get(f"/api/v1/voices/{i}", headers=alice).json() for i in ids)
    assert good["status"] == "ready" and good["consented_at"] and good["sample_seconds"] > 5
    assert bad["status"] == "failed" and bad["error_code"] == "CONSENT_NOT_HEARD"
    owner = _user_id(session_factory)
    assert not (storage_root / f"voices/{owner}/{ids[0]}/upload.m4a").exists(), (
        "raw upload is never kept"
    )
    assert (storage_root / f"voices/{owner}/{ids[0]}/sample.wav").exists()
    assert not (storage_root / f"voices/{owner}/{ids[1]}").exists(), (
        "a refused recording is deleted"
    )

    assert client.delete(f"/api/v1/voices/{ids[0]}", headers=alice).status_code == 204
    assert not (storage_root / f"voices/{owner}/{ids[0]}").exists()


@needs_ffmpeg
def test_dub_job_translates_speaks_and_returns_clip_length_tracks(
    client, alice, session_factory, storage_root, queued, monkeypatch
):
    from app.workers import dub_tasks

    monkeypatch.setattr(settings, "dub_provider", "mock")
    monkeypatch.setattr(settings, "dub_translator", "mock")
    client.get("/api/v1/projects", headers=alice)
    owner = _user_id(session_factory)
    voice = _ready_voice(session_factory, storage_root, owner)
    c1 = _analysed_clip(
        session_factory,
        owner,
        "clipA",
        [
            {"start": 0.5, "end": 2.0, "text": "Hello there."},
            {"start": 3.0, "end": 5.0, "text": "Welcome back."},
        ],
    )
    c2 = _analysed_clip(
        session_factory, owner, "clipB", [{"start": 1.0, "end": 3.0, "text": "Bye now."}], 5.0
    )

    r = client.post(
        "/api/v1/dub-jobs",
        json={
            "client_project_id": "p1",
            "voice_id": voice,
            "target_language": "es",
            "clip_job_ids": [c1, c2],
        },
        headers=alice,
    )
    assert r.status_code == 201, r.text
    job_id = r.json()["id"]
    assert queued == [("run_dub", job_id)]
    assert dub_tasks.run_dub.run(job_id)["status"] == "completed"

    body = client.get(f"/api/v1/dub-jobs/{job_id}", headers=alice).json()
    assert body["status"] == "completed" and body["is_demo"] is True
    a = body["clips"]["clipA"]
    assert a["audio_url"] and [s["text"] for s in a["segments"]] == [
        "[DEMO es] Hello there.",
        "[DEMO es] Welcome back.",
    ]
    assert a["segments"][0]["start"] == 0.5
    with session_factory() as db:
        key = db.get(DubJob, job_id).result["clips"]["clipA"]["audio_key"]
    assert key.startswith(f"clips/{owner}/{c1}/dub/")
    assert seconds_of(storage_root / key) == pytest.approx(8.0, abs=0.06)


def test_dubbing_needs_a_ready_voice_and_analysed_clips(
    client, alice, bob, session_factory, storage_root, queued
):
    client.get("/api/v1/projects", headers=alice)
    owner = _user_id(session_factory)
    voice = _ready_voice(session_factory, storage_root, owner)
    clip = _analysed_clip(session_factory, owner, "c", [{"start": 0, "end": 1, "text": "Hi"}])
    body = {
        "client_project_id": "p1",
        "voice_id": voice,
        "target_language": "hi",
        "clip_job_ids": [clip],
    }
    assert (
        client.post(
            "/api/v1/dub-jobs", json={**body, "target_language": "xx"}, headers=alice
        ).status_code
        == 422
    )
    assert client.post("/api/v1/dub-jobs", json=body, headers=bob).status_code == 404, (
        "not bob's voice"
    )
    with session_factory() as db:
        db.get(ClipJob, clip).status = ClipJobStatus.running
        db.commit()
    assert client.post("/api/v1/dub-jobs", json=body, headers=alice).status_code == 409


def test_deleting_the_account_removes_voices_and_dubs(
    client, alice, session_factory, storage_root, queued
):
    client.get("/api/v1/projects", headers=alice)
    owner = _user_id(session_factory)
    _ready_voice(session_factory, storage_root, owner)
    assert client.delete("/api/v1/account", headers=alice).status_code == 204
    assert not (storage_root / f"voices/{owner}").exists()
    with session_factory() as db:
        assert db.query(VoiceProfile).count() == 0


def test_languages_list_has_hindi_english_spanish(client):
    codes = {x["code"] for x in client.get("/api/v1/dub-languages").json()}
    assert {"hi", "en", "es"} <= codes
