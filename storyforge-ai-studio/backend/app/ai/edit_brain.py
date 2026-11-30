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
import time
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
        url = (
            f"https://generativelanguage.googleapis.com/v1beta/models/{self._model}:generateContent"
        )
        body = {
            "systemInstruction": {"parts": [{"text": SYSTEM_PROMPT}]},
            "contents": [{"role": "user", "parts": [{"text": prompt_text(lines)}]}],
            "generationConfig": {
                "temperature": 0.3,
                "responseMimeType": "application/json",
                "responseSchema": SCHEMA,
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
        # Ollama's grammar does not know "nullable"; and a capped output length means a small
        # CPU model can never generate for ever (measured: unbounded runs hit the 25-min timeout).
        schema = json.loads(json.dumps(SCHEMA).replace(', "nullable": true', ""))
        payload = {
            "model": self._model,
            "stream": False,
            "format": schema,
            "options": {
                "temperature": 0.2,
                "seed": 7,
                "num_ctx": max(self._ctx, 8192),
                "num_predict": 900,
            },
            "messages": [
                {"role": "system", "content": SYSTEM_PROMPT},
                {"role": "user", "content": prompt_text(lines)},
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
    info = ProviderInfo(kind="story", name="mock", model="demo", runs="demo")

    def analyse(self, lines: list[Line]) -> dict[str, Any]:
        caps = [
            {"line": ln.index, "text": "[DEMO] " + " ".join(ln.text.split()[:3])}
            for ln in lines[::4]
            if ln.text
        ]
        return {"retakes": [], "offtopic": [], "hook": lines[0].index if lines else None,
                "captions": caps[:5], "images": [], "music_mood": "calm"}  # fmt: skip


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
