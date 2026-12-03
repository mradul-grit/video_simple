"""AI sharpening of a clip's picture (docs/ENHANCEMENT.md).

The phone keeps the project, the original and the sound. For one clip it sends only the video
track of the part the edit uses:

1. POST   /enhance-jobs              -> job + one-use signed upload URL (consent required)
2. PUT    <upload_url>               -> the video track (MP4, no sound)
3. POST   /enhance-jobs/{id}/start   -> queue it
4. GET    /enhance-jobs/{id}         -> status; when completed, a signed link to the result
5. POST   /enhance-jobs/{id}/cancel  -> stop it (between pieces)
6. DELETE /enhance-jobs/{id}         -> delete it and its files now
"""

from __future__ import annotations

from datetime import UTC, datetime, timedelta
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field, model_validator
from sqlalchemy import func, update

from app.api.deps import CurrentUser, DbSession
from app.api.ratelimit import per_user
from app.config import settings
from app.db.base import rows_changed
from app.db.models import EnhanceJob

router = APIRouter(prefix="/enhance-jobs", tags=["enhance"])

ACTIVE = ("uploaded", "queued", "running")
MAX_VIDEO_BYTES = 600 * 1024 * 1024
MAX_OUTPUT_PIXELS = 2560 * 1440
RESULT_LINK_TTL = 3600
RETRYABLE_CODES = {
    "AI_UNAVAILABLE",
    "AI_TIMEOUT",
    "AI_FAILED",
    "ENHANCE_FAILED",
    "ENHANCE_TIMEOUT",
    "UPLOAD_MISSING",
}
_ID = r"^[A-Za-z0-9_-]{1,64}$"


class EnhanceCreate(BaseModel):
    client_project_id: str = Field(pattern=_ID)
    client_clip_id: str = Field(pattern=_ID)
    duration_seconds: float = Field(gt=0)
    video_bytes: int = Field(gt=0, le=MAX_VIDEO_BYTES)
    out_w: int = Field(ge=64, le=2560)
    out_h: int = Field(ge=64, le=2560)
    strength: Literal["natural", "strong"] = "natural"
    # The user agreed to send this picture to StoryForge's server for processing.
    consent: bool

    @model_validator(mode="after")
    def _sizes(self) -> EnhanceCreate:
        if self.out_w % 2 or self.out_h % 2:
            raise ValueError("output size must be even")
        if self.out_w * self.out_h > MAX_OUTPUT_PIXELS:
            raise ValueError("output is larger than 2K")
        return self


class EnhanceOut(BaseModel):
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
    result_url: str | None = None
    result_bytes: int | None = None
    frames: int | None = None
    is_demo: bool = False
    expires_at: datetime


def _out(job: EnhanceJob, *, upload_url: str | None = None) -> EnhanceOut:
    from app.storage.factory import get_storage

    storage = get_storage()
    key = job.result_key if job.status == "completed" else None
    done = key is not None and storage.exists(key)
    return EnhanceOut(
        id=job.id,
        client_project_id=job.client_project_id,
        client_clip_id=job.client_clip_id,
        status=job.status,
        stage=job.stage,
        progress=job.progress or 0,
        message=job.message,
        error_code=job.error_code,
        retryable=job.status == "failed" and job.error_code in RETRYABLE_CODES,
        upload_url=upload_url,
        result_url=storage.signed_url(key, RESULT_LINK_TTL) if key is not None and done else None,
        result_bytes=job.result_bytes if done else None,
        frames=job.frames if done else None,
        is_demo=bool((job.provenance or {}).get("is_demo")),
        expires_at=job.expires_at,
    )


def _owned(db, job_id: str, owner_id: str) -> EnhanceJob:
    job = db.get(EnhanceJob, job_id)
    if job is None or job.owner_id != owner_id:
        raise HTTPException(404, "Sharpening job not found")
    return job


