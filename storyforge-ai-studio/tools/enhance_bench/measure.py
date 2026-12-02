"""Measures the phone's exports: detail, residual noise and flicker vs. enhancement off, plus crops."""

import subprocess
import sys
from pathlib import Path

import cv2
import numpy as np

sys.path.insert(0, "/bench")
from bench import flicker, lum, residual_noise, sharpness  # noqa: E402

P = Path("/bench/phone")


def load(path: Path, n: int = 40, crop=None):
    vf = "scale=1080:1920"
    if crop:
        x, y, w, h = crop
        vf += f",crop={w}:{h}:{x}:{y}"
    w, h = (crop[2], crop[3]) if crop else (1080, 1920)
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", str(path), "-vf", vf, "-frames:v", str(n),
                          "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], capture_output=True, check=True).stdout  # fmt: skip
    return np.frombuffer(raw, np.uint8).reshape(-1, h, w, 3).astype(np.float32) / 255


crops = {"real": [("face", (640, 1240, 400, 400)), ("bricks", (640, 820, 400, 400))],
         "synth": [("person", (430, 540, 400, 400)), ("grass", (100, 1330, 400, 400))]}  # fmt: skip
print("clip   crop    level    | sharpness  noise  flicker")
for clip, cs in crops.items():
    for cname, box in cs:
        seqs = {lv: load(P / f"{clip}_{lv}.mp4", crop=box) for lv in ("off", "natural", "strong")}
        static = np.mean(np.abs(np.diff(lum(seqs["off"]), axis=0)), axis=0) < 0.01
        tiles = []
        for lv, s in seqs.items():
            print(f"{clip:6} {cname:7} {lv:8} | {sharpness(s):9.2f} {residual_noise(s):6.3f} {flicker(s, static):8.3f}")
            t = (s[len(s) // 2] * 255).astype(np.uint8)
            cv2.rectangle(t, (0, 0), (400, 20), (0, 0, 0), -1)
            cv2.putText(t, f"phone {lv}", (4, 15), cv2.FONT_HERSHEY_SIMPLEX, 0.5, (255, 255, 255), 1)
            tiles.append(t)
        cv2.imwrite(str(P / f"cmp_{clip}_{cname}.png"), cv2.cvtColor(np.concatenate(tiles, axis=1), cv2.COLOR_RGB2BGR))
