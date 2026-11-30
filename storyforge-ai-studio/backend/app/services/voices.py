"""A user's AI voice: the consent sentence they read, checked, and prepared as a voice sample.

The recording does two jobs. It is the consent record (the server transcribes it and accepts it
only when the sentence was really said), and it is the reference the voice model imitates.
There is deliberately no way to make a voice from any other audio.
"""

from __future__ import annotations

import difflib
import re
import subprocess
import unicodedata
from pathlib import Path

CONSENT_LANGUAGES = ("en", "hi")
MIN_SAMPLE_SECONDS = 4.0
MAX_SAMPLE_SECONDS = 20.0
CONSENT_THRESHOLD = 0.7

# The part after the name is what is checked: names are often misheard.
_CONSENT = {
    "en": (
        "My name is {name}.",
        "I agree that StoryForge may create an AI version of my voice, "
        "to dub videos that I make myself.",
    ),
    "hi": (
        "मेरा नाम {name} है।",
        "मेरी सहमति है कि StoryForge मेरी आवाज़ का AI रूप बनाए, सिर्फ़ मेरे अपने वीडियो डब करने के लिए।",
    ),
}


class SampleError(RuntimeError):
    """The recording cannot be used; the message is safe to show."""


def consent_text(language: str, name: str) -> str:
    intro, body = _CONSENT.get(language, _CONSENT["en"])
    return f"{intro.format(name=name.strip())} {body}"


def _words(text: str) -> list[str]:
    text = unicodedata.normalize("NFC", text.lower())
    # Letters, digits and Indic combining marks; everything else separates words.
    return [w for w in re.split(r"[^\w\u0900-\u097f]+", text) if w]


def consent_score(heard: str, language: str) -> float:
    """Share of the consent sentence's words that were heard (each fuzzily, ASR makes slips)."""
    expected = _words(_CONSENT.get(language, _CONSENT["en"])[1])
    got = _words(heard)
    if not expected or not got:
        return 0.0
    found = sum(
        1 for w in expected if w in got or difflib.get_close_matches(w, got, n=1, cutoff=0.75)
    )
    return round(found / len(expected), 3)


def _duration(path: Path) -> float:
    r = subprocess.run(
        [
            "ffprobe",
            "-v",
            "error",
            "-protocol_whitelist",
            "file",
            "-show_entries",
            "format=duration",
            "-of",
            "csv=p=0",
            str(path),
        ],
        capture_output=True,
        text=True,
        timeout=60,
    )
    try:
        return float(r.stdout.strip())
    except ValueError:
        return 0.0


def prepare_sample(src: Path, dst: Path, timeout: int = 120) -> float:
    """Mono 24 kHz WAV, leading/trailing silence and hum removed, even level, at most 20 s.

    Returns its length in seconds. Raises SampleError for recordings that are too short.
    """
    dst.parent.mkdir(parents=True, exist_ok=True)
    trim = "silenceremove=start_periods=1:start_threshold=-45dB:start_silence=0.15"
    chain = (
        f"highpass=f=70,afftdn=nf=-25,{trim},areverse,{trim},areverse,loudnorm=I=-18:TP=-2:LRA=11"
    )
    r = subprocess.run(
        [
            "ffmpeg",
            "-v",
            "error",
            "-protocol_whitelist",
            "file",
            "-y",
            "-i",
            str(src),
            "-af",
            chain,
            "-ac",
            "1",
            "-ar",
            "24000",
            "-t",
            str(MAX_SAMPLE_SECONDS),
            "-c:a",
            "pcm_s16le",
            str(dst),
        ],
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    if r.returncode != 0 or not dst.exists():
        raise SampleError("The recording could not be read. Record it again.")
    seconds = _duration(dst)
    if seconds < MIN_SAMPLE_SECONDS:
        raise SampleError("The recording is too short. Read the whole sentence.")
    return round(seconds, 2)
