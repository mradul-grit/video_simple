"""Per-user limits on paid or heavy work (Sarvam, Gemini, GPU minutes, worker time).

Rate limits (app.api.ratelimit) stop bursts; these stop one account from queueing so much work
that it costs real money or starves everybody else. Counts come from the job tables, so they
survive restarts and need no extra state.
"""

from __future__ import annotations

from datetime import UTC, datetime, timedelta

from fastapi import HTTPException
from sqlalchemy import func
from sqlalchemy.orm import Session


def enforce(
    db: Session,
    model,
    owner_id: str,
    *,
    active_statuses: tuple,
    max_active: int,
    max_per_day: int,
    what: str,
    adding: int = 1,
) -> None:
    """Raise 429 when [owner_id] already has too many [what] running or started today."""
    active = (
        db.query(func.count(model.id))
        .filter(model.owner_id == owner_id, model.status.in_(active_statuses))
        .scalar()
        or 0
    )
    if active + adding > max_active:
        raise HTTPException(
            429,
            f"You already have {active} {what} in progress. Wait for them to finish.",
            headers={"Retry-After": "60"},
        )
    since = datetime.now(UTC) - timedelta(days=1)
    today = (
        db.query(func.count(model.id))
        .filter(model.owner_id == owner_id, model.created_at >= since)
        .scalar()
        or 0
    )
    if today + adding > max_per_day:
        raise HTTPException(
            429,
            f"Daily limit reached for {what}. Try again tomorrow.",
            headers={"Retry-After": "3600"},
        )
