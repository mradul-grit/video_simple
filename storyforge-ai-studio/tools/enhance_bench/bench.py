"""Video enhancement benchmark: quality, flicker and speed of candidate methods on real footage.

Two tests:
  synthetic  cam1 (1080x1920 phone night clip) -> 720x1280 + x264 CRF 26 -> back to 1080x1920,
             scored against the original (PSNR / SSIM / LPIPS / temporal error).
  real       wa (478x850 WhatsApp clip) -> 1080x1920, no ground truth: sharpness, residual
             noise and flicker relative to plain bicubic, plus crops to look at.
Methods run on crops (with context margins) so the slow ones finish on a CPU.
"""

from __future__ import annotations

import json
import subprocess
import sys
import time
from pathlib import Path

import cv2
import lpips
import numpy as np
import onnxruntime as ort
import torch
import torch.nn as nn
import torch.nn.functional as F
from skimage.metrics import structural_similarity

B = Path("/bench")
OUT = B / "out"
OUT.mkdir(exist_ok=True)
torch.set_num_threads(8)
N = int(sys.argv[1]) if len(sys.argv) > 1 else 20


def load(path: Path, start: float, n: int, w: int, h: int, vf: str | None = None) -> np.ndarray:
    cmd = ["ffmpeg", "-v", "error", "-ss", str(start), "-i", str(path)]
    if vf:
        cmd += ["-vf", vf]
    cmd += ["-frames:v", str(n), "-f", "rawvideo", "-pix_fmt", "rgb24", "-"]
    raw = subprocess.run(cmd, capture_output=True, check=True).stdout
    a = np.frombuffer(raw, np.uint8).reshape(-1, h, w, 3)
    return a.astype(np.float32) / 255.0


# ---------------------------------------------------------------- classical scalers
def resize(x: np.ndarray, w: int, h: int, mode: int) -> np.ndarray:
    return np.clip(cv2.resize(x, (w, h), interpolation=mode), 0, 1)


def lum(x: np.ndarray) -> np.ndarray:
    return x[..., 0] * 0.299 + x[..., 1] * 0.587 + x[..., 2] * 0.114


# ---------------------------------------------------------------- the GPU-shader pipeline ("natural")
# Mirrors the GLSL that runs in Media3 (EnhanceEffect.kt), so its numbers predict the phone.
def denoise_spatial(x: np.ndarray, sigma_r: float) -> np.ndarray:
    """5x5 cross-bilateral on luma differences (edge-preserving)."""
    h, w, _ = x.shape
    pad = np.pad(x, ((2, 2), (2, 2), (0, 0)), mode="edge")
    y0 = lum(x)
    acc = np.zeros_like(x)
    wsum = np.zeros((h, w, 1), np.float32)
    for dy in range(-2, 3):
        for dx in range(-2, 3):
            n = pad[2 + dy : 2 + dy + h, 2 + dx : 2 + dx + w]
            ws = np.exp(-(dx * dx + dy * dy) / (2 * 1.5 * 1.5))
            d = lum(n) - y0
            wr = np.exp(-(d * d) / (2 * sigma_r * sigma_r))[..., None]
            wt = ws * wr
            acc += n * wt
            wsum += wt
    return acc / wsum


class Temporal:
    """Motion-gated recursive average: static areas average over frames, moving ones don't."""

    def __init__(self, k: float, tau: float):
        self.k, self.tau, self.prev = k, tau, None

    def __call__(self, cur: np.ndarray) -> np.ndarray:
        if self.prev is None:
            self.prev = cur
            return cur
        d = np.abs(lum(cur) - lum(self.prev))
        d = cv2.blur(d, (3, 3))
        a = (self.k * np.clip(1 - d / self.tau, 0, 1))[..., None]
        out = cur * (1 - a) + self.prev * a
        self.prev = out
        return out


