"""Video plumbing for AI sharpening: check the upload, cut it into pieces on key frames (no
re-encoding), and join the sharpened pieces back with every frame at its original moment.

Exact timestamps matter: the phone plays the sharpened picture in place of the clip's own while
the clip's sound stays the original, so a frame that drifts is a lip-sync error.
"""

from __future__ import annotations

import json
import subprocess
from dataclasses import dataclass
from pathlib import Path

MAX_INPUT_PIXELS = 1920 * 1080


class EnhanceInputError(Exception):
    """The upload can't be sharpened; the message is shown to the user."""


@dataclass(frozen=True)
class VideoFacts:
    width: int  # as displayed (rotation applied)
    height: int
    rotation: int  # clockwise degrees the stored frames need for display
    seconds: float
    frames: int
    codec: str


def probe(path: Path) -> VideoFacts:
    try:
        out = subprocess.run(
            [
                "ffprobe", "-v", "error", "-select_streams", "v:0", "-count_packets",
                "-show_entries",
                "stream=codec_name,width,height,nb_read_packets"
                ":stream_side_data=rotation:stream_tags=rotate:format=duration",
                "-of", "json", str(path),
            ],
            capture_output=True, text=True, timeout=120, check=True,
        )  # fmt: skip
        info = json.loads(out.stdout)
        s = info["streams"][0]
    except (subprocess.SubprocessError, KeyError, IndexError, ValueError) as exc:
        raise EnhanceInputError("This video can't be read. Pick the clip again.") from exc
    rot = 0
    for sd in s.get("side_data_list", []) or []:
        if "rotation" in sd:
            rot = int(round(-float(sd["rotation"]))) % 360  # ffprobe reports counter-clockwise
    if not rot and s.get("tags", {}).get("rotate"):
        rot = int(s["tags"]["rotate"]) % 360
    w, h = int(s["width"]), int(s["height"])
    if rot in (90, 270):
        w, h = h, w
    return VideoFacts(
        width=w,
        height=h,
        rotation=rot,
        seconds=float(info.get("format", {}).get("duration") or 0),
        frames=int(s.get("nb_read_packets") or 0),
        codec=str(s.get("codec_name") or ""),
    )


def check(facts: VideoFacts, *, declared_seconds: float, max_seconds: int) -> None:
    if facts.frames <= 0:
        raise EnhanceInputError("This video has no picture.")
    if facts.codec not in ("h264", "hevc", "vp9", "av1", "mpeg4"):
        raise EnhanceInputError("This video format can't be sharpened.")
    if facts.width * facts.height > MAX_INPUT_PIXELS:
        raise EnhanceInputError("This clip is already sharp enough (above 1080p).")
    if facts.seconds > min(max_seconds, declared_seconds + 3):
        raise EnhanceInputError(
            f"Clips can be sharpened up to {max_seconds // 60} minutes at a time."
        )


def split(path: Path, out_dir: Path, piece_seconds: float) -> list[Path]:
    """Cuts on key frames at about [piece_seconds]; pieces keep their original timestamps."""
    out_dir.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "ffmpeg", "-v", "error", "-y", "-i", str(path), "-map", "0:v:0", "-c", "copy", "-an",
            "-f", "segment", "-segment_time", f"{piece_seconds:.2f}", "-reset_timestamps", "0",
            str(out_dir / "piece_%04d.mp4"),
        ],
        check=True, timeout=600, capture_output=True,
    )  # fmt: skip
    pieces = sorted(out_dir.glob("piece_*.mp4"))
    if not pieces:
        raise EnhanceInputError("This video can't be read. Pick the clip again.")
    return pieces


def first_pts(path: Path) -> float:
    """The earliest frame time in [path] (the anchor every relative time is measured from)."""
    times = frame_times(path)
    return times[0] if times else 0.0


def join(pieces: list[Path], dst: Path, *, shift_s: float) -> int:
    """Copies the pieces' packets into one MP4, moving every timestamp by -[shift_s] so the first
    frame of the clip is at 0 (the same constant for all pieces, so relative times are exact).
    Returns the number of frames."""
    import av

    frames = 0
    tmp = dst.with_suffix(".part.mp4")
    with av.open(str(tmp), "w", format="mp4", options={"movflags": "+faststart"}) as out:
        ostream = None
        tb = None
        last_dts = None
        for piece in pieces:
            with av.open(str(piece)) as inp:
                s = inp.streams.video[0]
                if s.time_base is None:
                    raise EnhanceInputError("The sharpened video has no timing.")
                if ostream is None or tb is None:
                    ostream = out.add_stream_from_template(s)
                    tb = s.time_base
                shift = round(shift_s / tb)
                for packet in inp.demux(s):
                    if packet.dts is None or packet.size == 0:
                        continue
                    packet.pts = (packet.pts if packet.pts is not None else packet.dts) - shift
                    packet.dts = packet.dts - shift
                    if packet.time_base != tb:
                        raise EnhanceInputError("The sharpened pieces don't line up.")
                    if last_dts is not None and packet.dts <= last_dts:
                        continue  # an overlapping frame at a piece boundary
                    last_dts = packet.dts
                    packet.stream = ostream
                    out.mux(packet)
                    frames += 1
    tmp.replace(dst)
    return frames


def frame_times(path: Path) -> list[float]:
    import av

    with av.open(str(path)) as c:
        s = c.streams.video[0]
        tb = s.time_base
        if tb is None:
            raise EnhanceInputError("This video has no timing.")
        times = sorted(float(p.pts * tb) for p in c.demux(s) if p.pts is not None and p.size)
    return times
