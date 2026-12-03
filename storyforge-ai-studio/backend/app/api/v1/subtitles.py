"""Second-language subtitle lines for the Bilingual style.

POST /subtitle-translations  {source, target, lines: [{i, text, seconds}]} -> {target, lines}
The app sends the caption lines it already shows (no media), and caches the answer per
project and language, so one project costs one call per language. Rate limited per user.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from app.ai.base import ProviderError
from app.ai.dub import DUB_LANGUAGES, Line, get_translator
from app.api.deps import CurrentUser
from app.api.ratelimit import per_user
from app.config import settings

router = APIRouter(prefix="/subtitle-translations", tags=["subtitles"])

MAX_LINES = 400


class LineIn(BaseModel):
    i: int = Field(ge=0, le=100_000)
    text: str = Field(min_length=1, max_length=300)
    seconds: float = Field(gt=0, le=60)


class TranslationIn(BaseModel):
    source: str | None = Field(default=None, pattern=r"^[a-z]{2}$")
    target: str = Field(pattern=r"^[a-z]{2}$")
    lines: list[LineIn] = Field(min_length=1, max_length=MAX_LINES)


class LineOut(BaseModel):
    i: int
    text: str


class TranslationOut(BaseModel):
    target: str
    lines: list[LineOut]
    demo: bool  # placeholder text from the demo translator, not a real translation


@router.post(
    "",
    response_model=TranslationOut,
    dependencies=[Depends(per_user("subtitles:translate"))],
)
def translate_subtitles(body: TranslationIn, _user: CurrentUser) -> TranslationOut:
    if body.target not in DUB_LANGUAGES:
        raise HTTPException(422, "That language isn't available for subtitles yet.")
    if len({ln.i for ln in body.lines}) != len(body.lines):
        raise HTTPException(422, "Each line needs its own index.")
    try:
        translator = get_translator(settings)
        if translator.info.is_demo and settings.app_env != "development":
            raise ProviderError("dub", "AI_NOT_CONFIGURED", "Translation isn't set up.")
        lines = [Line(ln.i, " ".join(ln.text.split()), ln.seconds) for ln in body.lines]
        if body.source == body.target:
            out = {ln.index: ln.text for ln in lines}
        else:
            out = translator.translate(lines, body.source or "", body.target)
    except ProviderError as exc:
        code = 503 if exc.retryable else 502
        raise HTTPException(code, exc.message) from exc
    return TranslationOut(
        target=body.target,
        lines=[LineOut(i=i, text=t) for i, t in sorted(out.items())],
        demo=translator.info.is_demo,
    )