def rcas(x: np.ndarray, sharpness: float) -> np.ndarray:
    """AMD FidelityFX RCAS (MIT): contrast-adaptive sharpening that never rings past local min/max."""
    pad = np.pad(x, ((1, 1), (1, 1), (0, 0)), mode="edge")
    c = x
    n, s = pad[:-2, 1:-1], pad[2:, 1:-1]
    w, e = pad[1:-1, :-2], pad[1:-1, 2:]
    mn = np.minimum.reduce([n, s, w, e])
    mx = np.maximum.reduce([n, s, w, e])
    hit_min = mn / (4 * mx + 1e-5)
    hit_max = (1 - mx) / (4 * mn - 4 - 1e-5)
    lobe_rgb = np.maximum(-hit_min, hit_max)
    lobe = np.maximum(-0.1875, np.minimum(lobe_rgb.max(axis=-1, keepdims=True), 0)) * sharpness
    # Noise detection (RCAS): soften the lobe where the centre is an isolated outlier.
    ln, ls, lw, le, lc = (lum(t)[..., None] for t in (n, s, w, e, c))
    nz = np.abs(0.25 * (ln + ls + lw + le) - lc)
    rng = np.maximum.reduce([ln, ls, lw, le, lc]) - np.minimum.reduce([ln, ls, lw, le, lc])
    nz = np.clip(nz / (rng + 1e-5), 0, 1)
    lobe = lobe * (1 - 0.5 * nz)
    return np.clip((lobe * (n + s + w + e) + c) / (4 * lobe + 1), 0, 1)


def natural(seq: np.ndarray, w: int, h: int, *, strength: str = "natural", up=cv2.INTER_LINEAR):
    sigma_r, k, sharp, detail = {
        "natural": (0.035, 0.5, 0.6, 0.0), "strong": (0.06, 0.65, 0.85, 0.0),
        "natural2": (0.03, 0.5, 0.8, 0.35), "strong2": (0.045, 0.6, 1.0, 0.6),
    }[strength]
    t = Temporal(k, 0.06)
    out = []
    for f in seq:
        d = t(denoise_spatial(f, sigma_r))
        if detail:
            # Detail boost at source scale: unsharp mask of the denoised frame, gated so flat areas stay clean.
            blur = cv2.GaussianBlur(d, (0, 0), 1.2)
            hp = d - blur
            g = np.clip((np.abs(lum(hp)) - 0.004) / 0.02, 0, 1)[..., None]
            d = np.clip(d + detail * hp * g, 0, 1)
        u = resize(d, w, h, up)
        out.append(rcas(u, sharp))
    return np.stack(out)


# ---------------------------------------------------------------- QuickSRNet (x4, 128x128 tiles)
def tiled(fn, x: np.ndarray, tile: int, scale: int, overlap: int = 8) -> np.ndarray:
    h, w, _ = x.shape
    out = np.zeros((h * scale, w * scale, 3), np.float32)
    cnt = np.zeros((h * scale, w * scale, 1), np.float32)
    step = tile - 2 * overlap
    ys = list(range(0, max(h - tile, 0) + 1, step)) or [0]
    xs = list(range(0, max(w - tile, 0) + 1, step)) or [0]
    if ys[-1] + tile < h:
        ys.append(h - tile)
    if xs[-1] + tile < w:
        xs.append(w - tile)
    for y in ys:
        for x0 in xs:
            t = x[y : y + tile, x0 : x0 + tile]
            o = fn(t)
            out[y * scale : (y + tile) * scale, x0 * scale : (x0 + tile) * scale] += o
            cnt[y * scale : (y + tile) * scale, x0 * scale : (x0 + tile) * scale] += 1
    return out / np.maximum(cnt, 1)


def quicksr(model: str):
    p = next((B / "models").glob(f"qsr-{model}-onnx/*/*/*.onnx"))
    so = ort.SessionOptions()
    so.intra_op_num_threads = 8
    sess = ort.InferenceSession(str(p), so, providers=["CPUExecutionProvider"])
    name = sess.get_inputs()[0].name
    layout_nchw = sess.get_inputs()[0].shape[1] == 3

    def run(t: np.ndarray) -> np.ndarray:
        inp = t[None].transpose(0, 3, 1, 2) if layout_nchw else t[None]
        o = sess.run(None, {name: inp.astype(np.float32)})[0][0]
        return np.clip(o.transpose(1, 2, 0) if layout_nchw else o, 0, 1)

    return run


# ---------------------------------------------------------------- Real-ESRGAN compact (SRVGGNetCompact)
class SRVGGNetCompact(nn.Module):
    def __init__(self, num_feat=64, num_conv=32, upscale=4):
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


def esrgan(denoise: float):
    """denoise=1: realesr-general-x4v3; lower blends in the 'without denoise' weights (DNI)."""
    a = torch.load(B / "models/realesr-general-x4v3.pth", map_location="cpu")["params"]
    b = torch.load(B / "models/realesr-general-wdn-x4v3.pth", map_location="cpu")["params"]
    net = SRVGGNetCompact()
    net.load_state_dict({k: denoise * a[k] + (1 - denoise) * b[k] for k in a})
    net.eval()

    @torch.inference_mode()
    def run(t: np.ndarray) -> np.ndarray:
        x = torch.from_numpy(t).permute(2, 0, 1)[None]
        return net(x)[0].permute(1, 2, 0).clamp(0, 1).numpy()

    return run


