"""AI voice and dubbing — /api/v1/voices and /api/v1/dub-jobs (docs/DUBBING.md).

Voice (your own only):
1. POST /voices {name, language}      -> voice + the consent sentence to read + upload URL
2. PUT  <upload_url>                   -> the recording (a few hundred KB)
3. POST /voices/{id}/verify            -> checked in the background: was the sentence said?
4. GET  /voices, GET /voices/{id}      -> status ready | failed (with the reason)
5. DELETE /voices/{id}                 -> the sample is deleted at once

Dub:
1. POST /dub-jobs {client_project_id, voice_id, target_language, clip_job_ids}
2. GET  /dub-jobs/{id}                 -> progress; when completed, per clip: a signed link to
                                          the clip-length dub track and the translated sentences
3. POST /dub-jobs/{id}/cancel
"""

from __future__ import annotations

from datetime import UTC, datetime, timedelta
from typing import Any

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from app.ai.dub import DUB_LANGUAGES
from app.api.deps import CurrentUser, DbSession
from app.api.ratelimit import per_user
from app.config import settings
from app.db.models import ClipJob, ClipJobStatus, DubJob, VoiceProfile
from app.services.quota import enforce
from app.services.voices import CONSENT_LANGUAGES, consent_text


def _minutes(seconds: int) -> str:
    m = max(1, seconds // 60)
    return f"{m} minute" if m == 1 else f"{m} minutes"


router = APIRouter(tags=["dubbing"])

MAX_RECORDING_BYTES = 8 * 1024 * 1024
LINK_TTL = 3600


def _storage():
    from app.storage.factory import get_storage

    return get_storage()


def _queue(task_name: str, ident: str) -> None:
    from app.workers import dub_tasks

    getattr(dub_tasks, task_name).apply_async(args=[ident], task_id=f"{task_name}:{ident}")


# ---------------------------------------------------------------- voices


class VoiceCreate(BaseModel):
    name: str = Field(min_length=1, max_length=60)
    language: str = Field(default="en", pattern="^(en|hi)$")
    recording_bytes: int = Field(gt=0, le=MAX_RECORDING_BYTES)


class VoiceOut(BaseModel):
    id: str
    name: str
    language: str
    status: str
    message: str | None
    error_code: str | None
    consent_text: str
    sample_seconds: float | None
    consented_at: datetime | None
    created_at: datetime
    upload_url: str | None = None


def _voice_out(v: VoiceProfile, upload_url: str | None = None) -> VoiceOut:
    return VoiceOut(
        id=v.id,
        name=v.name,
        language=v.language,
        status=v.status,
        message=v.message,
        error_code=v.error_code,
        consent_text=v.consent_text,
        sample_seconds=v.sample_seconds,
        consented_at=v.consented_at,
        created_at=v.created_at,
        upload_url=upload_url,
    )


def _own_voice(db, voice_id: str, owner_id: str) -> VoiceProfile:
    v = db.get(VoiceProfile, voice_id)
    if v is None or v.owner_id != owner_id:
        raise HTTPException(404, "Voice not found")
    return v


@router.post(
    "/voices",
    response_model=VoiceOut,
    status_code=201,
    dependencies=[Depends(per_user("voices:create"))],
)
def create_voice(body: VoiceCreate, current_user: CurrentUser, db: DbSession) -> VoiceOut:
    if body.language not in CONSENT_LANGUAGES:
        raise HTTPException(422, "Unsupported language")
    count = (
        db.query(VoiceProfile)
        .filter(
            VoiceProfile.owner_id == current_user.id,
            VoiceProfile.status.in_(("ready", "verifying")),  # unfinished tries do not count
        )
        .count()
    )
    if count >= settings.max_voices_per_user:
        raise HTTPException(
            409, f"You can keep up to {settings.max_voices_per_user} voices. Delete one first."
        )
    v = VoiceProfile(
        owner_id=current_user.id,
        name=body.name.strip(),
        language=body.language,
        consent_text=consent_text(body.language, body.name),
        status="awaiting_upload",
    )
    db.add(v)
    db.flush()
    v.upload_key = f"voices/{current_user.id}/{v.id}/upload.m4a"
    db.commit()
    url = _storage().signed_upload_url(
        v.upload_key, ttl_seconds=900, max_bytes=body.recording_bytes
    )
    return _voice_out(v, upload_url=url)


@router.post("/voices/{voice_id}/verify", response_model=VoiceOut, status_code=202)
def verify_voice(voice_id: str, current_user: CurrentUser, db: DbSession) -> VoiceOut:
    v = _own_voice(db, voice_id, current_user.id)
    if v.status in ("verifying", "ready"):
        return _voice_out(v)
    if v.status != "awaiting_upload" or not v.upload_key or not _storage().exists(v.upload_key):
        raise HTTPException(409, "Upload the recording first.")
    v.status, v.message = "verifying", "Checking your recording"
    db.commit()
    try:
        _queue("verify_voice", v.id)
    except Exception as exc:
        v.status, v.error_code, v.message = "failed", "VOICE_FAILED", "Worker unavailable"
        db.commit()
        raise HTTPException(503, "Background worker unavailable. Try again shortly.") from exc
    return _voice_out(v)


@router.get("/voices", response_model=list[VoiceOut])
def list_voices(current_user: CurrentUser, db: DbSession) -> list[VoiceOut]:
    rows = (
        db.query(VoiceProfile)
        .filter(VoiceProfile.owner_id == current_user.id)
        .order_by(VoiceProfile.created_at.desc())
        .all()
    )
    return [_voice_out(v) for v in rows]


@router.get("/voices/{voice_id}", response_model=VoiceOut)
def get_voice(voice_id: str, current_user: CurrentUser, db: DbSession) -> VoiceOut:
    return _voice_out(_own_voice(db, voice_id, current_user.id))


@router.delete("/voices/{voice_id}", status_code=204)
def delete_voice(voice_id: str, current_user: CurrentUser, db: DbSession) -> None:
    v = _own_voice(db, voice_id, current_user.id)
    _storage().delete_prefix(f"voices/{v.owner_id}/{v.id}")
    db.delete(v)
    db.commit()


# ---------------------------------------------------------------- dub jobs

_ID = r"^[A-Za-z0-9_-]{1,64}$"


class DubCreate(BaseModel):
    client_project_id: str = Field(pattern=_ID)
    voice_id: str = Field(max_length=36)
    target_language: str = Field(max_length=8)
    clip_job_ids: list[str] = Field(min_length=1, max_length=30)


class DubClipOut(BaseModel):
    clip_job_id: str
    audio_url: str | None
    segments: list[dict[str, Any]]


class DubJobOut(BaseModel):
    id: str
    client_project_id: str
    target_language: str
    status: str
    stage: str | None
    progress: int
    message: str | None
    error_code: str | None
    retryable: bool
    is_demo: bool = False
    clips: dict[str, DubClipOut] = {}
    expires_at: datetime


RETRYABLE = {"AI_UNAVAILABLE", "AI_TIMEOUT", "AI_FAILED", "AI_INVALID_OUTPUT", "DUB_FAILED"}


def _dub_out(job: DubJob) -> DubJobOut:
    storage = _storage()
    clips: dict[str, DubClipOut] = {}
    if job.status == "completed":
        for clip_id, c in ((job.result or {}).get("clips") or {}).items():
            key = c.get("audio_key")
            url = storage.signed_url(key, LINK_TTL) if key and storage.exists(key) else None
            clips[clip_id] = DubClipOut(
                clip_job_id=c["clip_job_id"], audio_url=url, segments=c.get("segments", [])
            )
    return DubJobOut(
        id=job.id,
        client_project_id=job.client_project_id,
        target_language=job.target_language,
        status=job.status,
        stage=job.stage,
        progress=job.progress or 0,
        message=job.message,
        error_code=job.error_code,
        retryable=job.status == "failed" and job.error_code in RETRYABLE,
        is_demo=bool((job.provenance or {}).get("is_demo")),
        clips=clips,
        expires_at=job.expires_at,
    )


@router.get("/dub-languages")
def dub_languages() -> list[dict[str, str]]:
    return [{"code": k, "name": v[0]} for k, v in DUB_LANGUAGES.items()]


@router.post(
    "/dub-jobs",
    response_model=DubJobOut,
    status_code=201,
    dependencies=[Depends(per_user("dubs:create"))],
)
def create_dub(body: DubCreate, current_user: CurrentUser, db: DbSession) -> DubJobOut:
    if body.target_language not in DUB_LANGUAGES:
        raise HTTPException(422, "This language is not available for dubbing.")
    voice = _own_voice(db, body.voice_id, current_user.id)
    if voice.status != "ready":
        raise HTTPException(409, "Your AI voice is not ready yet.")
    total = 0.0
    for jid in body.clip_job_ids:
        clip = db.get(ClipJob, jid)
        if (
            clip is None
            or clip.owner_id != current_user.id
            or clip.status != ClipJobStatus.completed
        ):
            raise HTTPException(409, "Analyse every clip before dubbing.")
        total += clip.declared_duration_seconds
    if total > settings.max_video_duration_seconds:
        raise HTTPException(
            413,
            f"Dubbing works on videos up to {_minutes(settings.max_video_duration_seconds)}.",
        )
    enforce(
        db,
        DubJob,
        current_user.id,
        active_statuses=("queued", "running"),
        max_active=settings.max_active_dubs,
        max_per_day=settings.max_dubs_per_day,
        what="dubs",
    )
    job = DubJob(
        owner_id=current_user.id,
        voice_id=voice.id,
        client_project_id=body.client_project_id,
        clip_job_ids=body.clip_job_ids,
        target_language=body.target_language,
        status="queued",
        stage="queued",
        progress=0,
        expires_at=datetime.now(UTC) + timedelta(days=settings.default_media_retention_days),
    )
    db.add(job)
    db.commit()
    try:
        _queue("run_dub", job.id)
    except Exception as exc:
        job.status, job.error_code, job.message = "failed", "DUB_FAILED", "Worker unavailable"
        db.commit()
        raise HTTPException(503, "Background worker unavailable. Try again shortly.") from exc
    db.refresh(job)
    return _dub_out(job)


def _own_dub(db, job_id: str, owner_id: str) -> DubJob:
    job = db.get(DubJob, job_id)
    if job is None or job.owner_id != owner_id:
        raise HTTPException(404, "Dub not found")
    return job


@router.get("/dub-jobs/{job_id}", response_model=DubJobOut)
def get_dub(job_id: str, current_user: CurrentUser, db: DbSession) -> DubJobOut:
    return _dub_out(_own_dub(db, job_id, current_user.id))


@router.post("/dub-jobs/{job_id}/cancel", response_model=DubJobOut)
def cancel_dub(job_id: str, current_user: CurrentUser, db: DbSession) -> DubJobOut:
    job = _own_dub(db, job_id, current_user.id)
    if job.status in ("queued", "running"):
        job.status, job.stage = "cancelled", "cancelled"
        db.commit()
    return _dub_out(job)
