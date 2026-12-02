"""AI video sharpening: Real-ESRGAN compact (realesr-general-x4v3, BSD-3-Clause) with temporal
stabilisation, frame by frame so memory stays flat for any length.

Chosen by benchmark on real phone footage (docs/ENHANCEMENT.md): on low-quality clips it
removed compression noise and restored edges (text, glasses, brick lines) without inventing
faces, far ahead of QuickSRNet and of shader sharpening. Per-frame models shimmer slightly, so
each output is blended with the previous one where the *input* did not change (static areas),
which cut flicker by about 10% at no visible cost in detail.

Video in, video out (no sound): frames keep their original timestamps, so the phone can play
the result in place of the clip's picture while the original sound stays in sync. The output has
no B-frames, so presentation order is decode order: the file needs no edit list, starts at its
first frame's time in every player, and pieces can be joined by timestamp. (With B-frames, MP4
writers shift the start by the reorder delay with an edit list, and Android's extractor ignores
edit lists: the picture would play late by that many frames.)
"""

from __future__ import annotations

import hashlib
import logging
import os
import threading
import time
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Any

logger = logging.getLogger("storyforge.gpu.enhance")

MODEL_DIR = Path(os.environ.get("ENHANCE_MODEL_DIR", "/models/realesrgan"))
WEIGHTS = {
    # name: (url, sha256)
    "realesr-general-x4v3.pth": (
        "https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesr-general-x4v3.pth",
        "8dc7edb9ac80ccdc30c3a5dca6616509367f05fbc184ad95b731f05bece96292",
    ),
    "realesr-general-wdn-x4v3.pth": (
        "https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesr-general-wdn-x4v3.pth",
        "1641f8c4464b9f097c9fdda5589273713f67cf59f3d909e0bd688f0cee269dca",
    ),
}
# Largest input frame processed in one piece; bigger ones are tiled (bounded GPU memory).
TILE = 512
TILE_PAD = 16
MAX_INPUT_PIXELS = 1920 * 1080
MAX_OUTPUT_PIXELS = 2560 * 1440


@dataclass
class EnhanceStats:
    frames: int
    seconds: float
    in_w: int
    in_h: int
    out_w: int
    out_h: int
    device: str


def _fetch(name: str) -> Path:
    url, digest = WEIGHTS[name]
    path = MODEL_DIR / name
    if path.exists() and hashlib.sha256(path.read_bytes()).hexdigest() == digest:
        return path
    MODEL_DIR.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".part")
    logger.info("downloading %s", url)
    with urllib.request.urlopen(url, timeout=120) as r, tmp.open("wb") as f:  # noqa: S310 (fixed https URL)
        f.write(r.read())
    if hashlib.sha256(tmp.read_bytes()).hexdigest() != digest:
        tmp.unlink(missing_ok=True)
        raise RuntimeError(f"checksum mismatch for {name}")
    tmp.replace(path)
    return path


def _network():
    import torch.nn as nn
    import torch.nn.functional as F

    class SRVGGNetCompact(nn.Module):
        """Real-ESRGAN's compact network (BSD-3-Clause, xinntao/Real-ESRGAN)."""

        def __init__(self, num_feat: int = 64, num_conv: int = 32, upscale: int = 4) -> None:
            super().__init__()
            self.upscale = upscale
            self.body = nn.ModuleList([nn.Conv2d(3, num_feat, 3, 1, 1), nn.PReLU(num_feat)])
            for _ in range(num_conv):
                self.body.extend([nn.Conv2d(num_feat, num_feat, 3, 1, 1), nn.PReLU(num_feat)])
            self.body.append(nn.Conv2d(num_feat, 3 * upscale * upscale, 3, 1, 1))
            self.upsampler = nn.PixelShuffle(upscale)

        def forward(self, x):
            out = x
            for layer in self.body:
                out = layer(out)
            return self.upsampler(out) + F.interpolate(x, scale_factor=self.upscale, mode="nearest")

    return SRVGGNetCompact()


