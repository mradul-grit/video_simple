"""Housekeeping that keeps the system honest at scale (docs/ENGINEERING.md).

reap_stuck_jobs (every 5 min): a job that has been queued or running far longer than any real
run is failed with a clear message instead of staying "running" for ever (worker killed for
memory, task lost on a Redis restart, dropped message). The app then offers Retry.

purge_expired (hourly): deletes expired rows and their files for every job table, abandoned
voice recordings and half-written upload files.

heartbeat (every minute): proves the workers and the scheduler are alive (see /health/internal).
"""

from __future__ import annotations

import logging
import time
from datetime import UTC, datetime, timedelta
from pathlib import Path

from app.workers.celery_app import celery_app

logger = logging.getLogger(__name__)

HEARTBEAT_KEY = "sf:heartbeat"
FEEDBACK_KEEP_DAYS = 180


@celery_app.task(name="app.workers.maintenance.heartbeat")
def heartbeat() -> dict:
    from redis import Redis

    from app.config import settings

    try:
        Redis.from_url(settings.redis_url, socket_timeout=2).set(
            HEARTBEAT_KEY, str(time.time()), ex=600
        )
    except Exception:
        logger.warning("heartbeat could not reach redis")
    return {"ok": True}


@celery_app.task(name="app.workers.maintenance.reap_stuck_jobs")
def reap_stuck_jobs() -> dict:
    from app.config import settings
    from app.db.base import SessionLocal
    from app.db.models import (
        CLIP_JOB_ACTIVE,
        ClipJob,
        ClipJobStatus,
        DubJob,
        EnhanceJob,
        LinePriorityJob,
        ProjectAiJob,
        VoiceProfile,
    )

    now = datetime.now(UTC)
    reaped = {
        "clip_jobs": 0,
        "project_ai_jobs": 0,
        "line_priority_jobs": 0,
        "dub_jobs": 0,
        "voices": 0,
        "enhance_jobs": 0,
    }
    db = SessionLocal()
    try:
        cutoff = now - timedelta(minutes=settings.stuck_clip_job_minutes)
        for job in db.query(ClipJob).filter(
            ClipJob.status.in_(CLIP_JOB_ACTIVE), ClipJob.updated_at < cutoff
        ):
            job.status, job.error_code = ClipJobStatus.failed, "ANALYSIS_TIMEOUT"
            job.message = "Analysis took too long and was stopped. Try again."
            reaped["clip_jobs"] += 1
        cutoff = now - timedelta(minutes=settings.stuck_project_ai_minutes)
        for ai in db.query(ProjectAiJob).filter(
            ProjectAiJob.status.in_(("queued", "running")), ProjectAiJob.updated_at < cutoff
        ):
            ai.status, ai.error_code = "failed", "ANALYSIS_ERROR"
            ai.message = "AI editing took too long and was stopped. Try again."
            reaped["project_ai_jobs"] += 1
        cutoff = now - timedelta(minutes=settings.stuck_line_priorities_minutes)
        for lp in db.query(LinePriorityJob).filter(
            LinePriorityJob.status.in_(("queued", "running")), LinePriorityJob.updated_at < cutoff
        ):
            lp.status, lp.error_code = "failed", "ANALYSIS_ERROR"
            lp.message = "Ranking the lines took too long and was stopped. Try again."
            reaped["line_priority_jobs"] += 1
        cutoff = now - timedelta(minutes=settings.stuck_dub_minutes)
        for dub in db.query(DubJob).filter(
            DubJob.status.in_(("queued", "running")), DubJob.updated_at < cutoff
        ):
            dub.status, dub.error_code = "failed", "DUB_FAILED"
            dub.message = "Dubbing took too long and was stopped. Try again."
            reaped["dub_jobs"] += 1
        cutoff = now - timedelta(minutes=settings.stuck_enhance_minutes)
        for e in db.query(EnhanceJob).filter(
            EnhanceJob.status.in_(("queued", "running")), EnhanceJob.updated_at < cutoff
        ):
            e.status, e.error_code = "failed", "ENHANCE_TIMEOUT"
            e.message = "Sharpening took too long and was stopped. Try again."
            reaped["enhance_jobs"] += 1
        cutoff = now - timedelta(minutes=settings.stuck_voice_minutes)
        for v in db.query(VoiceProfile).filter(
            VoiceProfile.status == "verifying", VoiceProfile.updated_at < cutoff
        ):
            v.status, v.error_code = "failed", "VOICE_FAILED"
            v.message = "Checking your recording took too long. Record it again."
            reaped["voices"] += 1
        db.commit()
    finally:
        db.close()
    if any(reaped.values()):
        logger.warning("reaped stuck jobs: %s", reaped)
    return reaped


