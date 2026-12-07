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
    utc_day: bool = False,
) -> None:
    """Raise 429 when [owner_id] already has too many [what] running or started today.

    By default "today" is the last 24 hours. With utc_day=True it is the current UTC day, and
    the errors are structured: code ACTIVE_LIMIT or DAILY_LIMIT, the `limit`, and for the daily
    one the `reset_at` (next 00:00 UTC), so the app can say when the user can try again.
    """
    active = (
        db.query(func.count(model.id))
        .filter(model.owner_id == owner_id, model.status.in_(active_statuses))
        .scalar()
        or 0
    )
    if active + adding > max_active:
        message = f"You already have {active} {what} in progress. Wait for them to finish."
        raise HTTPException(
            429,
            {"message": message, "code": "ACTIVE_LIMIT", "retryable": True, "limit": max_active}
            if utc_day
            else message,
            headers={"Retry-After": "60"},
        )
    now = datetime.now(UTC)
    since = (
        now.replace(hour=0, minute=0, second=0, microsecond=0)
        if utc_day
        else now - timedelta(days=1)
    )
    today = (
        db.query(func.count(model.id))
        .filter(model.owner_id == owner_id, model.created_at >= since)
        .scalar()
        or 0
    )
    if today + adding > max_per_day:
        if utc_day:
            reset = since + timedelta(days=1)
            raise HTTPException(
                429,
                {
                    "message": f"Daily limit of {max_per_day} reached for {what}. "
                    "Try again after 00:00 UTC.",
                    "code": "DAILY_LIMIT",
                    "retryable": False,
                    "limit": max_per_day,
                    "reset_at": reset.strftime("%Y-%m-%dT%H:%M:%SZ"),
                },
                headers={"Retry-After": str(max(1, int((reset - now).total_seconds())))},
            )
        raise HTTPException(
            429,
            f"Daily limit reached for {what}. Try again tomorrow.",
            headers={"Retry-After": "3600"},
        )