class Enhancer:
    """Loaded once; one video at a time (the GPU is the bottleneck)."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._nets: dict[float, Any] = {}
        self.device = "unloaded"

    def _net(self, denoise: float):
        import torch

        key = round(denoise, 2)
        if key not in self._nets:
            dev = "cuda" if torch.cuda.is_available() else "cpu"
            a = torch.load(_fetch("realesr-general-x4v3.pth"), map_location="cpu", weights_only=True)["params"]
            b = torch.load(_fetch("realesr-general-wdn-x4v3.pth"), map_location="cpu", weights_only=True)["params"]
            net = _network()
            # Denoise strength (Real-ESRGAN "DNI"): 1 = full denoise, 0 = keep the grain.
            net.load_state_dict({k: key * a[k] + (1 - key) * b[k] for k in a})
            net.eval().to(dev)
            if dev == "cuda":
                net.half()
            self._nets = {key: net}  # keep one: weights are 5 MB, but GPU memory is not free
            self.device = dev
        return self._nets[key]

    def run(
        self,
        src: Path,
        dst: Path,
        *,
        out_w: int,
        out_h: int,
        rotation: int = 0,
        denoise: float = 0.5,
        stabilize: float = 0.5,
        crf: int = 18,
        should_stop=lambda: False,
    ) -> EnhanceStats:
        import av
        import numpy as np
        import torch
        import torch.nn.functional as F

        if out_w * out_h > MAX_OUTPUT_PIXELS:
            raise ValueError("output too large")
        rotation = rotation % 360
        if rotation not in (0, 90, 180, 270):
            raise ValueError("rotation must be a multiple of 90")
        with self._lock:
            net = self._net(denoise)
            dev = next(net.parameters()).device
            dtype = next(net.parameters()).dtype
            weights = torch.tensor([0.299, 0.587, 0.114], device=dev).view(1, 3, 1, 1)
            started = time.time()
            with av.open(str(src)) as inp, av.open(str(dst), "w", format="mp4", options={"movflags": "+faststart"}) as out:
                vs = inp.streams.video[0]
                vs.thread_type = "AUTO"
                enc = out.add_stream("libx264", rate=vs.average_rate or 30)
                enc.width, enc.height = out_w, out_h
                enc.pix_fmt = "yuv420p"
                # Frames are stamped in the source time base, in the codec and the stream alike.
                enc.time_base = vs.time_base
                enc.codec_context.time_base = vs.time_base
                # No B-frames (see the module docstring): set on the codec context itself, which
                # libx264 reads; the "bf" option alone is not applied by every PyAV/FFmpeg build.
                enc.codec_context.max_b_frames = 0
                enc.options = {"crf": str(crf), "preset": "medium", "profile": "high", "bf": "0"}
                prev_out = prev_in = None
                frames = 0
                last_pts = -1
                in_w = in_h = 0
                for frame in inp.decode(vs):
                    if frames % 30 == 0 and should_stop():
                        raise InterruptedError("stopped")
                    img = frame.to_ndarray(format="rgb24")
                    if rotation:
                        # Display orientation (Android rotation is clockwise): the output needs no flag.
                        img = np.ascontiguousarray(np.rot90(img, k=-(rotation // 90)))
                    in_h, in_w = img.shape[:2]
                    if in_w * in_h > MAX_INPUT_PIXELS:
                        raise ValueError("input too large")
                    with torch.inference_mode():
                        x = torch.from_numpy(img).to(dev).permute(2, 0, 1)[None].to(dtype) / 255
                        y = _tiled(net, x) if in_w * in_h > TILE * TILE else net(x)
                        y = F.interpolate(y.float(), size=(out_h, out_w), mode="bicubic", antialias=True, align_corners=False)
                        y = y.clamp(0, 1)
                        luma = (x.float() * weights).sum(1, keepdim=True)
                        if stabilize > 0 and prev_out is not None:
                            # Where the input did not change, lean on the previous output (no shimmer).
                            d = F.avg_pool2d((luma - prev_in).abs(), 5, stride=1, padding=2)
                            d = F.interpolate(d, size=(out_h, out_w), mode="bilinear", align_corners=False)
                            a = stabilize * (1 - d / 0.05).clamp(0, 1)
                            y = y * (1 - a) + prev_out * a
                        prev_out = y
                        prev_in = luma
                        rgb = (y[0].permute(1, 2, 0) * 255 + 0.5).byte().cpu().numpy()
                    of = av.VideoFrame.from_ndarray(rgb, format="rgb24")
                    # Keep the source timestamps (sync with the original sound); invent one only if missing.
                    of.pts = frame.pts if frame.pts is not None and frame.pts > last_pts else last_pts + 1
                    last_pts = of.pts
                    of.time_base = vs.time_base
                    for packet in enc.encode(of):
                        out.mux(packet)
                    frames += 1
                for packet in enc.encode():
                    out.mux(packet)
            if frames == 0:
                raise ValueError("no frames")
            return EnhanceStats(frames, time.time() - started, in_w, in_h, out_w, out_h, str(dev))


def _tiled(net, x):
    """Runs [net] on overlapping tiles of x (1,3,H,W) and stitches the x4 result."""
    import torch

    _, c, h, w = x.shape
    s = 4
    out = torch.zeros((1, c, h * s, w * s), device=x.device, dtype=x.dtype)
    for y0 in range(0, h, TILE):
        for x0 in range(0, w, TILE):
            ya, yb = max(y0 - TILE_PAD, 0), min(y0 + TILE + TILE_PAD, h)
            xa, xb = max(x0 - TILE_PAD, 0), min(x0 + TILE + TILE_PAD, w)
            t = net(x[:, :, ya:yb, xa:xb])
            oy, ox = (y0 - ya) * s, (x0 - xa) * s
            th, tw = (min(y0 + TILE, h) - y0) * s, (min(x0 + TILE, w) - x0) * s
            out[:, :, y0 * s : y0 * s + th, x0 * s : x0 * s + tw] = t[:, :, oy : oy + th, ox : ox + tw]
    return out


ENHANCER = Enhancer()
