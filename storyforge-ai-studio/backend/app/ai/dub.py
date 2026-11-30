"""Dubbing providers: timing-aware translation and speech in the user's cloned voice.

Translator: Gemini (cloud) or a labelled demo. Voice: the StoryForge GPU service (Chatterbox
Multilingual, MIT; see gpu/app.py) or a labelled demo that makes tones. Like every provider here,
a real provider that fails raises ProviderError; demo output is never substituted silently.
See docs/DUBBING.md.
"""

from __future__ import annotations

import json
import subprocess
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Protocol

import httpx

from app.ai.base import ProviderError, ProviderInfo
from app.ai.retry import RETRY_STATUSES, backoff_delay, retry_after_seconds

# Target languages the voice model speaks (a subset of Chatterbox Multilingual's 23), with a
# typical speaking rate in characters per second, used as the translation's length budget.
DUB_LANGUAGES: dict[str, tuple[str, float]] = {
    "en": ("English", 14.0),
    "hi": ("Hindi", 13.0),
    "es": ("Spanish", 15.0),
    "fr": ("French", 15.0),
    "de": ("German", 14.0),
    "pt": ("Portuguese", 15.0),
    "it": ("Italian", 15.0),
    "ru": ("Russian", 13.0),
    "ar": ("Arabic", 12.0),
    "tr": ("Turkish", 14.0),
    "nl": ("Dutch", 14.0),
    "pl": ("Polish", 13.0),
    "ja": ("Japanese", 7.0),
    "ko": ("Korean", 7.0),
    "zh": ("Chinese", 5.0),
}


@dataclass(frozen=True)
class Line:
    index: int
    text: str
    seconds: float  # time available for the spoken translation


def char_rate(language: str) -> float:
    return DUB_LANGUAGES.get(language, ("", 14.0))[1]


def char_budget(seconds: float, language: str) -> int:
    rate = DUB_LANGUAGES.get(language, ("", 14.0))[1]
    return max(8, int(seconds * rate))


class Translator(Protocol):
    info: ProviderInfo

    def translate(self, lines: list[Line], source: str, target: str) -> dict[int, str]: ...


class DubVoice(Protocol):
    info: ProviderInfo

    def speak(self, text: str, language: str, reference: Path) -> bytes:
        """WAV bytes of [text] spoken in [language] with the voice of [reference]."""
        ...


# ---------------------------------------------------------------- translation

SYSTEM_PROMPT = """You translate the spoken lines of a person's video so they can be dubbed in \
their own voice. Rules:
- Translate each line into natural, conversational TARGET language, as the speaker would say it \
on camera. Keep the meaning; add nothing; drop filler words (um, uh, like).
- Each line has a character budget. Stay within it so the line fits the same time on screen. \
Prefer shorter, simpler wording over a literal translation.
- Keep names, brands and numbers. Write numbers the way they are spoken.
- Hindi: Devanagari script, everyday spoken Hindi (common English words may stay in English \
when that is how people talk). Other languages: their usual script.
- Return every line index exactly once."""

SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "lines": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {"i": {"type": "integer"}, "text": {"type": "string"}},
                "required": ["i", "text"],
            },
        }
    },
    "required": ["lines"],
}


def translation_prompt(lines: list[Line], source: str, target: str) -> str:
    src = DUB_LANGUAGES.get(source, (source or "the original language", 0))[0]
    tgt = DUB_LANGUAGES[target][0]
    rows = [
        {"i": ln.index, "text": ln.text, "max_chars": char_budget(ln.seconds, target)}
        for ln in lines
    ]
    return f"Source language: {src}\nTARGET language: {tgt}\nLines:\n" + json.dumps(
        rows, ensure_ascii=False
    )


