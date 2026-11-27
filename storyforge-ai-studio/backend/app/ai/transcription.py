"""Transcription providers: faster-whisper (real, local CPU/GPU) and a labelled demo provider."""

from __future__ import annotations

import logging
import math
import re
import threading
import time
from pathlib import Path
from typing import Any

from app.ai.audio import AudioDecodeError, decode_pcm
from app.ai.base import ProviderError, ProviderInfo, Segment, Transcript, Word

logger = logging.getLogger(__name__)

# Whisper drops disfluencies unless the prompt contains them; this prompt (from OpenAI's prompting
# guide) keeps "um", "uh" and "like" in the transcript so filler detection has words to find.
FILLER_PROMPT = "Umm, let me think like, hmm... Okay, here's what I'm, like, thinking."

# The language codes Whisper accepts: faster_whisper.tokenizer._LANGUAGE_CODES (1.2.1), kept here
# because the API image does not install faster-whisper. tests/test_whisper_language.py checks
# the two lists match wherever faster-whisper is installed.
WHISPER_LANGUAGES = frozenset(
    "af am ar as az ba be bg bn bo br bs ca cs cy da de el en es et eu fa fi fo fr gl gu ha haw "
    "he hi hr ht hu hy id is it ja jw ka kk km kn ko la lb ln lo lt lv mg mi mk ml mn mr ms mt my "
    "ne nl nn no oc pa pl ps pt ro ru sa sd si sk sl sn so sq sr su sv sw ta te tg th tk tl tr tt "
    "uk ur uz vi yi yo zh yue".split()
)
# Other codes for the same languages (deprecated ISO 639 codes and macrolanguage forms).
_LANGUAGE_ALIASES = {"iw": "he", "in": "id", "ji": "yi", "jv": "jw", "nb": "no", "fil": "tl"}
# Mixed-language preferences have no single Whisper code: Whisper detects the language itself.
_MIXED_LANGUAGES = frozenset({"hi-en"})
_SUBTAG = re.compile(r"[a-z0-9]{1,8}")


def whisper_language(preference: str | None) -> str | None:
    """The Whisper language code for a project's language preference, or None to auto-detect.

    Locale identifiers keep only their language: "en-IN" -> "en", "hi_IN" -> "hi",
    "zh-Hant-TW" -> "zh". None, "" and "auto" mean automatic detection. A language Whisper
    does not support, or a malformed identifier, raises instead of falling back to a
    different language (a wrong language produces a confidently wrong transcript).
    """
    raw = (preference or "").strip()
    pref = raw.lower().replace("_", "-")
    if pref in ("", "auto") or pref in _MIXED_LANGUAGES:
        return None
    subtags = pref.split("-")
    primary = _LANGUAGE_ALIASES.get(subtags[0], subtags[0])
    if (
        not 2 <= len(subtags[0]) <= 3
        or not subtags[0].isalpha()
        or not all(_SUBTAG.fullmatch(s) for s in subtags)
        or primary not in WHISPER_LANGUAGES
    ):
        raise ProviderError(
            "faster_whisper",
            "AI_UNSUPPORTED_LANGUAGE",
            f"Speech recognition does not support the language setting '{raw[:20]}'. "
            "Set the project's language to Detect automatically or a supported language.",
        )
    return primary


class DemoTranscriber:
    """Placeholder transcript for development and tests. Every line is marked [DEMO]."""

    info = ProviderInfo(kind="transcription", name="mock", model=None, runs="demo")

    def transcribe(
        self, media_path: Path, *, duration: float | None, language: str | None
    ) -> Transcript:
        # The demo script spans 25 s; squeeze it into shorter clips so nothing passes the end.
        scale = min(1.0, duration / 25.0) if duration else 1.0
        script = [
            (0.0, 4.5, "[DEMO] Hello everyone and welcome to this tutorial.", 0.92),
            (4.5, 9.2, "[DEMO] Today we are going to explore a fascinating topic.", 0.89),
            (9.2, 11.0, "", None),
            (
                11.0,
                18.5,
                "[DEMO] The key insight is that visual context helps the audience "
                "understand complex ideas much more quickly.",
                0.95,
            ),  # fmt: skip
            (18.5, 25.0, "[DEMO] So let me show you how to do that step by step.", 0.91),
        ]
        segments: list[Segment] = [
            {
                "start_seconds": round(s * scale, 3),
                "end_seconds": round(e * scale, 3),
                "text": text,
                "language": "en",
                "confidence": conf,
                "is_speech": bool(text),
                "words": None,
            }
            for s, e, text, conf in script
        ]
        return Transcript(segments, "en", None, 0.0)