@router.post(
    "",
    response_model=EnhanceOut,
    status_code=201,
    dependencies=[Depends(per_user("enhance:create"))],
)
def create_enhance_job(body: EnhanceCreate, current_user: CurrentUser, db: DbSession) -> EnhanceOut:
    from app.storage.factory import get_storage

    if settings.enhance_provider not in ("gpu", "demo"):
        raise HTTPException(503, "AI sharpening is not offered on this server.")
    if not body.consent:
        raise HTTPException(422, "Agree to send the clip's picture for sharpening first.")
    if body.duration_seconds > settings.max_enhance_seconds:
        raise HTTPException(
            413,
            f"Clips can be sharpened up to {settings.max_enhance_seconds // 60} minutes at a time.",
        )
    active = (
        db.query(func.count(EnhanceJob.id))
        .filter(
            EnhanceJob.owner_id == current_user.id,
            EnhanceJob.status.in_(("awaiting_upload", *ACTIVE)),
        )
        .scalar()
        or 0
    )
    if active >= settings.max_active_enhances:
        raise HTTPException(
            429, "Wait for your other clips to finish sharpening.", headers={"Retry-After": "60"}
        )
    since = datetime.now(UTC) - timedelta(days=1)
    used = (
        db.query(func.coalesce(func.sum(EnhanceJob.declared_seconds), 0.0))
        .filter(
            EnhanceJob.owner_id == current_user.id,
            EnhanceJob.created_at >= since,
            EnhanceJob.status.notin_(("cancelled",)),
        )
        .scalar()
        or 0.0
    )
    if used + body.duration_seconds > settings.max_enhance_minutes_per_day * 60:
        left = max(0, int(settings.max_enhance_minutes_per_day * 60 - used))
        raise HTTPException(
            429,
            f"Daily limit: {settings.max_enhance_minutes_per_day} minutes of sharpening. "
            f"{left} s left today.",
            headers={"Retry-After": "3600"},
        )
    now = datetime.now(UTC)
    job = EnhanceJob(
        owner_id=current_user.id,
        client_project_id=body.client_project_id,
        client_clip_id=body.client_clip_id,
        declared_seconds=body.duration_seconds,
        out_w=body.out_w,
        out_h=body.out_h,
        strength=body.strength,
        status="awaiting_upload",
        consented_at=now,
        expires_at=now + timedelta(hours=settings.enhance_result_hours),
    )
    db.add(job)
    db.flush()
    job.upload_key = f"enhance/{current_user.id}/{job.id}/upload.mp4"
    db.commit()
    url = get_storage().signed_upload_url(
        job.upload_key, ttl_seconds=1800, max_bytes=body.video_bytes
    )
    return _out(job, upload_url=url)


@router.post("/{job_id}/start", response_model=EnhanceOut, status_code=202)
def start_enhance_job(job_id: str, current_user: CurrentUser, db: DbSession) -> EnhanceOut:
    job = _owned(db, job_id, current_user.id)
    if job.status in ("queued", "running", "completed"):
        return _out(job)  # idempotent
    if job.status != "uploaded":
        raise HTTPException(
            409,
            "Upload the video first." if job.status == "awaiting_upload" else "Start a new one.",
        )
    claimed = rows_changed(
        db.execute(
            update(EnhanceJob)
            .where(EnhanceJob.id == job.id, EnhanceJob.status == "uploaded")
            .values(status="queued", stage="queued", progress=1, message="Waiting for a GPU")
        )
    )
    db.commit()
    if claimed != 1:
        db.refresh(job)
        return _out(job)
    try:
        from app.workers.enhance_tasks import run_enhance

        run_enhance.apply_async(args=[job.id], task_id=job.id)
    except Exception as exc:
        job.status, job.error_code, job.message = "failed", "AI_UNAVAILABLE", "Worker unavailable"
        db.commit()
        raise HTTPException(503, "Background worker unavailable. Try again shortly.") from exc
    db.refresh(job)
    return _out(job)


@router.get("/{job_id}", response_model=EnhanceOut)
def get_enhance_job(job_id: str, current_user: CurrentUser, db: DbSession) -> EnhanceOut:
    return _out(_owned(db, job_id, current_user.id))


@router.post("/{job_id}/cancel", response_model=EnhanceOut)
def cancel_enhance_job(job_id: str, current_user: CurrentUser, db: DbSession) -> EnhanceOut:
    from app.storage.factory import get_storage

    job = _owned(db, job_id, current_user.id)
    if job.status in ("awaiting_upload", *ACTIVE):
        job.status, job.stage, job.message = "cancelled", "cancelled", "Cancelled"
        db.commit()
        if job.upload_key:
            get_storage().delete_object(job.upload_key)
    return _out(job)


@router.delete("/{job_id}", status_code=204)
def delete_enhance_job(job_id: str, current_user: CurrentUser, db: DbSession) -> None:
    from app.storage.factory import get_storage

    job = _owned(db, job_id, current_user.id)
    get_storage().delete_prefix(f"enhance/{job.owner_id}/{job.id}")
    db.delete(job)
    db.commit()
