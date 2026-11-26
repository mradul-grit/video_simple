"""Story analysis providers: Ollama (real, local LLM) and a labelled demo provider.

Design for trustworthy output from small local models:
- The model only chooses *segment numbers*. Every timestamp is taken from the transcript.
- `validate_story` drops anything that cites unknown segments, and drops captions that add
  numbers the speaker never said or that share too little wording with their source.
- Long transcripts are analysed in windows so any video length fits the model's context.
- Failures raise ProviderError. Demo output is never substituted for a real provider.
"""

from __future__ import annotations

import json
import logging
import re
import time
from typing import Any

from app.ai.base import ProviderError, ProviderInfo, StoryAnalysis

logger = logging.getLogger(__name__)

ROLES = ("hook", "context", "key_point", "example", "transition", "conclusion", "call_to_action",
         "tangent")  # fmt: skip
MAX_CAPTION_CHARS = 120
MAX_CAPTION_WORDS = 10
MIN_GROUNDING = 0.34  # below: dropped as not grounded; below 0.6: kept but flagged for review
CAPTION_ROLES = frozenset({"hook", "key_point", "conclusion", "call_to_action"})

# v2: one compact object per beat. The caption lives on the beat it summarises, and off-topic
# beats become removal suggestions, so the model writes far fewer tokens (CPU time is spent
# almost entirely on output) and cannot leave its removal list empty by omission.
SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "beats": {"type": "array", "items": {"type": "object", "properties": {
            "role": {"type": "string", "enum": list(ROLES)},
            "first_segment": {"type": "integer"}, "last_segment": {"type": "integer"},
            "topic": {"type": "string"},
            "caption": {"type": "string"},
            "visual_ideas": {"type": "array", "items": {"type": "string"}}},
            "required": ["role", "first_segment", "last_segment", "topic", "caption",
                         "visual_ideas"]}},
    },
    "required": ["beats"],
}  # fmt: skip

SYSTEM_PROMPT = """You are an expert video editor. You read the transcript of a spoken video, \
split into numbered segments, and mark its story structure.
Rules:
- Beats are consecutive, non-overlapping groups of segments that cover the whole transcript.
- Use only segment numbers that appear in the transcript.
- Roles: hook = the opening that grabs attention; context = background; key_point = a main \
idea; example = an illustration; transition = moving to a new idea; conclusion = the closing \
summary; call_to_action = asking the viewer to subscribe, comment or act; tangent = anything \
off-topic, repeated, or a false start (it will be suggested for removal).
- Give each tangent its own beat, even if it is a single segment.
- topic: 2 to 5 words.
- caption: for hook, key_point, conclusion and call_to_action only, a SHORT on-screen caption \
of 3 to 8 words that summarises the beat in the speaker's own terms. Do not copy a whole \
sentence. Never invent facts, names or numbers. For all other roles use "".
- visual_ideas: 1 or 2 short, concrete search phrases for footage of what is being said; \
[] for tangents."""


# ------------------------------------------------------------------ validation

_STOP = frozenset(
    "the a an and or but of to in on at for with is are was were be been it this that these "
    "those you we they i he she my our your their its as by from so if then than there here "
    "what which who how when where why do does did not no yes can will just about into over "
    "also very really".split()
)  # fmt: skip
_WORD = re.compile(r"[^\W_]+", re.UNICODE)


def _content_words(text: str) -> list[str]:
    return [w for w in _WORD.findall(text.lower()) if len(w) > 2 and w not in _STOP]


def grounding(caption: str, source: str) -> float:
    """Share of the caption's content words found in the source (5-letter prefix match)."""
    words = _content_words(caption)
    if not words:
        return 0.0
    src = {w[:5] for w in _content_words(source)}
    return sum(w[:5] in src for w in words) / len(words)


_UNITS = {w: i for i, w in enumerate(
    "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen "
    "fifteen sixteen seventeen eighteen nineteen".split())}  # fmt: skip
