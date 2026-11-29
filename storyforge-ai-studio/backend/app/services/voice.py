"""Voice clarity: cleaned, level-matched versions of a clip's voice.

Both outputs stay sample-aligned with the input (no trimming, no time stretch), so the phone
can swap them in for the clip's own audio over the same source ranges.

- clean:  denoise + rumble cut + two-pass loudness normalisation to -14 LUFS, -1.5 dBTP
- studio: clean + gentle presence EQ, compression and de-essing

The denoiser sits behind `Denoiser` so a neural model (DeepFilterNet) can replace the
FFmpeg spectral denoiser without touching the rest.

SECURITY: argv arrays, no shell; only numbers we format ourselves enter filter strings.
"""

from __future__ import annotations

import json
import re
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Protocol

TARGET_LUFS = -14.0
TRUE_PEAK = -1.5
LRA = 11.0
SAMPLE_RATE = 48_000
BITRATE = "128k"


class VoiceError(RuntimeError):
    pass


@dataclass(frozen=True)
class VoiceOutputs:
    clean: Path
    studio: Path
    measured_lufs: float | None


class Denoiser(Protocol):
    """Returns an FFmpeg filter chain fragment that removes background noise."""

    name: str

    def filter(self) -> str: ...


class FfmpegDenoiser:
    """FFT denoiser with noise-floor tracking; light enough for any CPU."""

    name = "ffmpeg-afftdn"

    def filter(self) -> str:
        return "afftdn=nr=12:nf=-50:tn=1"


def _run(cmd: list[str], timeout: int) -> subprocess.CompletedProcess[str]:
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, check=False)
    except FileNotFoundError as exc:
        raise VoiceError("FFmpeg is not installed on the worker.") from exc
    except subprocess.TimeoutExpired as exc:
        raise VoiceError("Voice cleanup timed out.") from exc
    if r.returncode != 0:
        raise VoiceError("Voice cleanup could not read the audio.")
    return r


_JSON = re.compile(r"\{[^{}]*\"input_i\"[^{}]*\}", re.S)


def _measure(src: Path, pre: str, timeout: int) -> dict[str, str]:
    """First loudnorm pass: measure the signal after `pre`."""
    af = f"{pre},loudnorm=I={TARGET_LUFS:.1f}:TP={TRUE_PEAK:.1f}:LRA={LRA:.1f}:print_format=json"
    cmd = ["ffmpeg", "-nostdin", "-hide_banner", "-protocol_whitelist", "file",
           "-i", str(src), "-vn", "-af", af, "-f", "null", "-"]  # fmt: skip
    r = _run(cmd, timeout)
    m = _JSON.search(r.stderr)
    if m is None:
        raise VoiceError("Loudness could not be measured.")
    return json.loads(m.group(0))


def _num(value: str, default: float) -> float:
    try:
        v = float(value)
    except (TypeError, ValueError):
        return default
    return v if v == v and abs(v) != float("inf") else default  # NaN / inf from silent input


def _render(src: Path, dst: Path, pre: str, m: dict[str, str], timeout: int) -> None:
    loud = (
        f"loudnorm=I={TARGET_LUFS:.1f}:TP={TRUE_PEAK:.1f}:LRA={LRA:.1f}"
        f":measured_I={_num(m.get('input_i', ''), -24):.2f}"
        f":measured_TP={_num(m.get('input_tp', ''), -6):.2f}"
        f":measured_LRA={_num(m.get('input_lra', ''), 7):.2f}"
        f":measured_thresh={_num(m.get('input_thresh', ''), -34):.2f}"
        f":offset={_num(m.get('target_offset', ''), 0):.2f}:linear=true"
    )
    # loudnorm resamples to 192 kHz internally; bring it back to 48 kHz mono.
    af = f"{pre},{loud},aresample={SAMPLE_RATE},aformat=channel_layouts=mono"
    dst.parent.mkdir(parents=True, exist_ok=True)
    cmd = ["ffmpeg", "-nostdin", "-hide_banner", "-y", "-protocol_whitelist", "file",
           "-i", str(src), "-vn", "-af", af, "-c:a", "aac", "-b:a", BITRATE,
           "-ar", str(SAMPLE_RATE), "-ac", "1", "-movflags", "+faststart", str(dst)]  # fmt: skip
    _run(cmd, timeout)


def clean_voice(
    src: Path, out_dir: Path, denoiser: Denoiser | None = None, timeout: int = 900
) -> VoiceOutputs:
    d = denoiser or FfmpegDenoiser()
    clean_pre = f"highpass=f=70,{d.filter()}"
    # Presence lift around 3 kHz, light compression, then tame sibilance.
    studio_pre = (
        f"{clean_pre},equalizer=f=180:t=q:w=1.2:g=-1.5,equalizer=f=3200:t=q:w=1.0:g=2.5,"
        "acompressor=threshold=0.089:ratio=3:attack=8:release=120:makeup=1.5,deesser=i=0.4"
    )
    m_clean = _measure(src, clean_pre, timeout)
    clean = out_dir / "clean.m4a"
    _render(src, clean, clean_pre, m_clean, timeout)
    m_studio = _measure(src, studio_pre, timeout)
    studio = out_dir / "studio.m4a"
    _render(src, studio, studio_pre, m_studio, timeout)
    lufs = _num(m_clean.get("input_i", ""), float("nan"))
    return VoiceOutputs(
        clean=clean, studio=studio, measured_lufs=None if lufs != lufs else round(lufs, 1)
    )