def stabilize(lr: np.ndarray, sr: np.ndarray, k: float = 0.5, tau: float = 0.05) -> np.ndarray:
    """Per-frame models shimmer; blend with the previous output where the input did not change."""
    out, prev = [], None
    for i in range(len(sr)):
        if prev is None:
            prev = sr[i]
        else:
            d = np.abs(lum(lr[i]) - lum(lr[i - 1]))
            d = cv2.resize(cv2.blur(d, (5, 5)), (sr.shape[2], sr.shape[1]), interpolation=cv2.INTER_LINEAR)
            a = (k * np.clip(1 - d / tau, 0, 1))[..., None]
            prev = sr[i] * (1 - a) + prev * a
        out.append(prev)
    return np.stack(out)


def model_seq(fn, seq: np.ndarray, w: int, h: int, tile: int | None) -> tuple[np.ndarray, float]:
    t0 = time.perf_counter()
    outs = []
    for f in seq:
        o = tiled(fn, f, tile, 4) if tile else fn(f)
        outs.append(resize(o, w, h, cv2.INTER_AREA))
    return np.stack(outs), (time.perf_counter() - t0) / len(seq)


# ---------------------------------------------------------------- metrics
_lp = lpips.LPIPS(net="alex", verbose=False)


def lp(a: np.ndarray, b: np.ndarray) -> float:
    ta = torch.from_numpy(a).permute(0, 3, 1, 2) * 2 - 1
    tb = torch.from_numpy(b).permute(0, 3, 1, 2) * 2 - 1
    with torch.no_grad():
        return float(_lp(ta, tb).mean())


def psnr(a, b):
    return float(10 * np.log10(1 / np.mean((lum(a) - lum(b)) ** 2)))


def ssim(a, b):
    return float(np.mean([structural_similarity(lum(x), lum(y), data_range=1.0) for x, y in zip(a, b)]))


def temporal_err(a, gt):
    """How far frame-to-frame changes differ from the real ones (flicker / smearing), x1000."""
    return float(np.mean(np.abs(np.diff(lum(a), axis=0) - np.diff(lum(gt), axis=0))) * 1000)


def flicker(a, ref_static_mask):
    return float(np.mean(np.abs(np.diff(lum(a), axis=0))[:, ref_static_mask]) * 1000)


def sharpness(a):
    g = [cv2.Laplacian(lum(f), cv2.CV_32F) for f in a]
    return float(np.mean([np.mean(np.abs(x)) for x in g]) * 1000)


def residual_noise(a):
    """Median absolute high-pass in flat areas (lower = cleaner), x1000."""
    vals = []
    for f in a:
        y = lum(f)
        hp = y - cv2.GaussianBlur(y, (0, 0), 1.0)
        grad = cv2.GaussianBlur(np.abs(cv2.Sobel(y, cv2.CV_32F, 1, 0)) + np.abs(cv2.Sobel(y, cv2.CV_32F, 0, 1)), (0, 0), 3)
        flat = grad < np.percentile(grad, 30)
        vals.append(np.median(np.abs(hp[flat])))
    return float(np.mean(vals) * 1000)


# ---------------------------------------------------------------- run
def crops_for(name: str):
    # (x, y, size) in source pixels; chosen on frames: face/body, texture.
    return {
        "synthetic": [("person", 300, 380, 200), ("grass", 80, 900, 200)],
        "real": [("face", 300, 560, 150), ("bricks", 300, 380, 150)],
    }[name]


