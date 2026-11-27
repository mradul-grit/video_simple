"""AI provider contracts: transcription and story analysis.

Every provider declares what it is (`ProviderInfo`), so results can always be traced to a
real model or to demo data. A provider that cannot do its job raises `ProviderError`; nothing
in this package ever substitutes demo output for a failed real provider.

Adding a provider (another local model, or an opt-in cloud API) means implementing one of the
protocols below and registering it in `app.ai.registry`; no task, API or app code changes.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Literal, Protocol, TypedDict

Runs = Literal["local", "cloud", "demo"]


@dataclass(frozen=True)
class ProviderInfo:
    kind: Literal["transcription", "story"]
    name: str  # registry key, e.g. "faster_whisper", "ollama", "mock"
    model: str | None
    runs: Runs  # where the data is processed; "demo" = placeholder output, not real AI

    @property
    def is_demo(self) -> bool:
        return self.runs == "demo"

    def as_dict(self) -> dict[str, Any]:
        return {**asdict(self), "is_demo": self.is_demo}


# Error codes stored on the job. AI_NOT_CONFIGURED and AI_MODEL_MISSING need an operator fix and
# AI_UNSUPPORTED_LANGUAGE a different project setting, so they are permanent (see
# app.db.models.PERMANENT_ERROR_CODES); the rest can be retried.
ErrorCode = Literal[
    "AI_NOT_CONFIGURED", "AI_MODEL_MISSING", "AI_UNSUPPORTED_LANGUAGE", "AI_UNAVAILABLE",
    "AI_TIMEOUT", "AI_INVALID_OUTPUT", "AI_FAILED",
]  # fmt: skip
PERMANENT_AI_ERRORS = frozenset(
    {"AI_NOT_CONFIGURED", "AI_MODEL_MISSING", "AI_UNSUPPORTED_LANGUAGE"}
)


class ProviderError(RuntimeError):
    """A provider could not produce a real result. `message` is safe to show to the user."""

    def __init__(self, provider: str, code: ErrorCode, message: str) -> None:
        super().__init__(f"{provider}: {message}")
        self.provider = provider
        self.code = code
        self.message = message

    @property
    def retryable(self) -> bool:
        return self.code not in PERMANENT_AI_ERRORS


class Word(TypedDict):
    word: str
    start: float
    end: float
    prob: float


class Segment(TypedDict, total=False):
    start_seconds: float
    end_seconds: float
    text: str
    language: str | None
    confidence: float | None  # 0..1
    is_speech: bool
    words: list[Word] | None


@dataclass
class Transcript:
    segments: list[Segment]
    language: str | None
    language_probability: float | None
    processing_seconds: float


class StoryAnalysis(TypedDict):
    beats: list[dict[str, Any]]  # sequence, role, start/end, topic, summary, segment_sequences, ...
    cuts: list[dict[str, Any]]  # removal suggestions with segment_sequences
    captions: list[dict[str, Any]]  # concise captions with segment_sequences


class TranscriptionProvider(Protocol):
    info: ProviderInfo

    def transcribe(
        self, media_path: Path, *, duration: float | None, language: str | None
    ) -> Transcript: ...


class StoryAnalysisProvider(Protocol):
    info: ProviderInfo

    def analyse(self, segments: list[dict[str, Any]], *, language: str | None) -> StoryAnalysis: ...
