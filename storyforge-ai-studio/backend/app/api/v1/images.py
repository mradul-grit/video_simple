"""Free picture search for image moments — /api/v1/images."""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Query, status
from pydantic import BaseModel

from app.api.deps import CurrentUser
from app.api.ratelimit import per_user
from app.services import image_search

router = APIRouter(prefix="/images", tags=["images"])


class ImageCandidate(BaseModel):
    id: str
    title: str
    url: str
    thumbnail_url: str
    width: int
    height: int
    license: str  # cc0 | pdm: no credit needed
    creator: str | None = None
    source: str | None = None
    landing_url: str | None = None


class ImageSearchResponse(BaseModel):
    query: str
    items: list[ImageCandidate]


@router.get(
    "/search",
    response_model=ImageSearchResponse,
    dependencies=[Depends(per_user("images:search"))],
)
def search_images(
    _user: CurrentUser,
    q: Annotated[str, Query(min_length=1, max_length=100)],
    limit: Annotated[int, Query(ge=1, le=30)] = 3,
) -> ImageSearchResponse:
    try:
        items = image_search.search(q, limit)
    except image_search.ImageSearchUnavailable as exc:
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, str(exc)) from exc
    return ImageSearchResponse(
        query=image_search.normalise_query(q),
        items=[ImageCandidate.model_validate(i) for i in items],
    )
