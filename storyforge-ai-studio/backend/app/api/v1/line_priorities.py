"""Line_Priorities for the "match a reference" Structure dimension.

POST /line-priorities-jobs        {client_project_id, clip_job_ids (in clip order)} -> job
GET  /line-priorities-jobs/{id}   -> status; when completed, {"version": 1, "priorities": {...}}
The transcript comes from the user's own finished clip jobs; no text is uploaded again.

Order of checks on POST: ownership and finished clips, the server-wide daily spend cap
(AI_DAILY_CAP), the user's own quota bucket (max_line_priorities_per_day, per UTC day), then
queue back-pressure (AI_BUSY). Refusals and accepted requests are logged as
`line_priorities.metric` lines (Req 21.10).
"""

from __future__ import annotations

import logging
import math
from datetime import UTC, datetime, timedelta
from typing import Any

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import func
from sqlalchemy.orm import Session

from app.api.deps import CurrentUser, DbSession
from app.api.ratelimit import per_user
from app.config import settings
from app.db.models import ClipJob, ClipJobStatus, LinePriorityJob
from app.services.quota import enforce
from app.services.spend import check_daily_cap, todays_estimated_spend

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/line-priorities-jobs", tags=["line priorities"])

_ID = r"^[A-Za-z0-9_-]{1,64}$"
RETRYABLE = {"AI_UNAVAILABLE", "AI_TIMEOUT", "AI_FAILED", "AI_INVALID_OUTPUT", "ANALYSIS_ERROR"}
ACTIVE = ("queued", "running")


class LinePrioritiesCreate(BaseModel):
    client_project_id: str = Field(pattern=_ID)
    clip_job_ids: list[str] = Field(min_length=1, max_length=10)


class LinePrioritiesOut(BaseModel):
    id: str
    status: str
    stage: str | None
    progress: int
    message: str | None
    error_code: str | None
    retryable: bool
    result: dict[str, Any] | None = None
    provenance: dict[str, Any] | None = None


def _out(job: LinePriorityJob) -> LinePrioritiesOut:
    done = job.status == "completed"
    return LinePrioritiesOut(
        id=job.id,
        status=job.status,
        stage=job.stage,
        progress=job.progress or 0,
        message=job.message,
        error_code=job.error_code,
        retryable=job.status == "failed" and job.error_code in RETRYABLE,
        result=job.result if done else None,
        provenance=job.provenance if done else None,
    )


def estimated_wait_seconds(db: Session) -> tuple[int, float]:
    """(jobs ahead, estimated wait in seconds) from the database, so every API worker agrees.

    Jobs ahead = all users' line-priority jobs still queued or running.
    """
    ahead = (
        db.query(func.count(LinePriorityJob.id)).filter(LinePriorityJob.status.in_(ACTIVE)).scalar()
        or 0
    )
    return ahead, ahead * settings.line_priorities_seconds_per_job


def check_not_busy(db: Session) -> float:
    """Raise 429 AI_BUSY when the estimated wait is over the limit; else return the estimate."""
    ahead, wait = estimated_wait_seconds(db)
    if wait > settings.line_priorities_busy_wait_seconds:
        retry_after = max(1, math.ceil(wait))
        logger.warning(
            "line_priorities.metric event=refused reason=AI_BUSY ahead=%d wait_s=%.1f", ahead, wait
        )
        raise HTTPException(
            429,
            detail={
                "message": f"The AI is busy right now. Try again in {retry_after} seconds.",
                "code": "AI_BUSY",
                "retryable": True,
                "retry_after_seconds": retry_after,
            },
            headers={"Retry-After": str(retry_after)},
        )
    return wait


@router.post(
    "",
    response_model=LinePrioritiesOut,
    status_code=202,
    dependencies=[Depends(per_user("line-priorities:enqueue"))],
)
def create_line_priorities_job(
    body: LinePrioritiesCreate, current_user: CurrentUser, db: DbSession
) -> LinePrioritiesOut:
    jobs = db.query(ClipJob).filter(ClipJob.id.in_(body.clip_job_ids)).all()
    by_id = {j.id: j for j in jobs}
    for jid in body.clip_job_ids:
        j = by_id.get(jid)
        if (
            j is None
            or j.owner_id != current_user.id
            or j.client_project_id != body.client_project_id
        ):
            raise HTTPException(404, "Clip analysis not found")
        if j.status != ClipJobStatus.completed or not j.result:
            raise HTTPException(409, "Every clip must finish its analysis first.")
    try:
        check_daily_cap(db)
        enforce(
            db,
            LinePriorityJob,
            current_user.id,
            active_statuses=ACTIVE,
            max_active=settings.max_active_line_priorities,
            max_per_day=settings.max_line_priorities_per_day,
            what="style matches",
            utc_day=True,
        )
    except HTTPException as exc:
        code = exc.detail.get("code") if isinstance(exc.detail, dict) else "LIMIT"
        logger.warning("line_priorities.metric event=refused reason=%s", code)
        raise
    wait = check_not_busy(db)
    job = LinePriorityJob(
        owner_id=current_user.id,
        client_project_id=body.client_project_id,
        clip_job_ids=body.clip_job_ids,
        status="queued",
        stage="queued",
        expires_at=datetime.now(UTC) + timedelta(days=settings.default_media_retention_days),
    )
    db.add(job)
    db.commit()
    try:
        from app.workers.clip_tasks import run_line_priorities

        run_line_priorities.apply_async(args=[job.id], task_id=job.id)
    except Exception as exc:
        job.status, job.error_code, job.message = "failed", "ANALYSIS_ERROR", "Worker unavailable"
        db.commit()
        raise HTTPException(503, "Background worker unavailable. Try again shortly.") from exc
    logger.info(
        "line_priorities.metric event=accepted wait_estimate_s=%.1f spend_today_usd=%.4f",
        wait,
        todays_estimated_spend(db),
    )
    db.refresh(job)
    return _out(job)


@router.get("/{job_id}", response_model=LinePrioritiesOut)
def get_line_priorities_job(
    job_id: str, current_user: CurrentUser, db: DbSession
) -> LinePrioritiesOut:
    job = db.get(LinePriorityJob, job_id)
    if job is None or job.owner_id != current_user.id:
        raise HTTPException(404, "Line priorities job not found")
    return _out(job)
