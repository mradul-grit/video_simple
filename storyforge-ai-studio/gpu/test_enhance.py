"""Real model on a tiny clip (runs on CPU in a few minutes):

    docker run --rm -v %CD%/gpu:/srv storyforge-gpu python -m pytest -q test_enhance.py

Checks: frame count and every timestamp kept (sound stays in sync), output size and rotation,
real detail added (sharper than plain bicubic scaling), stop requests honoured.
"""

from __future__ import annotations

import subprocess
from pathlib import Path

import numpy as np
import pytest

from enhance import ENHANCER


def _clip(path: Path, w: int, h: int, seconds: float) -> None:
    # Uneven frame times (like phone recordings): 30 fps with every 7th frame late.
    subprocess.run(
        ["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", f"testsrc=size={w * 4}x{h * 4}:rate=30:duration={seconds}",
         # Detailed pattern, then made soft and small like a heavily compressed phone clip.
         "-vf", f"scale={w}:{h}:flags=area,setpts='PTS+if(eq(mod(N,7),6),0.4/TB/30,0)'", "-fps_mode", "passthrough",
         "-c:v", "libx264", "-crf", "30", "-pix_fmt", "yuv420p", str(path)],
        check=True,
    )  # fmt: skip


def _pts(path: Path) -> list[float]:
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "frame=pts_time", "-of", "csv=p=0", str(path)],
        capture_output=True, text=True, check=True,
    ).stdout  # fmt: skip
    return [round(float(x.strip(",")), 4) for x in out.split() if x.strip(", ")]


def _edit_list_media_times(data: bytes) -> list[int]:
    """media_time of every edit list entry in an MP4 (empty when there is no edit list)."""
    import struct

    i = data.find(b"elst")
    if i < 0:
        return []
    version, count = data[i + 4], struct.unpack(">I", data[i + 8 : i + 12])[0]
    p, out = i + 12, []
    for _ in range(count):
        if version == 1:
            out.append(struct.unpack(">q", data[p + 8 : p + 16])[0])
            p += 20
        else:
            out.append(struct.unpack(">i", data[p + 4 : p + 8])[0])
            p += 12
    return out


def _frame(path: Path, w: int, h: int, idx: int) -> np.ndarray:
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(path), "-vf", f"select=eq(n\\,{idx})", "-frames:v", "1",
         "-f", "rawvideo", "-pix_fmt", "gray", "-"], capture_output=True, check=True,
    ).stdout  # fmt: skip
    return np.frombuffer(raw, np.uint8).reshape(h, w).astype(np.float32)


def _sharpness(img: np.ndarray) -> float:
    """Fine-detail energy: mean absolute Laplacian (the benchmark's detail measure)."""
    lap = 4 * img[1:-1, 1:-1] - img[:-2, 1:-1] - img[2:, 1:-1] - img[1:-1, :-2] - img[1:-1, 2:]
    return float(np.mean(np.abs(lap)))


def test_keeps_every_timestamp_and_adds_detail(tmp_path: Path) -> None:
    src, dst = tmp_path / "in.mp4", tmp_path / "out.mp4"
    _clip(src, 160, 96, 0.6)
    stats = ENHANCER.run(src, dst, out_w=320, out_h=192)
    assert stats.frames == 18
    assert _pts(dst) == _pts(src)  # same frames at the same moments
    out = _frame(dst, 320, 192, 9)
    # Plain bicubic x2 of the same frame, for comparison.
    bic = tmp_path / "bic.mp4"
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(src), "-vf", "scale=320:192:flags=bicubic",
                    "-fps_mode", "passthrough", "-c:v", "libx264", "-crf", "18", str(bic)], check=True)  # fmt: skip
    assert _sharpness(out) > _sharpness(_frame(bic, 320, 192, 9)) * 1.1


def test_rotation_gives_display_orientation(tmp_path: Path) -> None:
    src, dst = tmp_path / "in.mp4", tmp_path / "out.mp4"
    _clip(src, 128, 72, 0.2)
    stats = ENHANCER.run(src, dst, out_w=144, out_h=256, rotation=90)
    assert (stats.in_w, stats.in_h) == (72, 128)
    assert (stats.out_w, stats.out_h) == (144, 256)


def test_stops_when_asked(tmp_path: Path) -> None:
    src, dst = tmp_path / "in.mp4", tmp_path / "out.mp4"
    _clip(src, 64, 64, 0.2)
    with pytest.raises(InterruptedError):
        ENHANCER.run(src, dst, out_w=128, out_h=128, should_stop=lambda: True)


def test_refuses_oversized_output(tmp_path: Path) -> None:
    src, dst = tmp_path / "in.mp4", tmp_path / "out.mp4"
    _clip(src, 64, 64, 0.1)
    with pytest.raises(ValueError):
        ENHANCER.run(src, dst, out_w=3840, out_h=2160)


def test_no_b_frames_so_the_file_needs_no_edit_list(tmp_path: Path) -> None:
    """Presentation order = decode order: every packet's pts equals its dts, and the first frame is
    at 0 without an edit list (Android's own extractor ignores edit lists)."""
    src, dst = tmp_path / "in.mp4", tmp_path / "out.mp4"
    _clip(src, 64, 64, 0.5)
    ENHANCER.run(src, dst, out_w=128, out_h=128)
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts,dts",
         "-of", "csv=p=0", str(dst)], capture_output=True, text=True, check=True,
    ).stdout  # fmt: skip
    pairs = [line.strip(",").split(",") for line in out.split() if line.strip(", ")]
    assert pairs and all(p == d for p, d in pairs)
    types = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "frame=pict_type",
         "-of", "csv=p=0", str(dst)], capture_output=True, text=True, check=True,
    ).stdout  # fmt: skip
    assert "B" not in types
    assert _edit_list_media_times(dst.read_bytes()) in ([], [0])  # no shift of the start