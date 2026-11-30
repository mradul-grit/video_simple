"""Timing and mixing for dubbed speech.

Each original sentence gets a slot: from its start to just before the next sentence (or the end
of the clip). The spoken translation is placed at the sentence's start. When it is longer than
the slot it is sped up (at most MAX_SPEEDUP) and, as a last resort, trimmed with a short fade.
The result is one track per clip, exactly as long as the clip, so every cut, caption and picture
in the edit lines up with the dub the same way it does with the clean voice.
"""

from __future__ import annotations

import io
import subprocess
import wave
from array import array
from dataclasses import dataclass
from pathlib import Path
from typing import Any

RATE = 24000
GAP_S = 0.08  # keep a breath between sentences
MAX_SPEEDUP = 1.3
FADE_S = 0.12
MAX_LINE_CHARS = 500  # the voice service takes up to 600 characters per call


class DubMixError(RuntimeError):
    pass


@dataclass(frozen=True)
class Sentence:
    index: int  # unique within the job
    clip_id: str
    start: float
    end: float
    text: str


def sentences(clip_id: str, result: dict[str, Any], first_index: int) -> list[Sentence]:
    """Spoken sentences of one clip analysis, long ones split at word boundaries."""
    out: list[Sentence] = []
    for seg in result.get("segments") or []:
        text = " ".join(str(seg.get("text", "")).split())
        start, end = float(seg.get("start", 0)), float(seg.get("end", 0))
        if not text or end <= start:
            continue
        pieces = _split(text)
        span = (end - start) / len(pieces)
        for k, piece in enumerate(pieces):
            out.append(
                Sentence(
                    first_index + len(out), clip_id, start + k * span, start + (k + 1) * span, piece
                )
            )
    return out


def _split(text: str) -> list[str]:
    if len(text) <= MAX_LINE_CHARS:
        return [text]
    words, pieces, cur = text.split(), [], ""
    for w in words:
        if cur and len(cur) + 1 + len(w) > MAX_LINE_CHARS:
            pieces.append(cur)
            cur = w
        else:
            cur = f"{cur} {w}".strip()
    return [*pieces, cur] if cur else pieces


def slots(items: list[Sentence], clip_duration: float) -> dict[int, tuple[float, float]]:
    """(start, available seconds) per sentence of one clip, sorted by time."""
    ordered = sorted(items, key=lambda s: s.start)
    out: dict[int, tuple[float, float]] = {}
    for k, s in enumerate(ordered):
        limit = ordered[k + 1].start - GAP_S if k + 1 < len(ordered) else clip_duration
        out[s.index] = (s.start, max(limit - s.start, 0.2))  # never into the next sentence
    return out


def _pcm(wav_bytes: bytes, tempo: float = 1.0) -> array:
    """Mono 16-bit samples at RATE, optionally sped up without changing the pitch."""
    cmd = ["ffmpeg", "-v", "error", "-protocol_whitelist", "pipe", "-i", "pipe:0"]
    if abs(tempo - 1) > 0.005:
        cmd += ["-af", f"atempo={tempo:.4f}"]
    cmd += ["-ac", "1", "-ar", str(RATE), "-f", "s16le", "pipe:1"]
    r = subprocess.run(cmd, input=wav_bytes, capture_output=True, timeout=120)
    if r.returncode != 0:
        raise DubMixError("A dubbed line could not be read.")
    samples = array("h")
    samples.frombytes(r.stdout[: len(r.stdout) // 2 * 2])
    return samples


def natural_limit(text: str, chars_per_second: float) -> float:
    """The longest [text] could plausibly take to say. Voice models sometimes keep talking
    after the text ends (measured: two invented Hindi words after a 6 s line on CPU); anything
    past this limit is that run-on, not speech."""
    return len(text) / chars_per_second * 1.7 + 0.6


def trim_run_on(
    samples: array, expected: float, frame_s: float = 0.02, pause_s: float = 0.25
) -> array:
    """Cut at the first real pause after most of the line was said.

    Voice models sometimes add invented words after a line, and they come after a pause
    (measured: "मैंने इनको पढ़ी थी" after a 2-word Hindi line). A pause that starts once at least
    60% of the line's expected length has been spoken ends the line.
    """
    frame = max(1, int(frame_s * RATE))
    rms = []
    for i in range(0, len(samples), frame):
        chunk = samples[i : i + frame]
        rms.append((sum(v * v for v in chunk) / max(1, len(chunk))) ** 0.5)
    if not rms:
        return samples
    quiet = max(max(rms) * 0.05, 120.0)
    need = int(pause_s / frame_s)
    start_after = int(0.6 * expected / frame_s)
    run = 0
    for k, level in enumerate(rms):
        run = run + 1 if level < quiet else 0
        first = k - run + 1
        if run >= need and first >= start_after and any(r >= quiet for r in rms[:first]):
            return _fade_out(samples[: (first + 2) * frame])
    return samples


def fit(wav_bytes: bytes, available: float, natural: float | None = None) -> tuple[array, float]:
    """Samples that fit in [available] seconds, and the speed-up used. [natural] cuts off run-on
    speech first (see natural_limit)."""
    samples = _pcm(wav_bytes)
    if natural is not None:
        trimmed = trim_run_on(samples, expected=natural / 1.7)
        if len(trimmed) > natural * RATE:
            trimmed = _fade_out(trimmed[: int(natural * RATE)])
        if len(trimmed) < len(samples):
            samples = trimmed
            wav_bytes = _wav(samples)
    seconds = len(samples) / RATE
    tempo = 1.0
    if seconds > available:
        tempo = min(MAX_SPEEDUP, seconds / available)
        samples = _pcm(wav_bytes, tempo)
    limit = int(available * RATE)
    if len(samples) > limit:
        samples = _fade_out(samples[:limit])
    return samples, tempo


def _fade_out(samples: array) -> array:
    fade = min(int(FADE_S * RATE), len(samples))
    for i in range(fade):
        j = len(samples) - fade + i
        samples[j] = int(samples[j] * (1 - (i + 1) / fade))
    return samples


def _wav(samples: array) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(samples.tobytes())
    return buf.getvalue()


def mix(placed: list[tuple[float, array]], clip_duration: float, out_path: Path) -> None:
    """One clip-length track: every piece at its start, the rest silence; -14 LUFS AAC."""
    total = int(clip_duration * RATE) + 1
    track = array("h", bytes(2 * total))
    for start, samples in placed:
        at = max(0, int(start * RATE))
        n = min(len(samples), total - at)
        if n > 0:  # pieces never overlap: slots end before the next start
            track[at : at + n] = samples[:n]
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(track.tobytes())
    out_path.parent.mkdir(parents=True, exist_ok=True)
    r = subprocess.run(
        [
            "ffmpeg",
            "-v",
            "error",
            "-y",
            "-i",
            "pipe:0",
            "-af",
            "loudnorm=I=-14:TP=-1.5:LRA=11",
            "-ar",
            "48000",
            "-ac",
            "1",
            "-c:a",
            "aac",
            "-b:a",
            "96k",
            "-t",
            f"{clip_duration:.3f}",
            str(out_path),
        ],
        input=buf.getvalue(),
        capture_output=True,
        timeout=300,
    )
    if r.returncode != 0 or not out_path.exists():
        raise DubMixError("The dubbed track could not be written.")
