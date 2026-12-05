"""Audio-only clip analysis (architecture v2).

The phone keeps the project and the video. For each clip it sends only the audio:

1. POST /analysis-jobs             -> job + one-use signed upload URL for the audio
2. PUT  <upload_url>               -> audio bytes (48 kHz mono AAC, a few MB)
3. POST /analysis-jobs/{id}/start  -> queue analysis
4. GET  /analysis-jobs/{id}        -> status; when completed, the result and signed links
                                      to the cleaned voice files
5. POST /analysis-jobs/{id}/cancel -> stop it
"""

from __future__ import annotations

from datetime import UTC, datetime, timedelta
from typing import Any

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import update

from app.api.deps import CurrentUser, DbSession
from app.api.ratelimit import per_user
from app.config import settings
from app.db.base import rows_changed
from app.db.models import CLIP_JOB_ACTIVE, ClipJob, ClipJobStatus
from app.services.quota import enforce


def _minutes(seconds: int) -> str:
    m = max(1, seconds // 60)
    return f"{m} minute" if m == 1 else f"{m} minutes"


router = APIRouter(prefix="/analysis-jobs", tags=["clip analysis"])

# 15 minutes of 96 kbps AAC is ~11 MB; leave room for other encoders.
MAX_AUDIO_BYTES = 60 * 1024 * 1024
_ID = r"^[A-Za-z0-9_-]{1,64}$"
_LANG = r"^[A-Za-z]{2,3}([-_][A-Za-z0-9]{2,8})*$|^auto$|^hi-en$"
RESULT_LINK_TTL = 3600


class ClipJobCreate(BaseModel):
    client_project_id: str = Field(pattern=_ID)
    client_clip_id: str = Field(pattern=_ID)
    duration_seconds: float = Field(gt=0)
    audio_bytes: int = Field(gt=0, le=MAX_AUDIO_BYTES)
    language: str = Field(default="auto", max_length=16, pattern=_LANG)


class ClipJobOut(BaseModel):
    id: str
    client_project_id: str
    client_clip_id: str
    status: str
    stage: str | None
    progress: int
    message: str | None
    error_code: str | None
    retryable: bool
    upload_url: str | None = None
    result: dict[str, Any] | None = None
    clean_audio_url: str | None = None
    studio_audio_url: str | None = None
    expires_at: datetime


RETRYABLE_CODES = {
    "ANALYSIS_ERROR",
    "AI_UNAVAILABLE",
    "AI_TIMEOUT",
    "AI_FAILED",
    "AI_INVALID_OUTPUT",
    "VOICE_FAILED",
    "ANALYSIS_TIMEOUT",
}


def _out(job: ClipJob, *, upload_url: str | None = None) -> ClipJobOut:
    from app.storage.factory import get_storage

    done = job.status == ClipJobStatus.completed
    storage = get_storage()

    def link(key: str | None) -> str | None:
        return (
            storage.signed_url(key, RESULT_LINK_TTL)
            if done and key and storage.exists(key)
            else None
        )

    return ClipJobOut(
        id=job.id,
        client_project_id=job.client_project_id,
        client_clip_id=job.client_clip_id,
        status=job.status.value,
        stage=job.stage,
        progress=job.progress or 0,
        message=job.message,
        error_code=job.error_code,
        retryable=job.status == ClipJobStatus.failed and job.error_code in RETRYABLE_CODES,
        upload_url=upload_url,
        result=job.result if done else None,
        clean_audio_url=link(job.clean_key),
        studio_audio_url=link(job.studio_key),
        expires_at=job.expires_at,
    )


def _owned(db, job_id: str, owner_id: str) -> ClipJob:
    job = db.get(ClipJob, job_id)
    if job is None or job.owner_id != owner_id:
        raise HTTPException(404, "Analysis job not found")
    return job


@router.post(
    "", response_model=ClipJobOut, status_code=201, dependencies=[Depends(per_user("clips:create"))]
)
def create_clip_job(body: ClipJobCreate, current_user: CurrentUser, db: DbSession) -> ClipJobOut:
    from app.storage.factory import get_storage

    if body.duration_seconds > settings.max_video_duration_seconds:
        raise HTTPException(
            413, f"Clips can be up to {_minutes(settings.max_video_duration_seconds)} long."
        )
    enforce(
        db,
        ClipJob,
        current_user.id,
        active_statuses=(ClipJobStatus.uploaded, *CLIP_JOB_ACTIVE),
        max_active=settings.max_active_clip_jobs,
        max_per_day=settings.max_clip_jobs_per_day,
        what="clip analyses",
    )
    job = ClipJob(
        owner_id=current_user.id,
        client_project_id=body.client_project_id,
        client_clip_id=body.client_clip_id,
        language=body.language,
        declared_duration_seconds=body.duration_seconds,
        status=ClipJobStatus.awaiting_upload,
        expires_at=datetime.now(UTC) + timedelta(days=settings.default_media_retention_days),
    )
    db.add(job)
    db.flush()
    job.audio_key = f"clips/{current_user.id}/{job.id}/upload.m4a"
    db.commit()
    url = get_storage().signed_upload_url(
        job.audio_key, ttl_seconds=900, max_bytes=body.audio_bytes
    )
    return _out(job, upload_url=url)


@router.post("/{job_id}/start", response_model=ClipJobOut, status_code=202)
def start_clip_job(job_id: str, current_user: CurrentUser, db: DbSession) -> ClipJobOut:
    job = _owned(db, job_id, current_user.id)
    if job.status in CLIP_JOB_ACTIVE or job.status == ClipJobStatus.completed:
        return _out(job)  # idempotent
    if job.status == ClipJobStatus.failed:
        raise HTTPException(409, "This analysis failed. Start a new one for the clip.")
    if job.status != ClipJobStatus.uploaded:
        raise HTTPException(409, "Upload the audio first.")
    claimed = rows_changed(
        db.execute(
            update(ClipJob)
            .where(ClipJob.id == job.id, ClipJob.status == ClipJobStatus.uploaded)
            .values(status=ClipJobStatus.queued, stage="queued", progress=0)
        )
    )
    db.commit()
    if claimed != 1:  # a second tap or retry started it first: do not queue it twice
        db.refresh(job)
        return _out(job)
    try:
        from app.workers.clip_tasks import run_clip_analysis

        run_clip_analysis.apply_async(args=[job.id], task_id=job.id)
    except Exception as exc:
        job.status, job.error_code, job.message = (
            ClipJobStatus.failed,
            "ANALYSIS_ERROR",
            "Worker unavailable",
        )
        db.commit()
        raise HTTPException(503, "Background worker unavailable. Try again shortly.") from exc
    db.refresh(job)
    return _out(job)


@router.get("/{job_id}", response_model=ClipJobOut)
def get_clip_job(job_id: str, current_user: CurrentUser, db: DbSession) -> ClipJobOut:
    return _out(_owned(db, job_id, current_user.id))


@router.post("/{job_id}/cancel", response_model=ClipJobOut)
def cancel_clip_job(job_id: str, current_user: CurrentUser, db: DbSession) -> ClipJobOut:
    job = _owned(db, job_id, current_user.id)
    if job.status in (*CLIP_JOB_ACTIVE, ClipJobStatus.awaiting_upload, ClipJobStatus.uploaded):
        job.status, job.stage = ClipJobStatus.cancelled, "cancelled"
        db.commit()
    return _out(job)


@router.delete("/{job_id}", status_code=204)
def delete_clip_job(job_id: str, current_user: CurrentUser, db: DbSession) -> None:
    """Deletes the job, its result and any stored audio now (the user removed the clip)."""
    from app.storage.factory import get_storage

    job = _owned(db, job_id, current_user.id)
    get_storage().delete_prefix(f"clips/{job.owner_id}/{job.id}")
    db.delete(job)
    db.commit()