def parse_translation(raw: dict[str, Any], lines: list[Line]) -> dict[int, str]:
    wanted = {ln.index for ln in lines}
    out: dict[int, str] = {}
    for item in raw.get("lines") or []:
        if not isinstance(item, dict):
            continue
        i, text = item.get("i"), " ".join(str(item.get("text") or "").split())
        if isinstance(i, int) and i in wanted and text:
            out[i] = text[:600]
    missing = wanted - out.keys()
    if len(missing) > max(1, len(wanted) // 10):
        raise ProviderError("gemini", "AI_INVALID_OUTPUT", "The translation came back incomplete.")
    return out


class GeminiTranslator:
    def __init__(self, api_key: str, model: str, timeout_seconds: int = 120) -> None:
        if not api_key:
            raise ProviderError(
                "gemini", "AI_NOT_CONFIGURED", "The Gemini API key is not set on this server."
            )
        self._key, self._model, self._timeout = api_key, model, timeout_seconds
        self.info = ProviderInfo(kind="story", name="gemini", model=model, runs="cloud")

    def translate(self, lines: list[Line], source: str, target: str) -> dict[int, str]:
        out: dict[int, str] = {}
        for start in range(0, len(lines), 80):  # long videos: a few calls, never one huge one
            batch = lines[start : start + 80]
            out.update(
                parse_translation(self._call(translation_prompt(batch, source, target)), batch)
            )
        return out

    def _call(self, prompt: str) -> dict[str, Any]:
        url = (
            f"https://generativelanguage.googleapis.com/v1beta/models/{self._model}:generateContent"
        )
        body = {
            "systemInstruction": {"parts": [{"text": SYSTEM_PROMPT}]},
            "contents": [{"role": "user", "parts": [{"text": prompt}]}],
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
                raise ProviderError("gemini", "AI_TIMEOUT", "Translation took too long.") from exc
            except httpx.HTTPError as exc:
                raise ProviderError(
                    "gemini", "AI_UNAVAILABLE", "Translation is not reachable."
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
                    "gemini", "AI_UNAVAILABLE", "Translation is busy. Try again shortly."
                )
            if r.status_code != 200:
                raise ProviderError("gemini", "AI_FAILED", f"Translation failed ({r.status_code}).")
            try:
                text = r.json()["candidates"][0]["content"]["parts"][0]["text"]
                data = json.loads(text)
            except (KeyError, IndexError, ValueError) as exc:
                raise ProviderError(
                    "gemini", "AI_INVALID_OUTPUT", "Translation returned no answer."
                ) from exc
            if not isinstance(data, dict):
                raise ProviderError(
                    "gemini", "AI_INVALID_OUTPUT", "Translation returned no answer."
                )
            return data
        raise ProviderError("gemini", "AI_UNAVAILABLE", "Translation is busy. Try again shortly.")


class DemoTranslator:
    info = ProviderInfo(kind="story", name="mock", model="demo", runs="demo")

    def translate(self, lines: list[Line], source: str, target: str) -> dict[int, str]:
        return {ln.index: f"[DEMO {target}] {ln.text}" for ln in lines}


# ---------------------------------------------------------------- voice


class GpuServiceVoice:
    """The StoryForge GPU service (gpu/app.py). Stateless; sends the reference with each call."""

    def __init__(self, base_url: str, token: str, timeout_seconds: int = 300) -> None:
        if not base_url or not token:
            raise ProviderError(
                "dub_gpu", "AI_NOT_CONFIGURED", "The voice service is not set up on this server."
            )
        self._url, self._token, self._timeout = base_url.rstrip("/"), token, timeout_seconds
        self.info = ProviderInfo(
            kind="story", name="chatterbox", model="multilingual", runs="cloud"
        )

    def speak(self, text: str, language: str, reference: Path) -> bytes:
        ref = reference.read_bytes()
        last: ProviderError | None = None
        # A serverless GPU may need minutes to start and load the model: keep trying with growing
        # waits (about 5 minutes in all) before giving up on a line.
        for attempt in range(7):
            try:
                r = httpx.post(
                    f"{self._url}/v1/tts",
                    data={"text": text, "language": language},
                    files={"reference": ("reference.wav", ref, "audio/wav")},
                    headers={"Authorization": f"Bearer {self._token}"},
                    timeout=self._timeout,
                )
            except httpx.TimeoutException as exc:
                raise ProviderError(
                    "dub_gpu", "AI_TIMEOUT", "The voice service took too long."
                ) from exc
            except httpx.HTTPError:
                last = ProviderError(
                    "dub_gpu", "AI_UNAVAILABLE", "The voice service is not reachable."
                )
                time.sleep(backoff_delay(attempt, base=4.0, cap=60.0))
                continue
            if r.status_code in (401, 403):
                raise ProviderError(
                    "dub_gpu", "AI_NOT_CONFIGURED", "The voice service refused the request."
                )
            if r.status_code in RETRY_STATUSES:
                last = ProviderError(
                    "dub_gpu", "AI_UNAVAILABLE", "The voice service is busy or starting."
                )
                hint = retry_after_seconds(r.headers)
                time.sleep(backoff_delay(attempt, base=4.0, cap=60.0, hint=hint))
                continue
            if r.status_code != 200 or not r.content.startswith(b"RIFF"):
                raise ProviderError(
                    "dub_gpu", "AI_FAILED", f"The voice service failed ({r.status_code})."
                )
            return r.content
        raise last or ProviderError(
            "dub_gpu", "AI_UNAVAILABLE", "The voice service is not reachable."
        )


class DemoVoice:
    """A tone per line, as long as the speech would roughly be. Labelled as demo output."""

    info = ProviderInfo(kind="story", name="mock", model="demo", runs="demo")

    def speak(self, text: str, language: str, reference: Path) -> bytes:
        seconds = max(0.3, len(text) / DUB_LANGUAGES.get(language, ("", 14.0))[1])
        r = subprocess.run(
            [
                "ffmpeg",
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                f"sine=frequency=330:duration={seconds:.2f}",
                "-ac",
                "1",
                "-ar",
                "24000",
                "-f",
                "wav",
                "-",
            ],
            capture_output=True,
            timeout=60,
            check=True,
        )
        return r.stdout


def get_translator(settings: Any) -> Translator:
    name = settings.dub_translator or ("gemini" if settings.gemini_api_key else "mock")
    if name == "gemini":
        return GeminiTranslator(settings.gemini_api_key, settings.gemini_model)
    if name == "mock":
        return DemoTranslator()
    raise ProviderError("dub", "AI_NOT_CONFIGURED", f"Unknown translator {name}.")


def get_dub_voice(settings: Any) -> DubVoice:
    if settings.dub_provider == "gpu":
        return GpuServiceVoice(
            settings.dub_gpu_url, settings.dub_gpu_token, settings.dub_gpu_timeout_seconds
        )
    if settings.dub_provider == "mock":
        return DemoVoice()
    raise ProviderError(
        "dub", "AI_NOT_CONFIGURED", f"Unknown voice provider {settings.dub_provider}."
    )
