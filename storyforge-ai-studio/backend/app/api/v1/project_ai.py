"""Editorial AI pass over a whole project (architecture v2).

POST /project-ai-jobs           {client_project_id, clip_job_ids (in clip order)} -> job
GET  /project-ai-jobs/{id}      -> status; when completed, timed suggestions
The transcripts come from the user's own finished clip jobs; no text is uploaded again.
"""

from __future__ import annotations

from datetime import UTC, datetime, timedelta
from typing import Any

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from app.api.deps import CurrentUser, DbSession
from app.api.ratelimit import per_user
from app.config import settings
from app.db.models import ClipJob, ClipJobStatus, ProjectAiJob
from app.services.quota import enforce
from app.services.spend import check_daily_cap

router = APIRouter(prefix="/project-ai-jobs", tags=["project ai"])

_ID = r"^[A-Za-z0-9_-]{1,64}$"
RETRYABLE = {"AI_UNAVAILABLE", "AI_TIMEOUT", "AI_FAILED", "AI_INVALID_OUTPUT", "ANALYSIS_ERROR"}


class ProjectAiCreate(BaseModel):
    client_project_id: str = Field(pattern=_ID)
    clip_job_ids: list[str] = Field(min_length=1, max_length=10)


class ProjectAiOut(BaseModel):
    id: str
    status: str
    stage: str | None
    progress: int
    message: str | None
    error_code: str | None
    retryable: bool
    result: dict[str, Any] | None = None
    provenance: dict[str, Any] | None = None


def _out(job: ProjectAiJob) -> ProjectAiOut:
    done = job.status == "completed"
    return ProjectAiOut(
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


@router.post(
    "",
    response_model=ProjectAiOut,
    status_code=202,
    dependencies=[Depends(per_user("analysis:enqueue"))],
)
def create_project_ai_job(
    body: ProjectAiCreate, current_user: CurrentUser, db: DbSession
) -> ProjectAiOut:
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
    check_daily_cap(db)
    enforce(
        db,
        ProjectAiJob,
        current_user.id,
        active_statuses=("queued", "running"),
        max_active=settings.max_active_project_ai,
        max_per_day=settings.max_project_ai_per_day,
        what="AI edits",
    )
    job = ProjectAiJob(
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
        from app.workers.clip_tasks import run_project_ai

        run_project_ai.apply_async(args=[job.id], task_id=job.id)
    except Exception as exc:
        job.status, job.error_code, job.message = "failed", "ANALYSIS_ERROR", "Worker unavailable"
        db.commit()
        raise HTTPException(503, "Background worker unavailable. Try again shortly.") from exc
    db.refresh(job)
    return _out(job)


@router.get("/{job_id}", response_model=ProjectAiOut)
def get_project_ai_job(job_id: str, current_user: CurrentUser, db: DbSession) -> ProjectAiOut:
    job = db.get(ProjectAiJob, job_id)
    if job is None or job.owner_id != current_user.id:
        raise HTTPException(404, "Project AI job not found")
    return _out(job)
