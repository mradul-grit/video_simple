"""One editorial pass over a whole project (all clips joined), for architecture v2.

Input: the project's transcript as numbered lines (Whisper segments), across clips in order.
Output, every item tied to line numbers and checked against the transcript:

- retakes:  lines that say the same thing again; all but the kept take are cut
- offtopic: runs of lines that drift away from the topic
- hook:     the line that makes the strongest opening
- captions: 2-6 word headlines for the main points, grounded in their line
- images:   moments where a picture helps, with a short search query
- music_mood: calm | upbeat | inspiring

Providers: Gemini (cloud, GEMINI_API_KEY), Ollama (local), mock (labelled demo). A provider that
fails raises ProviderError; there is never a silent fallback.
"""

from __future__ import annotations

import json
import logging
import math
import random
import time
from collections.abc import Callable
from dataclasses import dataclass
from typing import Any, Protocol

import httpx

from app.ai.base import ProviderError, ProviderInfo
from app.ai.retry import backoff_delay, retry_after_seconds
from app.ai.story import copied, grounding

logger = logging.getLogger(__name__)

MOODS = ("calm", "upbeat", "inspiring")
MAX_CAPTION_WORDS = 6
MIN_GROUNDING = 0.34

SYSTEM_PROMPT = """You are a senior short-form video editor. A creator recorded themselves talking \
to camera, possibly across several clips. You get their transcript as numbered lines \
("[n] text"). Lines may be English, Hindi or a mix; keep their language and script.

Return JSON only, matching the schema:
- retakes: groups of lines where the speaker says the same thing again (a false start, a \
repeated sentence, a second attempt). List every line of the group in "lines" and the best one \
in "keep" (usually the last complete take). Only real repeats.
- offtopic: runs of lines ("from" to "to") that wander away from the main topic or are asides \
the viewer does not need (e.g. "wait, let me start again", talking to someone off camera).
- hook: the single line that would make the strongest first 3 seconds, or null.
- captions: for each main point, a headline of 2 to 6 words that summarises its line in the \
speaker's language. Do not copy the line word for word. Do not invent facts or numbers.
- images: up to 6 moments where a picture would help the viewer understand (a concrete thing, \
place or example). "query" is 1 to 4 plain English words to search a stock photo site.
- music_mood: calm, upbeat or inspiring, for quiet background music.
Use only line numbers that exist. Fewer, better suggestions beat many weak ones."""

SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "retakes": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "lines": {"type": "array", "items": {"type": "integer"}},
                    "keep": {"type": "integer"},
                    "reason": {"type": "string"},
                },
                "required": ["lines", "keep", "reason"],
            },
        },
        "offtopic": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "from": {"type": "integer"},
                    "to": {"type": "integer"},
                    "reason": {"type": "string"},
                },
                "required": ["from", "to", "reason"],
            },
        },
        "hook": {"type": "integer", "nullable": True},
        "captions": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {"line": {"type": "integer"}, "text": {"type": "string"}},
                "required": ["line", "text"],
            },
        },
        "images": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "line": {"type": "integer"},
                    "query": {"type": "string"},
                    "why": {"type": "string"},
                },
                "required": ["line", "query", "why"],
            },
        },
        "music_mood": {"type": "string", "enum": list(MOODS)},
    },
    "required": ["retakes", "offtopic", "hook", "captions", "images", "music_mood"],
}


RANK_SYSTEM_PROMPT = """You are a senior short-form video editor. A creator recorded themselves \
talking to camera. You get their transcript as numbered lines ("[n] text"). Lines may be English, \
Hindi or a mix.

Return JSON only, matching the schema: one entry per line, {"line": n, "priority": p}. p is a \
number from 0 to 1 for how much the line matters to the story: 1 = the point, the hook or a key \
fact the video cannot lose; 0 = filler, an aside or a repeat that can go first when the video \
must be shorter. Rank every line exactly once, using only the line numbers given."""

RANK_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "priorities": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {"line": {"type": "integer"}, "priority": {"type": "number"}},
                "required": ["line", "priority"],
            },
        },
    },
    "required": ["priorities"],
}
DEFAULT_PRIORITY = 0.5


@dataclass(frozen=True)
class Line:
    index: int
    clip_id: str
    start: float
    end: float
    text: str


class EditBrain(Protocol):
    info: ProviderInfo

    def analyse(self, lines: list[Line]) -> dict[str, Any]: ...

    def rank_lines(self, lines: list[Line]) -> dict[str, Any]: ...


def prompt_text(lines: list[Line]) -> str:
    return "\n".join(f"[{ln.index}] {ln.text}" for ln in lines)


def _strip_fences(text: str) -> str:
    t = text.strip()
    if t.startswith("```"):
        t = t.split("\n", 1)[1] if "\n" in t else t
        t = t.rsplit("```", 1)[0]
    return t.strip()


