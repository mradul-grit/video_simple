"""Problem reports and ideas from the app — /api/v1/feedback.

The signed-in user sends a message, optionally with the app's recent error log. Reports are
stored for the team to read (the `feedback` table) and logged as one line with the id, so a
report can be matched to server logs from the same minutes.
"""

from __future__ import annotations

import logging
import re
from typing import Literal

from fastapi import APIRouter, Depends, status
from pydantic import BaseModel, Field

from app.api.deps import CurrentUser, DbSession
from app.api.ratelimit import per_user
from app.db.models import Feedback

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/feedback", tags=["feedback"])

MAX_LOG_CHARS = 32_000

_SCRUBS = (
    (re.compile(r"Bearer\s+[A-Za-z0-9._-]+"), "Bearer …"),
    (re.compile(r"(token|expires|key|signature)=[^&\s\"]+", re.IGNORECASE), r"\1=…"),
    (re.compile(r"eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]+"), "<jwt>"),
    (re.compile(r"(/data/user/\d+/\S+|/storage/emulated/\S+|content://\S+)"), "<path>"),
    (re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"), "<email>"),
)


def scrub(text: str) -> str:
    """Second line of defence after the app's own scrubbing: tokens, paths, emails."""
    for pattern, repl in _SCRUBS:
        text = pattern.sub(repl, text)
    return text


class FeedbackIn(BaseModel):
    category: Literal["bug", "idea", "other"] = "bug"
    message: str = Field(min_length=3, max_length=4000)
    app_version: str | None = Field(default=None, max_length=40)
    device: str | None = Field(default=None, max_length=120)
    # Longer logs are cut to their most recent part rather than refused.
    log: str | None = Field(default=None, max_length=MAX_LOG_CHARS * 4)


class FeedbackOut(BaseModel):
    id: str


@router.post(
    "",
    status_code=status.HTTP_201_CREATED,
    response_model=FeedbackOut,
    dependencies=[Depends(per_user("feedback:create"))],
)
def send_feedback(body: FeedbackIn, current_user: CurrentUser, db: DbSession) -> FeedbackOut:
    log = scrub(body.log[-MAX_LOG_CHARS:]) if body.log else None
    row = Feedback(
        owner_id=current_user.id,
        category=body.category,
        message=body.message.strip(),
        app_version=body.app_version,
        device=body.device,
        log=log or None,
    )
    db.add(row)
    db.commit()
    logger.info(
        "feedback received: id=%s user=%s category=%s log_chars=%d",
        row.id,
        current_user.id,
        row.category,
        len(log or ""),
    )
    return FeedbackOut(id=row.id)