@celery_app.task(name="app.workers.maintenance.purge_expired")
def purge_expired() -> dict:
    from app.db.base import SessionLocal
    from app.db.models import (
        DubJob,
        EnhanceJob,
        Feedback,
        LinePriorityJob,
        ProjectAiJob,
        VoiceProfile,
    )
    from app.storage.factory import get_storage

    now = datetime.now(UTC)
    storage = get_storage()
    out = {
        "project_ai_jobs": 0,
        "line_priority_jobs": 0,
        "dub_jobs": 0,
        "voices": 0,
        "feedback": 0,
        "enhance": 0,
        "tmp_files": 0,
    }
    db = SessionLocal()
    try:
        for ai in (
            db.query(ProjectAiJob)
            .filter(ProjectAiJob.expires_at <= now)
            .order_by(ProjectAiJob.expires_at)
            .limit(500)
        ):
            db.delete(ai)
            out["project_ai_jobs"] += 1
        for lp in (
            db.query(LinePriorityJob)
            .filter(LinePriorityJob.expires_at <= now)
            .order_by(LinePriorityJob.expires_at)
            .limit(500)
        ):
            db.delete(lp)
            out["line_priority_jobs"] += 1
        for dub in (
            db.query(DubJob).filter(DubJob.expires_at <= now).order_by(DubJob.expires_at).limit(500)
        ):
            storage.delete_prefix(f"dubs/{dub.owner_id}/{dub.id}")
            db.delete(dub)
            out["dub_jobs"] += 1
        # Voices that were never finished: no recording after an hour, or a refused check.
        stale = now - timedelta(hours=1)
        for v in db.query(VoiceProfile).filter(
            VoiceProfile.status.in_(("awaiting_upload", "failed")), VoiceProfile.created_at < stale
        ):
            storage.delete_prefix(f"voices/{v.owner_id}/{v.id}")
            db.delete(v)
            out["voices"] += 1
        # AI-sharpened pictures: the files go after a day (the phone has downloaded them), so
        # do uploads nobody finished within an hour; the rows go at their expiry.
        stale_upload = now - timedelta(hours=1)
        for e in (
            db.query(EnhanceJob)
            .filter(
                (EnhanceJob.expires_at <= now)
                | (
                    (EnhanceJob.status == "awaiting_upload")
                    & (EnhanceJob.created_at < stale_upload)
                )
            )
            .limit(500)
        ):
            storage.delete_prefix(f"enhance/{e.owner_id}/{e.id}")
            db.delete(e)
            out["enhance"] += 1
        # Problem reports are kept 180 days.
        out["feedback"] = (
            db.query(Feedback)
            .filter(Feedback.created_at < now - timedelta(days=FEEDBACK_KEEP_DAYS))
            .delete(synchronize_session=False)
        )
        db.commit()
    finally:
        db.close()
    # Half-written uploads (the API was killed mid-upload).
    root = Path(getattr(storage, "root", "") or "")
    if root.is_dir():
        for f in root.glob("_tmp_*"):
            try:
                if now.timestamp() - f.stat().st_mtime > 3600:
                    f.unlink()
                    out["tmp_files"] += 1
            except OSError:
                continue
    if any(out.values()):
        logger.info("purged: %s", out)
    return out