_TENS = {
    w: 10 * i
    for i, w in enumerate("_ _ twenty thirty forty fifty sixty seventy eighty ninety".split())
    if i > 1
}
_SCALES = {"thousand": 1_000, "million": 1_000_000}


def copied(caption: str, source: str) -> bool:
    """A caption repeating most of its sentence is a transcript line, not an editorial caption."""
    cw, sw = _content_words(caption), _content_words(source)
    return len(sw) >= 4 and len(cw) >= 0.75 * len(sw) and grounding(caption, source) >= 0.9


def _numbers(text: str) -> set[str]:
    """Numbers in *text*, written as digits or as English words ("three hundred" -> "300")."""
    found = {n.replace(",", "") for n in re.findall(r"\d+(?:[.,]\d+)?", text)}
    total = cur = 0
    active = False
    for tok in re.findall(r"[a-z]+", text.lower().replace("-", " ")):
        if tok in _UNITS or tok in _TENS:
            cur += _UNITS.get(tok, 0) + _TENS.get(tok, 0)
            active = True
        elif tok == "hundred" and active:
            cur *= 100
        elif tok in _SCALES and active:
            total, cur = total + cur * _SCALES[tok], 0
        elif tok == "and" and active:
            continue
        elif active:
            found.add(str(total + cur))
            total = cur = 0
            active = False
    if active:
        found.add(str(total + cur))
    return found


def validate_story(
    raw: dict[str, Any], segments: list[dict[str, Any]], stats: dict[str, int] | None = None
) -> StoryAnalysis:
    """Turn model JSON into grounded beats, removal cuts and captions (times from transcript)."""
    stats = stats if stats is not None else {}
    by_seq = {
        s["sequence"]: s for s in segments if s.get("is_speech") and s.get("text", "").strip()
    }

    def bump(key: str) -> None:
        stats[key] = stats.get(key, 0) + 1

    beats: list[dict[str, Any]] = []
    beat_captions: list[str] = []
    covered_until = -1
    for b in sorted(raw.get("beats") or [], key=lambda b: b.get("first_segment", 0) or 0):
        try:
            first, last = int(b["first_segment"]), int(b["last_segment"])
        except (KeyError, TypeError, ValueError):
            bump("beats_invalid")
            continue
        first, last = min(first, last), max(first, last)
        seqs = [q for q in range(first, last + 1) if q in by_seq and q > covered_until]
        if not seqs or b.get("role") not in ROLES:
            bump("beats_invalid")
            continue
        covered_until = seqs[-1]
        beat_captions.append(" ".join(str(b.get("caption") or "").split()))
        importance = b.get("importance")
        beats.append(
            {
                "sequence": len(beats),
                "role": b["role"],
                "start_seconds": by_seq[seqs[0]]["start_seconds"],
                "end_seconds": by_seq[seqs[-1]]["end_seconds"],
                "topic": str(b.get("topic") or "").strip()[:200] or None,
                "summary": str(b.get("summary") or "").strip()[:500] or None,
                "segment_sequences": seqs,
                "visual_query_terms": [
                    str(t).strip()[:60] for t in (b.get("visual_ideas") or []) if str(t).strip()
                ][:3],  # fmt: skip
                "visual_query_rationale": None,
                "confidence": max(0.0, min(1.0, float(importance)))
                if isinstance(importance, (int, float))
                else None,  # fmt: skip
            }
        )

    protected = {q for b in beats if b["role"] in ("hook", "key_point", "conclusion")
                 for q in b["segment_sequences"]}  # fmt: skip
    cuts: list[dict[str, Any]] = []
    for b in beats:  # v2: off-topic beats are the removal suggestions
        if b["role"] == "tangent":
            seqs = [q for q in b["segment_sequences"] if q not in protected]
            if seqs:
                cuts.append(
                    {
                        "start_seconds": by_seq[seqs[0]]["start_seconds"],
                        "end_seconds": by_seq[seqs[-1]]["end_seconds"],
                        "reason": f"Off topic: {b['topic']}" if b.get("topic") else "Off topic",
                        "cut_type": "removal",
                        "confidence": 0.5,
                        "segment_sequences": seqs,
                    }
                )
    for r in raw.get("remove") or []:
        q, reason = r.get("segment"), str(r.get("reason") or "").strip()
        if (
            q not in by_seq
            or not reason
            or q in protected
            or any(q in c["segment_sequences"] for c in cuts)
        ):
            bump("removals_dropped")
            continue
        seg = by_seq[q]
        cuts.append(
            {
                "start_seconds": seg["start_seconds"],
                "end_seconds": seg["end_seconds"],
                "reason": reason[:300],
                "cut_type": "removal",
                "confidence": 0.5,  # a suggestion to review, never applied automatically
                "segment_sequences": [q],
            }
        )

    candidates = list(raw.get("captions") or [])
    for b, src in zip(beats, beat_captions, strict=True):  # v2: caption on the beat it summarises
        if b["role"] in CAPTION_ROLES and src:
            best = max(b["segment_sequences"], key=lambda q: grounding(src, by_seq[q]["text"]))
            candidates.append({"segment": best, "text": src})

    captions: list[dict[str, Any]] = []
    for c in candidates:
        q = c.get("segment")
        text = " ".join(str(c.get("text") or "").split())
        if q not in by_seq or not text or any(q in x["segment_sequences"] for x in captions):
            bump("captions_dropped")
            continue
        source = by_seq[q]["text"]
        if len(text) > MAX_CAPTION_CHARS or len(text.split()) > MAX_CAPTION_WORDS:
            bump("captions_too_long")
            continue
        if not _numbers(text) <= _numbers(source):
            bump("captions_invented_numbers")
            continue
        g = grounding(text, source)
        if g < MIN_GROUNDING:
            bump("captions_ungrounded")
            continue
        if copied(text, source):
            bump("captions_copied")
            continue
        captions.append(
            {
                "sequence": len(captions),
                "start_seconds": by_seq[q]["start_seconds"],
                "end_seconds": by_seq[q]["end_seconds"],
                "text": text,
                "segment_sequences": [q],
                "confidence": round(0.5 + 0.5 * g, 2) if g >= 0.6 else 0.5,
            }
        )
    return {"beats": beats, "cuts": cuts, "captions": captions}