def run_test(name: str, lr_full: np.ndarray, gt_full: np.ndarray | None, scale: float):
    m = 12  # context margin in source pixels
    rows = []
    methods = {
        "bilinear (app today)": None,
        "lanczos": None,
        "natural (GPU shader)": None,
        "strong (GPU shader)": None,
        "natural2 (GPU shader)": None,
        "strong2 (GPU shader)": None,
        "denoise+QuickSRNet-S": "dnq",
        "QuickSRNet-S": quicksr("small"),
        "QuickSRNet-L": quicksr("large"),
        "Real-ESRGAN compact": esrgan(0.5),
        "Real-ESRGAN + stabilize": "stab",
    }
    for cname, cx, cy, cs in crops_for(name):
        x0, y0 = max(cx - m, 0), max(cy - m, 0)
        lr = lr_full[:, y0 : cy + cs + m, x0 : cx + cs + m]
        ow, oh = round(lr.shape[2] * scale), round(lr.shape[1] * scale)
        trim = round(m * scale)
        cut = lambda a: a[:, trim : trim + round(cs * scale), trim : trim + round(cs * scale)]  # noqa: E731
        gt = None
        if gt_full is not None:
            gy, gx = round(cy * scale), round(cx * scale)
            gt = gt_full[:, gy : gy + round(cs * scale), gx : gx + round(cs * scale)]
        results, esr = {}, None
        for mname, fn in methods.items():
            t0 = time.perf_counter()
            if mname.startswith("bilinear"):
                o = np.stack([resize(f, ow, oh, cv2.INTER_LINEAR) for f in lr])
            elif mname == "lanczos":
                o = np.stack([resize(f, ow, oh, cv2.INTER_LANCZOS4) for f in lr])
            elif mname.startswith("natural2"):
                o = natural(lr, ow, oh, strength="natural2", up=cv2.INTER_CUBIC)
            elif mname.startswith("natural"):
                o = natural(lr, ow, oh, strength="natural")
            elif mname.startswith("strong2"):
                o = natural(lr, ow, oh, strength="strong2", up=cv2.INTER_CUBIC)
            elif mname.startswith("strong"):
                o = natural(lr, ow, oh, strength="strong")
            elif mname == "denoise+QuickSRNet-S":
                tt = Temporal(0.5, 0.06)
                dn = np.stack([tt(denoise_spatial(f, 0.03)) for f in lr])
                o, _ = model_seq(methods["QuickSRNet-S"], dn, ow, oh, 128)
            elif mname.startswith("QuickSRNet"):
                o, _ = model_seq(fn, lr, ow, oh, 128)
            elif mname == "Real-ESRGAN compact":
                o, _ = model_seq(fn, lr, ow, oh, None)
                esr = o
            else:
                o = stabilize(lr, esr)
            dt = (time.perf_counter() - t0) / len(lr)
            px = lr.shape[1] * lr.shape[2]
            results[mname] = cut(o)
            rows.append({"test": name, "crop": cname, "method": mname, "ms_per_mpx_in": dt / px * 1e6 * 1000})
        base = results["bilinear (app today)"]
        static = np.mean(np.abs(np.diff(lum(base), axis=0)), axis=0) < 0.01
        for r in rows:
            if r["test"] != name or r["crop"] != cname:
                continue
            o = results[r["method"]]
            r["sharpness"] = sharpness(o)
            r["noise"] = residual_noise(o)
            r["flicker_static"] = flicker(o, static)
            if gt is not None:
                r["psnr"] = psnr(o, gt)
                r["ssim"] = ssim(o, gt)
                r["lpips"] = lp(o, gt)
                r["temporal_err"] = temporal_err(o, gt)
        # Side-by-side strip of the middle frame (x2 nearest so detail is visible).
        mid = len(lr) // 2
        tiles = ([gt[mid]] if gt is not None else []) + [results[k][mid] for k in methods]
        strip = np.concatenate([cv2.resize(t, None, fx=2, fy=2, interpolation=cv2.INTER_NEAREST) for t in tiles], axis=1)
        cv2.imwrite(str(OUT / f"{name}_{cname}.png"), cv2.cvtColor((strip * 255).astype(np.uint8), cv2.COLOR_RGB2BGR))
    return rows


def main():
    rows = []
    # Synthetic: degrade the 1080x1920 original to a realistic 720p phone file.
    lr_path = B / "cam1_720.mp4"
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(B / "cam1.mp4"), "-vf", "scale=720:1280:flags=bicubic",
                    "-c:v", "libx264", "-crf", "26", "-preset", "medium", "-an", str(lr_path)], check=True)  # fmt: skip
    gt = load(B / "cam1.mp4", 1.5, N, 1080, 1920)
    lr = load(lr_path, 1.5, N, 720, 1280)
    rows += run_test("synthetic", lr, gt, 1.5)
    # Real: WhatsApp 478x850 to 1080x1920 (x2.26).
    real = load(B / "wa.mp4", 60, N, 478, 850)
    rows += run_test("real", real, None, 1080 / 478)
    (OUT / "results.json").write_text(json.dumps(rows, indent=1))
    keys = ["psnr", "ssim", "lpips", "temporal_err", "sharpness", "noise", "flicker_static", "ms_per_mpx_in"]
    print("test crop method | " + " ".join(keys))
    for r in rows:
        print(f"{r['test']:9} {r['crop']:7} {r['method']:24} | " + " ".join(f"{r.get(k, float('nan')):8.3f}" for k in keys))


if __name__ == "__main__":
    main()
