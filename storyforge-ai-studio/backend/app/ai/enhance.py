"""Who sharpens a piece of video.

GpuEnhancer   the StoryForge GPU service (gpu/app.py, Real-ESRGAN compact): real AI sharpening.
DemoEnhancer  a labelled stand-in for development without the model: classical scaling with mild
              sharpening (FFmpeg), so the whole flow can be tried end to end.
"""

from __future__ import annotations

import subprocess
import time
from pathlib import Path

import httpx

from app.ai.base import ProviderError, ProviderInfo
from app.ai.retry import RETRY_STATUSES, backoff_delay, retry_after_seconds
from app.services.enhance_video import EnhanceInputError

# Denoise strength of the model per user preset (0 keeps grain, 1 removes it).
DENOISE = {"natural": 0.5, "strong": 0.8}


class GpuEnhancer:
    def __init__(self, base_url: str, token: str, timeout_seconds: int = 900) -> None:
        if not base_url or not token:
            raise ProviderError(
                "enhance_gpu", "AI_NOT_CONFIGURED", "AI sharpening is not set up on this server."
            )
        self._url, self._token, self._timeout = base_url.rstrip("/"), token, timeout_seconds
        self.info = ProviderInfo(
            kind="story", name="real-esrgan", model="general-x4v3", runs="cloud"
        )

    def enhance(
        self, src: Path, dst: Path, *, out_w: int, out_h: int, rotation: int, strength: str
    ) -> float:
        """Sharpens [src] into [dst]; returns the GPU seconds the service reported."""
        last: ProviderError | None = None
        # A serverless GPU may need a minute or two to start: retry with growing waits.
        for attempt in range(6):
            try:
                with src.open("rb") as f:
                    r = httpx.post(
                        f"{self._url}/v1/enhance",
                        data={
                            "out_w": str(out_w),
                            "out_h": str(out_h),
                            "rotation": str(rotation),
                            "denoise": str(DENOISE.get(strength, 0.5)),
                        },
                        files={"video": ("piece.mp4", f, "video/mp4")},
                        headers={"Authorization": f"Bearer {self._token}"},
                        timeout=self._timeout,
                    )
            except httpx.TimeoutException as exc:
                raise ProviderError(
                    "enhance_gpu", "AI_TIMEOUT", "Sharpening took too long."
                ) from exc
            except httpx.HTTPError:
                last = ProviderError(
                    "enhance_gpu", "AI_UNAVAILABLE", "The sharpening service is not reachable."
                )
                time.sleep(backoff_delay(attempt, base=4.0, cap=60.0))
                continue
            if r.status_code in (401, 403):
                raise ProviderError(
                    "enhance_gpu",
                    "AI_NOT_CONFIGURED",
                    "The sharpening service refused the request.",
                )
            if r.status_code in RETRY_STATUSES:
                last = ProviderError(
                    "enhance_gpu", "AI_UNAVAILABLE", "The sharpening service is busy or starting."
                )
                time.sleep(
                    backoff_delay(attempt, base=4.0, cap=60.0, hint=retry_after_seconds(r.headers))
                )
                continue
            if r.status_code == 422:
                raise EnhanceInputError("This video can't be sharpened.")
            if r.status_code != 200 or len(r.content) < 100:
                raise ProviderError(
                    "enhance_gpu", "AI_FAILED", f"Sharpening failed ({r.status_code})."
                )
            tmp = dst.with_suffix(".part")
            tmp.write_bytes(r.content)
            tmp.replace(dst)
            try:
                return float(r.headers.get("X-Generation-Seconds", "0"))
            except ValueError:
                return 0.0
        raise last or ProviderError(
            "enhance_gpu", "AI_UNAVAILABLE", "The sharpening service is not reachable."
        )


class DemoEnhancer:
    """Lanczos scaling + mild unsharp: labelled demo output, never presented as AI."""

    info = ProviderInfo(kind="story", name="demo", model="lanczos", runs="demo")

    def enhance(
        self, src: Path, dst: Path, *, out_w: int, out_h: int, rotation: int, strength: str
    ) -> float:
        started = time.time()
        # -copyts keeps each frame's original time (the pieces are joined by timestamp). FFmpeg
        # rotates from the stream's display matrix itself ([rotation] is informative).
        subprocess.run(
            [
                "ffmpeg", "-v", "error", "-y", "-copyts", "-i", str(src), "-an",
                "-vf", f"scale={out_w}:{out_h}:flags=lanczos,unsharp=5:5:0.6",
                "-fps_mode", "passthrough", "-c:v", "libx264", "-crf", "18", "-bf", "0",
                "-pix_fmt", "yuv420p", str(dst),
            ],
            check=True, capture_output=True, timeout=600,
        )  # fmt: skip
        return time.time() - started


def get_enhancer(settings):
    if settings.enhance_provider == "gpu":
        return GpuEnhancer(
            settings.enhance_gpu_url or settings.dub_gpu_url,
            settings.enhance_gpu_token or settings.dub_gpu_token,
            settings.enhance_gpu_timeout_seconds,
        )
    if settings.enhance_provider == "demo":
        return DemoEnhancer()
    raise ProviderError(
        "enhance", "AI_NOT_CONFIGURED", "AI sharpening is not offered on this server."
    )
