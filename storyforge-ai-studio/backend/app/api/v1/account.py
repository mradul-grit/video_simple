"""The signed-in user's own account — /api/v1/account.

DELETE removes everything the user has on this server (projects with their stored originals and
renders, clip analyses and their audio, editorial AI results) and then the sign-in account
itself in Supabase Auth, so the same email starts fresh next time.
"""

from __future__ import annotations

import logging

import httpx
from fastapi import APIRouter, Depends, HTTPException, status

from app.api.deps import CurrentUser, DbSession, TokenClaims
from app.api.ratelimit import per_user
from app.config import settings
from app.db.models import (
    ClipJob,
    DubJob,
    EnhanceJob,
    Feedback,
    LinePriorityJob,
    Project,
    ProjectAiJob,
    VoiceProfile,
)
from app.repositories.project_repo import mark_project_deleting
from app.storage.factory import get_storage

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/account", tags=["account"])


def _delete_sign_in_account(supabase_user_id: str) -> None:
    """Auth admin API; the only use of the Supabase secret key on this server."""
    key = settings.supabase_secret_key
    url = f"{settings.supabase_url.rstrip('/')}/auth/v1/admin/users/{supabase_user_id}"
    try:
        r = httpx.delete(url, headers={"apikey": key, "Authorization": f"Bearer {key}"}, timeout=15)
    except httpx.HTTPError as exc:
        logger.warning("supabase user delete failed: %s", exc)
        raise _sign_in_not_removed() from exc
    if r.status_code == 404:
        return  # already gone
    if r.status_code >= 400:
        logger.warning("supabase user delete refused: %s %s", r.status_code, r.text[:300])
        raise _sign_in_not_removed()


def _sign_in_not_removed() -> HTTPException:
    return HTTPException(
        status.HTTP_502_BAD_GATEWAY,
        "Your videos and data were deleted, but the sign-in account could not be removed. "
        "Try again in a minute.",
    )


@router.delete(
    "",
    status_code=status.HTTP_204_NO_CONTENT,
    dependencies=[Depends(per_user("account:delete"))],
)
def delete_account(current_user: CurrentUser, token: TokenClaims, db: DbSession) -> None:
    kind, claims = token
    if kind == "supabase" and not settings.supabase_secret_key:
        # Refuse before deleting anything: half a deletion would leave a login with no data
        # and no way to finish from the app.
        raise HTTPException(
            status.HTTP_503_SERVICE_UNAVAILABLE,
            "Account deletion is not set up on this server yet. Nothing was deleted.",
        )
    storage = get_storage()
    user_id = current_user.id

    projects = db.query(Project).filter(Project.owner_id == user_id).all()
    for project in projects:
        mark_project_deleting(db, project)  # running workers stop touching it
    db.commit()
    for project in projects:
        storage.delete_prefix(f"projects/{project.id}")
        db.delete(project)  # ORM cascade: media, jobs, transcript, manifests, renders
    storage.delete_prefix(f"clips/{user_id}")  # analyses, clean voice and dub tracks
    storage.delete_prefix(f"voices/{user_id}")  # AI voice samples
    storage.delete_prefix(f"dubs/{user_id}")  # dub tracks
    storage.delete_prefix(f"enhance/{user_id}")  # AI-sharpened pictures
    db.query(DubJob).filter(DubJob.owner_id == user_id).delete()
    db.query(VoiceProfile).filter(VoiceProfile.owner_id == user_id).delete()
    db.query(ProjectAiJob).filter(ProjectAiJob.owner_id == user_id).delete()
    db.query(LinePriorityJob).filter(LinePriorityJob.owner_id == user_id).delete()
    db.query(ClipJob).filter(ClipJob.owner_id == user_id).delete()
    db.query(Feedback).filter(Feedback.owner_id == user_id).delete()
    db.query(EnhanceJob).filter(EnhanceJob.owner_id == user_id).delete()
    db.delete(current_user)
    db.commit()
    logger.info("account deleted: user=%s projects=%d", user_id, len(projects))

    if kind == "supabase":
        _delete_sign_in_account(str(claims["sub"]))