def _parse(text: str, provider: str) -> dict[str, Any]:
    try:
        data = json.loads(_strip_fences(text))
    except json.JSONDecodeError as exc:
        raise ProviderError(
            provider, "AI_INVALID_OUTPUT", "The AI returned unreadable output."
        ) from exc
    if not isinstance(data, dict):
        raise ProviderError(provider, "AI_INVALID_OUTPUT", "The AI returned unexpected output.")
    return data


class GeminiEditBrain:
    def __init__(self, api_key: str, model: str, timeout_seconds: int = 120) -> None:
        if not api_key:
            raise ProviderError(
                "gemini", "AI_NOT_CONFIGURED", "The Gemini API key is not set on this server."
            )
        self._key, self._model, self._timeout = api_key, model, timeout_seconds
        self.info = ProviderInfo(kind="story", name="gemini", model=model, runs="cloud")

    def analyse(self, lines: list[Line]) -> dict[str, Any]:
        return self._generate(SYSTEM_PROMPT, SCHEMA, prompt_text(lines))

    def rank_lines(self, lines: list[Line]) -> dict[str, Any]:
        return self._generate(RANK_SYSTEM_PROMPT, RANK_SCHEMA, prompt_text(lines))

    def _generate(self, system: str, schema: dict[str, Any], user: str) -> dict[str, Any]:
        url = (
            f"https://generativelanguage.googleapis.com/v1beta/models/{self._model}:generateContent"
        )
        body = {
            "systemInstruction": {"parts": [{"text": system}]},
            "contents": [{"role": "user", "parts": [{"text": user}]}],
            "generationConfig": {
                "temperature": 0.3,
                "responseMimeType": "application/json",
                "responseSchema": schema,
            },
        }
        for attempt in range(5):
            try:
                r = httpx.post(
                    url, json=body, headers={"x-goog-api-key": self._key}, timeout=self._timeout
                )
            except httpx.TimeoutException as exc:
                raise ProviderError(
                    "gemini", "AI_TIMEOUT", "The AI took too long to answer."
                ) from exc
            except httpx.HTTPError as exc:
                raise ProviderError(
                    "gemini", "AI_UNAVAILABLE", "The AI service could not be reached."
                ) from exc
            if r.status_code in (401, 403):
                raise ProviderError(
                    "gemini", "AI_NOT_CONFIGURED", "The Gemini API key was refused."
                )
            if r.status_code == 429 or r.status_code >= 500:
                if attempt < 4:
                    time.sleep(backoff_delay(attempt, hint=retry_after_seconds(r.headers)))
                    continue
                raise ProviderError(
                    "gemini", "AI_UNAVAILABLE", "The AI service is busy. Try again shortly."
                )
            if r.status_code != 200:
                raise ProviderError(
                    "gemini", "AI_FAILED", f"The AI request failed ({r.status_code})."
                )
            try:
                text = r.json()["candidates"][0]["content"]["parts"][0]["text"]
            except (KeyError, IndexError, ValueError) as exc:
                raise ProviderError(
                    "gemini", "AI_INVALID_OUTPUT", "The AI returned no answer."
                ) from exc
            return _parse(text, "gemini")
        raise ProviderError(
            "gemini", "AI_UNAVAILABLE", "The AI service is busy. Try again shortly."
        )


class OllamaEditBrain:
    def __init__(self, base_url: str, model: str, timeout_seconds: int, num_ctx: int) -> None:
        self._url, self._model, self._timeout, self._ctx = (
            base_url.rstrip("/"),
            model,
            timeout_seconds,
            num_ctx,
        )
        self.info = ProviderInfo(kind="story", name="ollama", model=model, runs="local")

    def analyse(self, lines: list[Line]) -> dict[str, Any]:
        return self._chat(SYSTEM_PROMPT, SCHEMA, prompt_text(lines), 900)

    def rank_lines(self, lines: list[Line]) -> dict[str, Any]:
        # About 15 tokens per ranked line, so the output cap grows with the transcript.
        return self._chat(
            RANK_SYSTEM_PROMPT, RANK_SCHEMA, prompt_text(lines), 200 + 20 * len(lines)
        )

    def _chat(
        self, system: str, full_schema: dict[str, Any], user: str, num_predict: int
    ) -> dict[str, Any]:
        # Ollama's grammar does not know "nullable"; and a capped output length means a small
        # CPU model can never generate for ever (measured: unbounded runs hit the 25-min timeout).
        schema = json.loads(json.dumps(full_schema).replace(', "nullable": true', ""))
        payload = {
            "model": self._model,
            "stream": False,
            "format": schema,
            "options": {
                "temperature": 0.2,
                "seed": 7,
                "num_ctx": max(self._ctx, 8192),
                "num_predict": num_predict,
            },
            "messages": [
                {"role": "system", "content": system},
                {"role": "user", "content": user},
            ],
        }
        try:
            r = httpx.post(f"{self._url}/api/chat", json=payload, timeout=self._timeout)
        except httpx.TimeoutException as exc:
            raise ProviderError("ollama", "AI_TIMEOUT", "The local AI took too long.") from exc
        except httpx.HTTPError as exc:
            raise ProviderError(
                "ollama", "AI_UNAVAILABLE", "The local AI (Ollama) is not running."
            ) from exc
        if r.status_code == 404:
            raise ProviderError(
                "ollama", "AI_MODEL_MISSING", f"The model {self._model} is not installed."
            )
        if r.status_code != 200:
            raise ProviderError("ollama", "AI_FAILED", "The local AI request failed.")
        return _parse(r.json().get("message", {}).get("content", ""), "ollama")