# One model per (path, compute type, threads) per worker process: loading takes seconds.
_MODELS: dict[tuple[str, str, int], Any] = {}
_LOCK = threading.Lock()


class FasterWhisperTranscriber:
    def __init__(
        self,
        model: str,
        *,
        model_dir: str = "",
        device: str = "cpu",
        compute_type: str = "int8",
        cpu_threads: int = 0,
        beam_size: int = 5,
        keep_fillers: bool = True,
        vad_filter: bool = True,
    ) -> None:
        self.model_name = model
        # A model downloaded into WHISPER_MODEL_DIR/<name> is used offline; otherwise the
        # name is passed to faster-whisper (which may download it).
        local = Path(model_dir) / model if model_dir else None
        self.model_ref = str(local) if local and (local / "model.bin").exists() else model
        self.device, self.compute_type = device, compute_type
        self.cpu_threads, self.beam_size, self.keep_fillers = cpu_threads, beam_size, keep_fillers
        self.vad_filter = vad_filter
        self.info = ProviderInfo(
            kind="transcription", name="faster_whisper", model=f"{model} ({compute_type})",
            runs="local",
        )  # fmt: skip

    def _model(self) -> Any:
        try:
            from faster_whisper import WhisperModel
        except ImportError as exc:
            raise ProviderError(
                "faster_whisper", "AI_NOT_CONFIGURED",
                "Speech recognition is not installed on this server.",
            ) from exc  # fmt: skip
        key = (self.model_ref, self.compute_type, self.cpu_threads)
        with _LOCK:
            if key not in _MODELS:
                try:
                    _MODELS[key] = WhisperModel(
                        self.model_ref, device=self.device, compute_type=self.compute_type,
                        cpu_threads=self.cpu_threads,
                    )  # fmt: skip
                except Exception as exc:  # missing files, unsupported compute type, no memory
                    logger.exception("loading whisper model %s failed", self.model_ref)
                    raise ProviderError(
                        "faster_whisper", "AI_MODEL_MISSING",
                        f"The speech model '{self.model_name}' could not be loaded.",
                    ) from exc  # fmt: skip
            return _MODELS[key]

    def transcribe(
        self, media_path: Path, *, duration: float | None, language: str | None
    ) -> Transcript:
        # Before loading the model: an unusable language setting fails fast and clearly.
        whisper_lang = whisper_language(language)
        model = self._model()
        try:
            audio = decode_pcm(media_path)
        except AudioDecodeError as exc:
            raise ProviderError("faster_whisper", "AI_FAILED", str(exc)) from exc
        started = time.perf_counter()
        try:
            raw, info = model.transcribe(
                audio,
                language=whisper_lang,
                beam_size=self.beam_size,
                word_timestamps=True,
                initial_prompt=FILLER_PROMPT if self.keep_fillers else None,
                # Skips non-speech so Whisper cannot "hear" words in silence, tones or music.
                # Timestamps stay on the original timeline (faster-whisper maps them back).
                vad_filter=self.vad_filter,
            )
            segments = [_segment(s, info.language) for s in raw]  # decoding happens here
            if self.vad_filter and not segments:
                logger.info("no speech detected in %s", media_path.name)
        except MemoryError as exc:
            raise ProviderError(
                "faster_whisper",
                "AI_FAILED",
                "The server ran out of memory transcribing this video.",
            ) from exc
        except Exception as exc:
            logger.exception("whisper transcription failed")
            raise ProviderError(
                "faster_whisper", "AI_FAILED", "Speech recognition failed."
            ) from exc
        return Transcript(
            [s for s in segments if s["text"]],
            info.language,
            float(info.language_probability),
            time.perf_counter() - started,
        )


def _segment(seg: Any, language: str) -> Segment:
    words: list[Word] = [
        {"word": w.word.strip(), "start": round(w.start, 3), "end": round(w.end, 3),
         "prob": round(w.probability, 3)}
        for w in (seg.words or []) if w.word.strip()
    ]  # fmt: skip
    # Confidence on a 0..1 scale: mean word probability, or exp(avg log-prob) without words.
    if words:
        confidence = sum(w["prob"] for w in words) / len(words)
    else:
        confidence = math.exp(min(0.0, seg.avg_logprob))
    return {
        "start_seconds": round(seg.start, 3),
        "end_seconds": round(seg.end, 3),
        "text": seg.text.strip(),
        "language": language,
        "confidence": round(confidence, 3),
        "is_speech": True,
        "words": words or None,
    }
