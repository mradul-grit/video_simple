"""Media3 Transformer proof of concept: compare a device export with the server export.

    python scripts/transformer_poc_compare.py clip <out_dir>          # make the sync test clip
    python scripts/transformer_poc_compare.py server <out_dir>        # (inside the worker) render
    python scripts/transformer_poc_compare.py compare <device.mp4> <server.mp4> <out.json>

The sync clip is 10 s, 720x1280, black, with a 2-frame white flash and a 40 ms 1 kHz beep at
exactly 1, 3, 7 and 9 s. The edit (cuts [0-4] + [6-10], one caption) maps those events to
1, 3, 5 and 7 s of output, so audio/video sync and cut accuracy are measured directly.
"""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

EVENTS = [1.0, 3.0, 7.0, 9.0]
RANGES = [(0.0, 4.0), (6.0, 10.0)]
EXPECTED_OUTPUT_EVENTS = [1.0, 3.0, 5.0, 7.0]
CAPTION = {"text": "Device export matches the server", "start": 1.5, "end": 3.5, "scale": 1.25, "y": 0.22}
FPS = 30


def run(*cmd: str, **kw) -> subprocess.CompletedProcess:
    return subprocess.run(list(cmd), check=True, capture_output=True, **kw)


def make_clip(out_dir: Path) -> Path:
    out_dir.mkdir(parents=True, exist_ok=True)
    clip = out_dir / "sync_clip.mp4"
    flash = "+".join(f"between(t,{t:.3f},{t + 2 / FPS - 0.001:.3f})" for t in EVENTS)
    beep = "+".join(f"between(t,{t:.3f},{t + 0.04:.3f})" for t in EVENTS)
    run("ffmpeg", "-y", "-v", "error",
        "-f", "lavfi", "-i", f"color=c=black:s=720x1280:r={FPS}:d=10",
        "-f", "lavfi", "-i", "sine=f=1000:sample_rate=48000:d=10",
        "-filter_complex",
        f"[0:v]drawbox=x=0:y=0:w=iw:h=ih:color=white:t=fill:enable='{flash}'[v];"
        f"[1:a]volume='if({beep},1,0)':eval=frame,aformat=channel_layouts=stereo[a]",
        "-map", "[v]", "-map", "[a]", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac",
        "-b:a", "128k", str(clip))  # fmt: skip
    return clip


def server_render(out_dir: Path) -> None:
    """Render the same decisions with the production renderer (run inside the worker)."""
    sys.path.insert(0, "/app")
    import shutil
    import time

    from app.services import captions as cl
    from app.services.renderer import SourceMedia, render_manifest

    clip = out_dir / "sync_clip.mp4"
    lines = json.loads((out_dir / "device_lines.json").read_text())  # from the device run
    manifest = {
        "output": {"fps": FPS},
        "tracks": [
            {"type": "video", "items": [{"start": s, "end": e, "source_media_id": "m"} for s, e in RANGES]},
            {"type": "editorial_caption", "items": [{
                "start": CAPTION["start"], "end": CAPTION["end"], "text": CAPTION["text"], "lines": lines,
                "scale": CAPTION["scale"], "position": {"x": 0.5, "y": CAPTION["y"]}}]},
        ],
    }  # fmt: skip
    rendered = cl.layout(manifest, manifest["tracks"][0]["items"], cl.font_metrics(str(cl.resolve_font())))
    t0 = time.perf_counter()
    out, _probe, tmp = render_manifest(manifest_json=manifest, sources={"m": SourceMedia(clip, True)}, preset="high")
    elapsed = time.perf_counter() - t0
    shutil.copy(out, out_dir / "server_export.mp4")
    shutil.rmtree(tmp, ignore_errors=True)
    (out_dir / "server_render.json").write_text(json.dumps(
        {"elapsed_s": round(elapsed, 2), "lines_used": list(rendered[0].lines),
         "lines_accepted": list(rendered[0].lines) == lines}))  # fmt: skip
    print(f"server render {elapsed:.2f}s lines_accepted={list(rendered[0].lines) == lines}")


def probe(path: Path) -> dict:
    p = json.loads(run("ffprobe", "-v", "error", "-print_format", "json", "-show_streams", "-show_format",
                       str(path), text=True).stdout)  # fmt: skip
    v = next(s for s in p["streams"] if s["codec_type"] == "video")
    a = next(s for s in p["streams"] if s["codec_type"] == "audio")
    return {
        "video": f"{v['codec_name']} {v.get('profile')} {v['width']}x{v['height']} {v['pix_fmt']} {v['r_frame_rate']}",
        "frames": int(v.get("nb_frames") or 0), "video_duration": float(v.get("duration") or 0),
        "audio": f"{a['codec_name']} {a['sample_rate']}Hz {a.get('channels')}ch",
        "audio_duration": float(a.get("duration") or 0), "duration": float(p["format"]["duration"]),
        "bytes": int(p["format"]["size"]), "bitrate_kbps": round(int(p["format"]["bit_rate"]) / 1000),
    }  # fmt: skip


