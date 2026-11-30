"""Sarvam Saaras v4 speech-to-text (cloud), strong on Hindi, Indian English and Hinglish.

The REST endpoint takes up to 30 s per request, so a clip is cut into pieces of at most
CHUNK_MAX seconds at the quietest moments, sent in parallel, and stitched back together with
word timestamps shifted to clip time. Mode `verbatim` keeps fillers ("um", "matlab") so they
can be cut; mixed Hindi + English uses `codemix`.

SECURITY: the API key comes from the environment; argv arrays for FFmpeg, no shell.
"""

from __future__ import annotations

import logging
import re
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

import httpx

from app.ai.base import ProviderError, ProviderInfo, Segment, Transcript, Word
from app.ai.retry import RETRY_STATUSES, backoff_delay, retry_after_seconds

logger = logging.getLogger(__name__)

URL = "https://api.sarvam.ai/speech-to-text"
CHUNK_MAX = 28.0
CHUNK_MIN = 12.0
PARALLEL = 4
SENTENCE_END = re.compile(r"[.!?\u0964\u0965]$")  # . ! ? and the Devanagari danda
SEGMENT_GAP = 0.8

# Sarvam BCP-47 codes; anything else is auto-detected.
_LANGS = {
    "hi": "hi-IN", "en": "en-IN", "bn": "bn-IN", "ta": "ta-IN", "te": "te-IN", "kn": "kn-IN",
    "ml": "ml-IN", "mr": "mr-IN", "gu": "gu-IN", "pa": "pa-IN", "od": "od-IN", "or": "od-IN",
}  # fmt: skip


def sarvam_language(preference: str | None) -> tuple[str, str]:
    """(language_code, mode) for a project language preference."""
    pref = (preference or "auto").strip().lower().replace("_", "-")
    if pref == "hi-en":
        return "unknown", "codemix"
    if pref in ("", "auto"):
        return "unknown", "verbatim"
    return _LANGS.get(pref.split("-")[0], "unknown"), "verbatim"


def chunk_plan(duration: float, silences: list[tuple[float, float]]) -> list[tuple[float, float]]:
    """Split [0, duration] into pieces of at most CHUNK_MAX s, cutting in the middle of a
    silence where possible (never mid-word), else hard at CHUNK_MAX."""
    mids = sorted((a + b) / 2 for a, b in silences)
    out: list[tuple[float, float]] = []
    start = 0.0
    while duration - start > CHUNK_MAX:
        window = [m for m in mids if start + CHUNK_MIN <= m <= start + CHUNK_MAX]
        cut = window[-1] if window else start + CHUNK_MAX
        out.append((start, cut))
        start = cut
    if duration - start > 0.05:
        out.append((start, duration))
    return out


def _segments_from_words(
    words: list[Word], language: str | None, prob: float | None
) -> list[Segment]:
    """Sentences: a new segment after sentence punctuation or a long gap."""
    segs: list[Segment] = []
    cur: list[Word] = []

    def flush() -> None:
        if not cur:
            return
        segs.append(
            {
                "start_seconds": round(cur[0]["start"], 3),
                "end_seconds": round(cur[-1]["end"], 3),
                "text": " ".join(w["word"] for w in cur),
                "language": language,
                "confidence": prob,
                "is_speech": True,
                "words": list(cur),
            }
        )
        cur.clear()

    for w in words:
        if cur and (w["start"] - cur[-1]["end"] > SEGMENT_GAP):
            flush()
        cur.append(w)
        if SENTENCE_END.search(w["word"]):
            flush()
    flush()
    return segs


