"""Backoff for flaky providers (Gemini, Sarvam, the GPU service).

A 429 or a brief outage should cost a few seconds, not a failed job. Waits grow exponentially
with jitter, honour the server's Retry-After, and stay within a budget so a worker is never
held for long (the Celery task retries on top of this, see app.workers.clip_tasks).
"""

from __future__ import annotations

import random
import time

RETRY_STATUSES = frozenset({429, 500, 502, 503, 504})


def retry_after_seconds(headers: object) -> float | None:
    """Seconds from a Retry-After header (numeric form), else None."""
    try:
        value = headers.get("retry-after")  # type: ignore[attr-defined]
        return max(0.0, float(value)) if value is not None else None
    except (TypeError, ValueError, AttributeError):
        return None


def backoff_delay(
    attempt: int, *, base: float = 2.0, cap: float = 30.0, hint: float | None = None
) -> float:
    """Wait before retry number [attempt] (0-based): 2, 4, 8, ... up to [cap], with jitter."""
    delay = min(cap, base * (2**attempt))
    if hint is not None:
        delay = max(delay, min(hint, 60.0))
    return delay * random.uniform(0.8, 1.2)


def sleep_backoff(attempt: int, **kw: float | None) -> None:
    time.sleep(backoff_delay(attempt, **kw))  # type: ignore[arg-type]