def frames_luma(path: Path) -> tuple[list[float], list[float]]:
    """Per-frame mean luma (decoded at 54x96) and each frame's real pts in seconds."""
    pts = [float(x.strip(",")) for x in run("ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                                            "frame=pts_time", "-of", "csv=p=0", str(path), text=True).stdout.split()
           if x.strip(",")]  # fmt: skip
    raw = run("ffmpeg", "-v", "error", "-i", str(path), "-vf", "scale=54:96,format=gray", "-fps_mode",
              "passthrough", "-f", "rawvideo", "-").stdout  # fmt: skip
    n = 54 * 96
    y = [sum(raw[i:i + n]) / n for i in range(0, len(raw) - n + 1, n)]
    return pts[: len(y)], y[: len(pts)]


def flash_times(path: Path) -> list[float]:
    t, y = frames_luma(path)
    # Frames brighter than mid-grey (caption overlay frames stay dark on average).
    starts, prev = [], False
    for ti, yi in zip(t, y, strict=True):
        bright = yi > 128
        if bright and not prev:
            starts.append(round(ti, 3))
        prev = bright
    return starts


def beep_times(path: Path) -> list[float]:
    """Onsets of the 1 kHz beeps: ends of detected silences."""
    err = subprocess.run(["ffmpeg", "-v", "info", "-i", str(path), "-af", "silencedetect=n=-40dB:d=0.2",
                          "-f", "null", "-"], capture_output=True, text=True).stderr  # fmt: skip
    return [round(float(line.split("silence_end:")[1].split("|")[0]), 3) for line in err.splitlines()
            if "silence_end:" in line]  # fmt: skip


def caption_rows(path: Path, t: float) -> list[list[int]]:
    """Row bands that differ from black at time t (the caption boxes on a black frame)."""
    raw = run("ffmpeg", "-v", "error", "-ss", f"{t:.3f}", "-i", str(path), "-frames:v", "1", "-vf", "format=gray",
              "-f", "rawvideo", "-").stdout  # fmt: skip
    rows = [r for r in range(1920) if max(raw[r * 1080:(r + 1) * 1080]) > 24]
    bands: list[list[int]] = []
    for r in rows:
        if bands and r - bands[-1][1] <= 2:
            bands[-1][1] = r
        else:
            bands.append([r, r])
    return bands


def ssim(a: Path, b: Path, t: float) -> float:
    err = subprocess.run(["ffmpeg", "-v", "info", "-ss", f"{t:.3f}", "-i", str(a), "-ss", f"{t:.3f}", "-i", str(b),
                          "-frames:v", "1", "-lavfi", "ssim", "-f", "null", "-"], capture_output=True, text=True).stderr  # fmt: skip
    line = next((x for x in err.splitlines() if "SSIM" in x and "All:" in x), "")
    return float(line.split("All:")[1].split()[0]) if line else -1.0


def compare(device: Path, server: Path, out: Path) -> None:
    result: dict = {}
    src = device.parent / "sync_clip.mp4"
    src_flash, src_beep = flash_times(src), beep_times(src)[: len(EVENTS)]
    # Measurement floor: the source itself reads this A/V offset (AAC priming + detector).
    result["source_av_offset_ms"] = [round((b - f) * 1000) for f, b in zip(src_flash, src_beep, strict=False)]
    for name, p in (("device", device), ("server", server)):
        dur = probe(p)["duration"]
        flashes, beeps = flash_times(p), [b for b in beep_times(p) if b < dur - 0.05]
        result[name] = {
            **probe(p), "flashes": flashes, "beeps": beeps,
            "av_offset_ms": [round((b - f) * 1000) for f, b in zip(flashes, beeps, strict=False)],
            "cut_error_ms": [round((f - e) * 1000) for f, e in zip(flashes, EXPECTED_OUTPUT_EVENTS, strict=False)],
            "caption_rows_at_2.5s": caption_rows(p, 2.5),
            "caption_rows_at_4.0s": caption_rows(p, 4.0),  # after the caption: expect none
        }  # fmt: skip
    result["ssim_device_vs_server"] = {f"{t}s": ssim(device, server, t) for t in (0.5, 2.5, 6.0)}
    out.write_text(json.dumps(result, indent=1))
    print(json.dumps(result, indent=1))


if __name__ == "__main__":
    mode = sys.argv[1]
    if mode == "clip":
        print(make_clip(Path(sys.argv[2])))
    elif mode == "server":
        server_render(Path(sys.argv[2]))
    else:
        compare(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]))
