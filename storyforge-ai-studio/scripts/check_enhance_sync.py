"""Frame alignment of an AI export against the original export of the same edit.

Both exports cover the same output time; one shows the original picture, the other the AI one.
The mean brightness of each frame moves the same way in both (the AI picture is the same scene),
so the lag with the highest correlation is the picture offset in frames: 0 means lip sync is kept.
The sound tracks must be the same too (both come from the original clip).
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

import numpy as np


def luma_curve(path: Path) -> np.ndarray:
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(path), "-vf", "scale=32:56,format=gray", "-f", "rawvideo", "-"],
        capture_output=True, check=True,
    ).stdout  # fmt: skip
    frames = np.frombuffer(raw, np.uint8).reshape(-1, 56 * 32).astype(np.float64)
    return frames.mean(axis=1)


def audio(path: Path) -> np.ndarray:
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(path), "-vn", "-ac", "1", "-ar", "8000", "-f", "s16le", "-"],
        capture_output=True, check=True,
    ).stdout  # fmt: skip
    return np.frombuffer(raw, np.int16).astype(np.float64)


def main() -> None:
    d = Path(sys.argv[1])
    a, b = luma_curve(d / "orig_export.mp4"), luma_curve(d / "ai_export.mp4")
    n = min(len(a), len(b))
    a, b = a[:n] - a[:n].mean(), b[:n] - b[:n].mean()
    best = max(range(-4, 5), key=lambda k: float(np.dot(a[max(0, k) : n + min(0, k)], b[max(0, -k) : n - max(0, k)])))
    corr = float(np.corrcoef(a, b)[0, 1])
    print(f"frames {n} | best lag {best} frames | correlation at lag 0: {corr:.3f}")
    sa, sb = audio(d / "orig_export.mp4"), audio(d / "ai_export.mp4")
    m = min(len(sa), len(sb))
    diff = float(np.abs(sa[:m] - sb[:m]).mean()) if m else float("nan")
    print(f"audio samples {len(sa)} vs {len(sb)} | mean abs difference {diff:.1f} (of 32768)")
    print("SYNC OK" if best == 0 and corr > 0.8 else "SYNC PROBLEM")


if __name__ == "__main__":
    main()
