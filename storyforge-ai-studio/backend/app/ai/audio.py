"""Decode any media file to 16 kHz mono float32 PCM with FFmpeg (argv only, no shell).

faster-whisper's own decoder relies on PyAV, whose API changes between releases (PyAV 19
rejects the arguments faster-whisper 1.2.1 passes). FFmpeg is already the renderer's
dependency, so transcription uses it too.
"""

from __future__ import annotations

import subprocess
from pathlib import Path
from typing import Any

SAMPLE_RATE = 16_000


class AudioDecodeError(RuntimeError):
    pass


def decode_pcm(path: Path, timeout_seconds: int = 600) -> Any:
    """Return a numpy float32 array of the file's audio (mono, 16 kHz)."""
    import numpy as np

    try:
        proc = subprocess.run(
            ["ffmpeg", "-nostdin", "-v", "error", "-protocol_whitelist", "file", "-i", str(path),
             "-vn", "-ac", "1", "-ar", str(SAMPLE_RATE), "-f", "f32le", "-"],
            capture_output=True, timeout=timeout_seconds, check=False,
        )  # fmt: skip
    except subprocess.TimeoutExpired as exc:
        raise AudioDecodeError("Reading the audio took too long.") from exc
    except FileNotFoundError as exc:
        raise AudioDecodeError("FFmpeg is not installed on the worker.") from exc
    if proc.returncode != 0:
        raise AudioDecodeError("The audio track could not be read.")
    return np.frombuffer(proc.stdout, dtype=np.float32)