class DemoEditBrain:
    info: ProviderInfo = ProviderInfo(kind="story", name="mock", model="demo", runs="demo")

    def analyse(self, lines: list[Line]) -> dict[str, Any]:
        caps = [
            {"line": ln.index, "text": "[DEMO] " + " ".join(ln.text.split()[:3])}
            for ln in lines[::4]
            if ln.text
        ]
        return {"retakes": [], "offtopic": [], "hook": lines[0].index if lines else None,
                "captions": caps[:5], "images": [], "music_mood": "calm"}  # fmt: skip

    def rank_lines(self, lines: list[Line]) -> dict[str, Any]:
        # Labelled demo ranks: the first line matters most, then a fixed fall-off.
        return {
            "priorities": [
                {"line": ln.index, "priority": round(max(0.0, 1.0 - 0.1 * k), 2)}
                for k, ln in enumerate(lines)
            ]
        }


def parse_latencies(text: str) -> list[float]:
    """Seconds from a comma-separated list; anything unreadable or not positive is skipped."""
    out: list[float] = []
    for part in text.split(","):
        try:
            v = float(part)
        except ValueError:
            continue
        if math.isfinite(v) and v > 0:
            out.append(v)
    return out


class StandInEditBrain:
    """Load test only (EDIT_LLM_PROVIDER=stand_in): waits like real Gemini, answers like the demo.

    Each call sleeps for one waiting time picked at random from the list measured on real Gemini
    calls, then returns valid ranks. It never calls a network service.
    """

    info: ProviderInfo = ProviderInfo(kind="story", name="stand_in", model="load-test", runs="demo")

    def __init__(self, latencies: list[float], *, sleep: Callable[[float], None] = time.sleep):
        if not latencies:
            raise ProviderError(
                "stand_in", "AI_NOT_CONFIGURED", "STAND_IN_LATENCIES_SECONDS is not set."
            )
        self._latencies, self._sleep = list(latencies), sleep

    def _wait(self) -> None:
        self._sleep(random.choice(self._latencies))  # noqa: S311 - not security related

    def analyse(self, lines: list[Line]) -> dict[str, Any]:
        self._wait()
        return DemoEditBrain().analyse(lines)

    def rank_lines(self, lines: list[Line]) -> dict[str, Any]:
        self._wait()
        return DemoEditBrain().rank_lines(lines)


def get_edit_brain(settings: Any) -> EditBrain:
    name = getattr(settings, "edit_llm_provider", "") or settings.llm_provider
    if name == "gemini":
        return GeminiEditBrain(settings.gemini_api_key, settings.gemini_model)
    if name == "ollama":
        return OllamaEditBrain(
            settings.ollama_base_url,
            settings.ollama_model,
            settings.ollama_timeout_seconds,
            settings.ollama_num_ctx,
        )
    if name == "mock":
        return DemoEditBrain()
    if name == "stand_in":
        return StandInEditBrain(
            parse_latencies(getattr(settings, "stand_in_latencies_seconds", ""))
        )
    raise ProviderError(str(name or "llm"), "AI_NOT_CONFIGURED", f"Unknown AI provider '{name}'.")


# --------------------------------------------------------------------------- validation


def _ints(v: Any) -> list[int]:
    return [int(x) for x in v if isinstance(x, (int, float))] if isinstance(v, list) else []


