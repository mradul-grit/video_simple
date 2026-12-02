"""Lip-sync check for AI-sharpened video, frame by frame and by timestamp.

    python check_enhance_sync.py <dir> [<dir>/boundary_*.mp4 pairs are checked too]

<dir> holds cut.mp4 (the phone's lossless cut of the clip's picture), ai.mp4 (the server's
sharpened version of it), and exports of the same edit: orig_*.mp4 with the original picture and
ai_*.mp4 with the AI picture (same suffix). For every frame the moment of the clip it shows is
found by fine-structure matching against cut.mp4; frames are paired by their own timestamps.
In sync means: the same moment at the same time (within 2 ms) in every pair, and the same sound.

Frames are decoded as they are (no conversion to a fixed frame rate): a fixed-rate conversion
duplicates a frame wherever timestamps sit between slots, which shifts every later index and
reads as a one-frame lag that is not there.
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

import cv2
import numpy as np

W, H = 135, 240  # small common size (9:16)
MIN_MARGIN = 0.03  # frames this close to their neighbours can't be told apart: skipped


def pts(path: Path) -> list[float]:
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
         "frame=best_effort_timestamp_time", "-of", "csv=p=0", str(path)],
        capture_output=True, text=True, check=True,
    ).stdout  # fmt: skip
    return [float(x.strip(",")) for x in out.split() if x.strip(", ")]


def frames(path: Path) -> np.ndarray:
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(path), "-fps_mode", "passthrough",
         "-vf", f"scale={W}:{H}:flags=area,format=gray", "-f", "rawvideo", "-"],
        capture_output=True, check=True,
    ).stdout  # fmt: skip
    return np.frombuffer(raw, np.uint8).reshape(-1, H, W).astype(np.float32)


def structure(f: np.ndarray) -> np.ndarray:
    hp = (f - cv2.GaussianBlur(f, (0, 0), 2.0))[8:-8, 8:-8]
    return (hp - hp.mean()) / (hp.std() + 1e-6)


class Reference:
    def __init__(self, path: Path) -> None:
        self.s = [structure(f) for f in frames(path)]

    def moment(self, f: np.ndarray) -> tuple[int, float]:
        """(index of the reference frame it shows, margin over the second best)."""
        t = structure(f)
        scores = np.array([float((t * r).mean()) for r in self.s])
        order = np.argsort(scores)
        return int(order[-1]), float(scores[order[-1]] - scores[order[-2]])


def timeline(ref: Reference, path: Path) -> list[tuple[float, int, float]]:
    fs, ts = frames(path), pts(path)
    if len(fs) != len(ts):
        raise SystemExit(f"{path.name}: {len(fs)} decoded frames but {len(ts)} timestamps")
    t0 = ts[0]
    return [(round(t - t0, 4), *ref.moment(f)) for t, f in zip(ts, fs, strict=True)]


def compare(name: str, a: list, b: list) -> bool:
    """Pairs frames by timestamp (within 2 ms); confident pairs must show the same moment."""
    checked = same = 0
    worst = 0.0
    unmatched = 0
    for t, m, margin in b:
        near = min(a, key=lambda x: abs(x[0] - t))
        if abs(near[0] - t) > 0.002:
            unmatched += 1
            continue
        worst = max(worst, abs(near[0] - t))
        if margin < MIN_MARGIN or near[2] < MIN_MARGIN:
            continue
        checked += 1
        same += near[1] == m
    ok = unmatched == 0 and checked > 0 and same == checked and len(a) == len(b)
    print(
        f"{name}: {len(a)} vs {len(b)} frames, {unmatched} without a partner, largest time difference "
        f"{worst * 1000:.2f} ms, same moment {same}/{checked} (frames with movement) -> {'IN SYNC' if ok else 'NOT IN SYNC'}"
    )
    if not ok:
        print("   first frames A:", [(t, m) for t, m, _ in a[:6]])
        print("   first frames B:", [(t, m) for t, m, _ in b[:6]])
    return ok


def audio(path: Path) -> np.ndarray:
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(path), "-vn", "-ac", "1", "-ar", "8000", "-f", "s16le", "-"],
        capture_output=True, check=True,
    ).stdout  # fmt: skip
    return np.frombuffer(raw, np.int16).astype(np.float64)


def main() -> None:
    d = Path(sys.argv[1])
    ref = Reference(d / "cut.mp4")
    results = [compare("server: phone cut vs AI result", timeline(ref, d / "cut.mp4"), timeline(ref, d / "ai.mp4"))]
    for orig in sorted(d.glob("orig_*.mp4")):
        ai = d / ("ai_" + orig.name[len("orig_") :])
        if not ai.exists():
            continue
        label = orig.stem[len("orig_") :]
        if label.endswith("-msoffset"):
            # Control: the AI picture placed with a millisecond offset (the earlier method), which
            # drops a frame just after a cut. The check must catch it.
            caught = not compare(f"control '{label}' (millisecond offset)", timeline(ref, orig), timeline(ref, ai))
            print(f"   control: the check {'catches' if caught else 'MISSES'} the one-frame slip of the old method")
            results.append(caught)
            continue
        results.append(compare(f"phone export '{label}': original vs AI picture", timeline(ref, orig), timeline(ref, ai)))
        sa, sb = audio(orig), audio(ai)
        same_audio = len(sa) == len(sb) and len(sa) > 0 and float(np.abs(sa - sb).mean()) < 1.0
        print(f"   sound: {len(sa)} vs {len(sb)} samples, identical: {same_audio}")
        results.append(same_audio)
    print("SYNC OK" if all(results) else "SYNC PROBLEM")


if __name__ == "__main__":
    main()