class SarvamTranscriber:
    def __init__(self, api_key: str, model: str = "saaras:v4", timeout_seconds: int = 60) -> None:
        if not api_key:
            raise ProviderError(
                "sarvam", "AI_NOT_CONFIGURED", "The Sarvam API key is not set on this server."
            )
        self._key, self._model, self._timeout = api_key, model, timeout_seconds
        self.info = ProviderInfo(kind="transcription", name="sarvam", model=model, runs="cloud")

    def _cut(self, src: Path, start: float, end: float, dst: Path) -> None:
        cmd = ["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
               "-protocol_whitelist", "file", "-ss", f"{start:.3f}", "-t", f"{end - start:.3f}",
               "-i", str(src), "-vn", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le",
               str(dst)]  # fmt: skip
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=120, check=False)
        if r.returncode != 0:
            raise ProviderError(
                "sarvam", "AI_FAILED", "Could not prepare the audio for speech recognition."
            )

    def _post(self, wav: Path, language: str, mode: str) -> dict[str, Any]:
        data = {
            "model": self._model,
            "mode": mode,
            "language_code": language,
            "timestamp_granularity": "word",
        }
        for attempt in range(5):
            try:
                with wav.open("rb") as fh:
                    r = httpx.post(
                        URL,
                        headers={"api-subscription-key": self._key},
                        data=data,
                        files={"file": (wav.name, fh, "audio/wav")},
                        timeout=self._timeout,
                    )
            except httpx.TimeoutException as exc:
                if attempt < 2:
                    time.sleep(backoff_delay(attempt))
                    continue
                raise ProviderError(
                    "sarvam", "AI_TIMEOUT", "Speech recognition took too long."
                ) from exc
            except httpx.HTTPError as exc:
                if attempt < 4:
                    time.sleep(backoff_delay(attempt))
                    continue
                raise ProviderError(
                    "sarvam", "AI_UNAVAILABLE", "Speech recognition could not be reached."
                ) from exc
            if r.status_code == 200:
                return r.json()
            if r.status_code in (401, 403):
                raise ProviderError(
                    "sarvam", "AI_NOT_CONFIGURED", "The Sarvam API key was refused."
                )
            if r.status_code in RETRY_STATUSES and attempt < 4:
                time.sleep(backoff_delay(attempt, hint=retry_after_seconds(r.headers)))
                continue
            logger.warning("sarvam %s: %s", r.status_code, r.text[:300])
            if r.status_code in (429, 503):
                raise ProviderError(
                    "sarvam", "AI_UNAVAILABLE", "Speech recognition is busy. Try again shortly."
                )
            raise ProviderError(
                "sarvam", "AI_FAILED", f"Speech recognition failed ({r.status_code})."
            )
        raise ProviderError(
            "sarvam", "AI_UNAVAILABLE", "Speech recognition is busy. Try again shortly."
        )

    def transcribe(
        self, media_path: Path, *, duration: float | None, language: str | None
    ) -> Transcript:
        from app.media.pauses import PauseDetectionError, detect_pauses
        from app.media.probe import probe

        started = time.perf_counter()
        total = duration or probe(media_path).duration_seconds
        try:
            silences = [
                (p.start, p.end)
                for p in detect_pauses(media_path, total, noise_db=-35.0, min_silence=0.25)
            ]
        except PauseDetectionError:
            silences = []
        plan = chunk_plan(total, silences)
        lang, mode = sarvam_language(language)

        with tempfile.TemporaryDirectory(prefix="sarvam_") as tmp:
            wavs = []
            for i, (a, b) in enumerate(plan):
                wav = Path(tmp) / f"chunk_{i:03d}.wav"
                self._cut(media_path, a, b, wav)
                wavs.append(wav)
            with ThreadPoolExecutor(max_workers=PARALLEL) as pool:
                results = list(pool.map(lambda w: self._post(w, lang, mode), wavs))

        words: list[Word] = []
        detected: dict[str, float] = {}
        for (offset, end), res in zip(plan, results, strict=True):
            code = res.get("language_code")
            if code:
                detected[code] = detected.get(code, 0.0) + (end - offset)
            got = res.get("words") or []
            if not got and str(res.get("transcript", "")).strip():
                # No word timings came back: spread the words evenly over the chunk.
                toks = str(res["transcript"]).split()
                step = (end - offset) / max(1, len(toks))
                got = [
                    {"text": t, "start": i * step, "end": (i + 1) * step}
                    for i, t in enumerate(toks)
                ]
            for w in got:
                text = str(w.get("text", "")).strip()
                if not text:
                    continue
                s = offset + float(w.get("start", 0.0))
                e = offset + float(w.get("end", w.get("start", 0.0)))
                words.append(
                    {
                        "word": text,
                        "start": round(s, 3),
                        "end": round(max(e, s + 0.01), 3),
                        "prob": 0.9,
                    }
                )
        words.sort(key=lambda w: w["start"])
        code = max(detected, key=lambda k: detected[k]) if detected else None
        short = code.split("-")[0] if code else None
        segs = _segments_from_words(words, short, None)
        return Transcript(segs, short, 1.0 if code else None, time.perf_counter() - started)
