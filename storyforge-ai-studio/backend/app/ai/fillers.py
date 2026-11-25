"""Filler-word cuts from word timestamps (deterministic, no language model).

Only unambiguous hesitation sounds are matched. "like", "you know" and "so" are often real
words, so they are never proposed here. Every proposal is unreviewed: nothing is cut until
the user accepts it.
"""

from __future__ import annotations

import re
from typing import Any

FILLERS = frozenset(
    {"um", "umm", "ummm", "uh", "uhh", "uhm", "erm", "er", "err", "ah", "ahh", "eh", "hmm",
     "hm", "mm", "mmm", "mhm"}
)  # fmt: skip
PAD_SECONDS = 0.04  # breath around the word, never into the neighbouring words
MERGE_GAP_SECONDS = 0.25  # "um, uh" becomes one cut
MIN_CUT_SECONDS = 0.12

_TOKEN = re.compile(r"[^a-z]")


def _token(word: str) -> str:
    return _TOKEN.sub("", word.lower())


def filler_cut_proposals(segments: list[dict[str, Any]]) -> list[dict[str, Any]]:
    cuts: list[dict[str, Any]] = []
    for seg in segments:
        words = seg.get("words") or []
        spans: list[tuple[float, float, list[str], float]] = []
        for i, w in enumerate(words):
            tok = _token(w["word"])
            if tok not in FILLERS:
                continue
            prev_end = words[i - 1]["end"] if i > 0 else seg["start_seconds"]
            next_start = words[i + 1]["start"] if i + 1 < len(words) else seg["end_seconds"]
            start = max(prev_end, w["start"] - PAD_SECONDS)
            end = min(next_start, w["end"] + PAD_SECONDS)
            if spans and start - spans[-1][1] <= MERGE_GAP_SECONDS:
                s, _e, toks, p = spans[-1]
                spans[-1] = (s, end, [*toks, tok], min(p, w.get("prob", 1.0)))
            else:
                spans.append((start, end, [tok], w.get("prob", 1.0)))
        for start, end, toks, prob in spans:
            if end - start < MIN_CUT_SECONDS:
                continue
            label = ", ".join(dict.fromkeys(toks))
            cuts.append(
                {
                    "start_seconds": round(start, 3),
                    "end_seconds": round(end, 3),
                    "reason": f"Filler word{'s' if len(toks) > 1 else ''} \u201c{label}\u201d",
                    "cut_type": "filler",
                    "confidence": 0.85 if prob >= 0.5 else 0.6,
                    "segment_sequences": [seg["sequence"]],
                }
            )
    return cuts
