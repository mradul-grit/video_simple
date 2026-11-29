"""Turns one clip's transcript and measured pauses into the result the phone stores.

Result format (version 1), all times in clip seconds:

    {
      "version": 1,
      "duration_s": 215.3,
      "language": "en", "language_probability": 0.98,
      "segments": [{"start": 0.4, "end": 3.1, "text": "...", "confidence": 0.91,
                    "words": [{"w": "Hello", "s": 0.4, "e": 0.7, "p": 0.98}, ...]}],
      "pauses": [{"start": 3.1, "end": 4.2}],          # raw silence; the phone applies Pace
      "fillers": [{"start": 5.0, "end": 5.3, "label": "um", "confidence": 0.85}],
      "speech": [[0.4, 3.1], ...],                      # merged ranges where words are spoken
      "provenance": {...}
    }

Pauses are returned raw (any silence of at least MIN_PAUSE) so the Pace slider on the phone
can decide how much to keep without another round trip.
"""

from __future__ import annotations

from typing import Any

from app.ai.fillers import filler_cut_proposals

MIN_PAUSE = 0.3
SPEECH_MERGE_GAP = 0.25


def _r(v: float) -> float:
    return round(float(v), 3)


def segments_out(segments: list[dict[str, Any]]) -> list[dict[str, Any]]:
    out = []
    for s in segments:
        if not s.get("is_speech") or not str(s.get("text", "")).strip():
            continue
        out.append(
            {
                "start": _r(s["start_seconds"]),
                "end": _r(s["end_seconds"]),
                "text": str(s["text"]).strip(),
                "confidence": s.get("confidence"),
                "words": [
                    {"w": w["word"], "s": _r(w["start"]), "e": _r(w["end"]), "p": w.get("prob")}
                    for w in (s.get("words") or [])
                ],
            }
        )
    return out


def speech_ranges(segments: list[dict[str, Any]]) -> list[list[float]]:
    """Where words are spoken (word timings, else segment timings), merged across short gaps."""
    spans: list[tuple[float, float]] = []
    for s in segments:
        words = s.get("words") or []
        if words:
            spans.extend((w["s"], w["e"]) for w in words if w["e"] > w["s"])
        elif s["end"] > s["start"]:
            spans.append((s["start"], s["end"]))
    spans.sort()
    merged: list[list[float]] = []
    for a, b in spans:
        if merged and a - merged[-1][1] <= SPEECH_MERGE_GAP:
            merged[-1][1] = max(merged[-1][1], b)
        else:
            merged.append([a, b])
    return [[_r(a), _r(b)] for a, b in merged]


def word_gap_pauses(
    speech: list[list[float]], silences: list[tuple[float, float]], duration: float
) -> list[dict[str, float]]:
    """Gaps between spoken words, at least MIN_PAUSE long.

    A gap that is also measured as quiet audio is shrunk to the quiet part and marked
    confirmed (high confidence). A gap with sound in it (breath, noise, a word Whisper missed)
    keeps its full span but gets low confidence, so the phone only cuts it at tight pace.
    """
    gaps: list[tuple[float, float]] = []
    cursor = 0.0
    for a, b in speech:
        if a - cursor >= MIN_PAUSE:
            gaps.append((cursor, a))
        cursor = max(cursor, b)
    if duration - cursor >= MIN_PAUSE:
        gaps.append((cursor, duration))
    out: list[dict[str, float]] = []
    for ga, gb in gaps:
        quiet = [(max(ga, sa), min(gb, sb)) for sa, sb in silences if sb > ga and sa < gb]
        quiet = [(a, b) for a, b in quiet if b - a >= MIN_PAUSE]
        if quiet:
            for a, b in quiet:
                out.append({"start": _r(a), "end": _r(b), "confidence": 0.9})
        else:
            out.append({"start": _r(ga), "end": _r(gb), "confidence": 0.5})
    return out


def clean_pauses(
    silences: list[tuple[float, float]], speech: list[list[float]], duration: float
) -> list[dict[str, float]]:
    """Silence intervals that do not overlap a spoken word, at least MIN_PAUSE long.

    Measured silence can swallow a quiet word; such a silence is split around the word so a
    cut never removes speech.
    """
    out: list[dict[str, float]] = []
    for a, b in sorted(silences):
        a, b = max(0.0, a), min(duration, b)
        pieces = [(a, b)]
        for sa, sb in speech:
            nxt = []
            for pa, pb in pieces:
                if sb <= pa or sa >= pb:
                    nxt.append((pa, pb))
                    continue
                if sa > pa:
                    nxt.append((pa, sa))
                if sb < pb:
                    nxt.append((sb, pb))
            pieces = nxt
        out.extend({"start": _r(pa), "end": _r(pb)} for pa, pb in pieces if pb - pa >= MIN_PAUSE)
    return out


def fillers_out(raw_segments: list[dict[str, Any]]) -> list[dict[str, Any]]:
    seq = [{**s, "sequence": i} for i, s in enumerate(raw_segments)]
    return [
        {
            "start": c["start_seconds"],
            "end": c["end_seconds"],
            "label": c["reason"],
            "confidence": c["confidence"],
        }
        for c in filler_cut_proposals(seq)
    ]


def build_result(
    *,
    duration: float,
    transcript_segments: list[dict[str, Any]],
    language: str | None,
    language_probability: float | None,
    silences: list[tuple[float, float]],
    provenance: dict[str, Any],
) -> dict[str, Any]:
    segs = segments_out(transcript_segments)
    speech = speech_ranges(segs)
    return {
        "version": 1,
        "duration_s": _r(duration),
        "language": language,
        "language_probability": language_probability,
        "segments": segs,
        # Without word timings (no speech found) fall back to measured silence alone.
        "pauses": word_gap_pauses(speech, silences, duration)
        if speech
        else clean_pauses(silences, speech, duration),
        "fillers": fillers_out(transcript_segments),
        "speech": speech,
        "provenance": provenance,
    }