def validate(raw: dict[str, Any], lines: list[Line]) -> dict[str, Any]:
    """Keep only items that point at real lines and say something the speaker said."""
    by = {ln.index: ln for ln in lines}
    out: dict[str, Any] = {
        "retakes": [], "offtopic": [], "hook": None, "captions": [], "images": [],
        "music_mood": "calm", "dropped": 0,
    }  # fmt: skip

    def drop() -> None:
        out["dropped"] += 1

    for r in raw.get("retakes") or []:
        group = sorted({i for i in _ints(r.get("lines")) if i in by})
        keep = r.get("keep")
        if len(group) < 2 or keep not in group:
            drop()
            continue
        out["retakes"].append(
            {"lines": group, "keep": keep, "reason": str(r.get("reason", ""))[:160]}
        )
    for o in raw.get("offtopic") or []:
        a, b = o.get("from"), o.get("to")
        if a not in by or b not in by or b < a or (b - a + 1) > max(3, len(lines) // 3):
            drop()  # never let one item remove a third of the video
            continue
        out["offtopic"].append({"from": a, "to": b, "reason": str(o.get("reason", ""))[:160]})
    if raw.get("hook") in by:
        out["hook"] = raw["hook"]
    seen: set[int] = set()
    for c in raw.get("captions") or []:
        i, text = c.get("line"), " ".join(str(c.get("text", "")).split())
        words = len(text.split())
        if i not in by or i in seen or not text or words > MAX_CAPTION_WORDS:
            drop()
            continue
        src = by[i].text
        if copied(text, src) or grounding(text, src) < MIN_GROUNDING:
            drop()
            continue
        seen.add(i)
        out["captions"].append({"line": i, "text": text})
    for im in (raw.get("images") or [])[:6]:
        i, q = im.get("line"), " ".join(str(im.get("query", "")).split()[:4])
        if i not in by or not q:
            drop()
            continue
        out["images"].append({"line": i, "query": q, "why": str(im.get("why", ""))[:160]})
    if raw.get("music_mood") in MOODS:
        out["music_mood"] = raw["music_mood"]
    return out


def to_suggestions(v: dict[str, Any], lines: list[Line]) -> dict[str, Any]:
    """Validated output as timed items the phone can switch on and off (clip seconds)."""
    by = {ln.index: ln for ln in lines}

    def span(i: int) -> dict[str, Any]:
        ln = by[i]
        return {"clip_id": ln.clip_id, "start": round(ln.start, 3), "end": round(ln.end, 3)}

    cuts = []
    for r in v["retakes"]:
        for i in r["lines"]:
            if i != r["keep"]:
                reason = r["reason"] or "Said again later"
                cuts.append({**span(i), "kind": "cut.retake", "reason": reason, "lines": [i]})
    for o in v["offtopic"]:
        for i in range(o["from"], o["to"] + 1):
            if i in by:
                reason = o["reason"] or "Off topic"
                cuts.append({**span(i), "kind": "cut.offtopic", "reason": reason, "lines": [i]})
    captions = [
        {**span(c["line"]), "text": c["text"], "hook": c["line"] == v["hook"]}
        for c in v["captions"]
    ]
    images = [{**span(im["line"]), "query": im["query"], "why": im["why"]} for im in v["images"]]
    return {
        "version": 1,
        "cuts": cuts,
        "captions": captions,
        "hook": span(v["hook"]) if v["hook"] is not None else None,
        "images": images,
        "music_mood": v["music_mood"],
        "dropped": v["dropped"],
    }


def validate_priorities(
    raw: dict[str, Any], lines: list[Line], provider: str = "edit_brain"
) -> dict[str, Any]:
    """Exactly one priority in 0..1 for every line, or AI_INVALID_OUTPUT if nothing is usable.

    Entries for line numbers that do not exist, repeated entries (the first one wins) and ranks
    that are not numbers in 0..1 are dropped and counted. A line left without a usable rank gets
    DEFAULT_PRIORITY, so omission neither protects nor targets it.
    """
    items = raw.get("priorities") if isinstance(raw, dict) else None
    if not isinstance(items, list):
        raise ProviderError(provider, "AI_INVALID_OUTPUT", "The AI returned unexpected output.")
    known = {ln.index for ln in lines}
    ranks: dict[int, float] = {}
    dropped = 0
    for item in items:
        i: Any = item.get("line") if isinstance(item, dict) else None
        p: Any = item.get("priority") if isinstance(item, dict) else None
        if (
            not isinstance(i, int)
            or isinstance(i, bool)
            or i not in known
            or i in ranks
            or not isinstance(p, (int, float))
            or isinstance(p, bool)
            or not 0.0 <= p <= 1.0  # NaN fails this too
        ):
            dropped += 1
            continue
        ranks[i] = float(p)
    if known and not ranks:
        raise ProviderError(provider, "AI_INVALID_OUTPUT", "The AI did not rank any of the lines.")
    defaulted = len(known) - len(ranks)
    return {
        "priorities": {ln.index: ranks.get(ln.index, DEFAULT_PRIORITY) for ln in lines},
        "defaulted": defaulted,
        "dropped": dropped,
    }