# ------------------------------------------------------------------ providers


class DemoStoryAnalyser:
    """Placeholder analysis for development and tests. Every text is marked [DEMO]."""

    info = ProviderInfo(kind="story", name="mock", model=None, runs="demo")

    def analyse(self, segments: list[dict[str, Any]], *, language: str | None) -> StoryAnalysis:
        speech = [s for s in segments if s.get("is_speech") and s.get("text", "").strip()]
        if not speech:
            return {"beats": [], "cuts": [], "captions": []}
        mid = max(1, len(speech) // 2)
        beats = []
        for idx, group in enumerate([speech[:mid], speech[mid:]]):
            if group:
                beats.append(
                    {
                        "sequence": idx,
                        "role": "hook" if idx == 0 else "key_point",
                        "start_seconds": group[0]["start_seconds"],
                        "end_seconds": group[-1]["end_seconds"],
                        "topic": f"[DEMO] Topic {idx + 1}",
                        "summary": " ".join(s["text"][:50] for s in group[:2]),
                        "segment_sequences": [s["sequence"] for s in group],
                        "visual_query_terms": ["education", "tutorial", "concept"],
                        "visual_query_rationale": "[DEMO] Mock visual query from topic keywords.",
                        "confidence": 0.75,
                    }
                )
        captions = [
            {
                "sequence": i,
                "start_seconds": s["start_seconds"],
                "end_seconds": s["end_seconds"],
                "text": f"[DEMO CAPTION] {s['text'][:60]}",
                "segment_sequences": [s["sequence"]],
                "confidence": 0.70,
            }
            for i, s in enumerate(speech[:3])
        ]
        return {"beats": beats, "cuts": [], "captions": captions}


class OllamaStoryAnalyser:
    def __init__(
        self,
        base_url: str,
        model: str,
        *,
        timeout_seconds: int = 300,
        num_ctx: int = 8192,
        window_segments: int = 120,
        client: Any = None,
    ) -> None:
        self.base_url, self.model = base_url.rstrip("/"), model
        self.timeout, self.num_ctx, self.window = timeout_seconds, num_ctx, window_segments
        self._client = client
        self.info = ProviderInfo(kind="story", name="ollama", model=model, runs="local")
        self.last_stats: dict[str, Any] = {}

    def _post(self, payload: dict[str, Any]) -> dict[str, Any]:
        import httpx

        client = self._client or httpx
        try:
            resp = client.post(f"{self.base_url}/api/chat", json=payload, timeout=self.timeout)
        except httpx.TimeoutException as exc:
            raise ProviderError("ollama", "AI_TIMEOUT", "Story analysis took too long.") from exc
        except httpx.HTTPError as exc:
            raise ProviderError(
                "ollama", "AI_UNAVAILABLE", "The story-analysis model is not reachable."
            ) from exc
        if resp.status_code == 404:
            raise ProviderError(
                "ollama", "AI_MODEL_MISSING", f"The model '{self.model}' is not installed."
            )
        if resp.status_code >= 400:
            raise ProviderError(
                "ollama", "AI_FAILED", f"Story analysis failed (HTTP {resp.status_code})."
            )
        return dict(resp.json())

    def _window(self, window: list[dict[str, Any]], part: int, parts: int) -> dict[str, Any]:
        lines = "\n".join(f"[{s['sequence']}] {s['text']}" for s in window)
        where = (
            "the whole video" if parts == 1
            else f"part {part} of {parts} of the video"
            + (" (the opening)" if part == 1 else " (the ending)" if part == parts else "")
        )  # fmt: skip
        payload = {
            "model": self.model,
            "stream": False,
            "format": SCHEMA,
            "options": {"temperature": 0.2, "num_ctx": self.num_ctx, "seed": 7},
            "messages": [
                {"role": "system", "content": SYSTEM_PROMPT},
                {"role": "user", "content": f"Transcript of {where}:\n{lines}\n\nReturn the JSON."},
            ],
        }
        for attempt in (1, 2):  # one retry for malformed JSON
            body = self._post(payload)
            for key in ("total_duration", "prompt_eval_count", "eval_count"):
                self.last_stats[key] = self.last_stats.get(key, 0) + int(body.get(key) or 0)
            try:
                parsed = json.loads(body["message"]["content"])
                if isinstance(parsed, dict):
                    return parsed
            except (KeyError, TypeError, json.JSONDecodeError):
                pass
            self.last_stats["invalid_json"] = self.last_stats.get("invalid_json", 0) + 1
            logger.warning("ollama returned invalid JSON (attempt %s)", attempt)
        raise ProviderError(
            "ollama", "AI_INVALID_OUTPUT", "The story-analysis model returned unusable output."
        )

    def analyse(self, segments: list[dict[str, Any]], *, language: str | None) -> StoryAnalysis:
        speech = [s for s in segments if s.get("is_speech") and s.get("text", "").strip()]
        if not speech:
            return {"beats": [], "cuts": [], "captions": []}
        started = time.perf_counter()
        self.last_stats = {}
        windows = [speech[i : i + self.window] for i in range(0, len(speech), self.window)]
        merged: dict[str, list[Any]] = {"beats": [], "remove": [], "captions": []}  # v1 keys kept
        for n, w in enumerate(windows, 1):
            raw = self._window(w, n, len(windows))
            for key in merged:
                merged[key].extend(raw.get(key) or [])
        stats: dict[str, int] = {}
        result = validate_story(merged, segments, stats)
        self.last_stats.update(
            stats, windows=len(windows), seconds=round(time.perf_counter() - started, 2)
        )
        return result
