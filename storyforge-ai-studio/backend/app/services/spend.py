"""Server-wide daily budget for editorial AI calls (Gemini).

`check_daily_cap` is a global guard, independent of the per-user quotas in app.services.quota.
It counts completed ProjectAiJob and LinePriorityJob rows from the database (not process
memory), so every API worker sees the same total. Cost is a flat per-call estimate.
"""

from __future__ import annotations

from datetime import UTC, datetime, timedelta

from fastapi import HTTPException
from sqlalchemy import func
from sqlalchemy.orm import Session

from app.config import settings
from app.db.models import LinePriorityJob, ProjectAiJob


def utc_day_bounds(now: datetime | None = None) -> tuple[datetime, datetime]:
    """Start (inclusive) and next start (exclusive) of the current UTC day."""
    now = (now or datetime.now(UTC)).astimezone(UTC)
    start = now.replace(hour=0, minute=0, second=0, microsecond=0)
    return start, start + timedelta(days=1)


def todays_estimated_spend(db: Session, now: datetime | None = None) -> float:
    start, end = utc_day_bounds(now)
    calls = 0
    for model in (ProjectAiJob, LinePriorityJob):
        calls += (
            db.query(func.count(model.id))
            .filter(
                model.status == "completed",
                model.completed_at >= start,
                model.completed_at < end,
            )
            .scalar()
            or 0
        )
    return calls * settings.gemini_cost_per_call_usd


def check_daily_cap(db: Session, now: datetime | None = None) -> None:
    """Raise 429 AI_DAILY_CAP when today's estimated spend has reached the cap.

    A cap of 0 (or less) disables the check. Not retryable before the next 00:00 UTC.
    """
    cap = settings.ai_daily_spend_cap_usd
    if cap <= 0:
        return
    if todays_estimated_spend(db, now) < cap:
        return
    reset = utc_day_bounds(now)[1]
    reset_at = reset.strftime("%Y-%m-%dT%H:%M:%SZ")
    seconds = max(1, int((reset - (now or datetime.now(UTC))).total_seconds()))
    raise HTTPException(
        429,
        detail={
            "message": "The AI daily limit has been reached. Try again after 00:00 UTC.",
            "code": "AI_DAILY_CAP",
            "retryable": False,
            "reset_at": reset_at,
        },
        headers={"Retry-After": str(seconds)},
    )
