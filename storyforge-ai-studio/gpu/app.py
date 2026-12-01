"""StoryForge GPU service: voice-cloned speech (Chatterbox Multilingual, MIT) and AI video
sharpening (Real-ESRGAN compact, BSD-3-Clause; see enhance.py).

One small HTTP service so the same image runs on a serverless GPU (scale to zero, billed per
second), a rented GPU box, or a laptop CPU for development. The StoryForge worker is its only
client; requests carry a shared token. Nothing is stored: the reference voice and the text
arrive with each request and the speech goes back in the response.

POST /v1/tts      form: text, language, reference (audio file), exaggeration, cfg_weight
                  -> audio/wav (mono, the model's sample rate)
POST /v1/enhance  form: video (MP4, picture only), out_w, out_h, rotation, denoise, stabilize
                  -> video/mp4 (H.264, same frame timestamps)
GET  /health      -> model, device, languages
"""

from __future__ import annotations

import hashlib
import hmac
import io
import logging
import os
import tempfile
import threading
import time
from collections import OrderedDict
from typing import Annotated, Any

from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, UploadFile
from fastapi.responses import FileResponse, Response
from starlette.background import BackgroundTask

logger = logging.getLogger("storyforge.gpu")
logging.basicConfig(level=logging.INFO)

TOKEN = os.environ.get("DUB_GPU_TOKEN", "")
MAX_TEXT = 600  # characters per request: one or two spoken sentences
MAX_REFERENCE_BYTES = 8 * 1024 * 1024
LANGUAGES = {
    "ar", "da", "de", "el", "en", "es", "fi", "fr", "he", "hi", "it", "ja", "ko", "ms", "nl",
    "no", "pl", "pt", "ru", "sv", "sw", "tr", "zh",
}  # fmt: skip
# Characters per second people speak, per language; the token cap below follows from it.
RATES = {"ja": 7.0, "ko": 7.0, "zh": 5.0, "ar": 12.0, "hi": 13.0, "ru": 13.0, "pl": 13.0}
TOKENS_PER_SECOND = 25  # Chatterbox speech tokens


def token_cap(text: str, language: str) -> int:
    """Most speech tokens a line can need: 1.8x its natural length, plus a margin. The model
    otherwise samples up to 1,000 tokens (40 s), slowly, and may invent words past the text."""
    seconds = len(text) / RATES.get(language, 14.0)
    return min(1000, int(seconds * 1.8 * TOKENS_PER_SECOND) + 40)


app = FastAPI(title="StoryForge GPU", docs_url=None, redoc_url=None)


def _auth(authorization: Annotated[str | None, Header()] = None) -> None:
    if not TOKEN:
        raise HTTPException(403, "DUB_GPU_TOKEN is not set on the GPU service")
    if not hmac.compare_digest(authorization or "", f"Bearer {TOKEN}"):
        raise HTTPException(401, "Bad token")


class _Model:
    """Loaded once on first use; one generation at a time (the GPU is the bottleneck)."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._model: Any = None
        self.device = "cpu"
        self.variant = "unloaded"
        # Voice conditioning per reference audio: computing it takes a few seconds.
        self._conds: OrderedDict[str, Any] = OrderedDict()

    def _load(self) -> Any:
        if self._model is None:
            import torch
            from chatterbox.mtl_tts import ChatterboxMultilingualTTS

            self.device = "cuda" if torch.cuda.is_available() else "cpu"
            started = time.time()
            try:  # newer releases ship the V3 checkpoint behind a flag
                self._model = ChatterboxMultilingualTTS.from_pretrained(device=self.device, t3_model="v3")
                self.variant = "multilingual-v3"
            except TypeError:
                self._model = ChatterboxMultilingualTTS.from_pretrained(device=self.device)
                self.variant = "multilingual"
            logger.info("loaded chatterbox %s on %s in %.1fs", self.variant, self.device, time.time() - started)
        return self._model

    def speak(self, text: str, language: str, reference: bytes, exaggeration: float, cfg_weight: float) -> bytes:
        import torchaudio

        key = hashlib.sha256(reference).hexdigest() + f":{exaggeration:.2f}"
        with self._lock:
            model = self._load()
            conds = self._conds.get(key)
            if conds is None:
                with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as f:
                    f.write(reference)
                    path = f.name
                try:
                    model.prepare_conditionals(path, exaggeration=exaggeration)
                finally:
                    os.unlink(path)
                conds = model.conds
                self._conds[key] = conds
                while len(self._conds) > 32:
                    self._conds.popitem(last=False)
            else:
                self._conds.move_to_end(key)
            model.conds = conds
            inference = model.t3.inference
            cap = token_cap(text, language)

            def capped(*args: Any, **kwargs: Any) -> Any:
                kwargs["max_new_tokens"] = min(kwargs.get("max_new_tokens") or 1000, cap)
                return inference(*args, **kwargs)

            model.t3.inference = capped  # generate() hard-codes 1,000
            try:
                wav = model.generate(text, language_id=language, exaggeration=exaggeration, cfg_weight=cfg_weight)
            finally:
                model.t3.inference = inference
            buf = io.BytesIO()
            torchaudio.save(buf, wav.cpu(), model.sr, format="wav")
            return buf.getvalue()


MODEL = _Model()


@app.get("/health")
def health() -> dict[str, Any]:
    return {"ok": True, "model": MODEL.variant, "device": MODEL.device, "languages": sorted(LANGUAGES)}


@app.post("/v1/tts", dependencies=[Depends(_auth)])
def tts(
    text: Annotated[str, Form(min_length=1, max_length=MAX_TEXT)],
    language: Annotated[str, Form()],
    reference: Annotated[UploadFile, File()],
    exaggeration: Annotated[float, Form(ge=0.25, le=2.0)] = 0.5,
    cfg_weight: Annotated[float, Form(ge=0.0, le=1.0)] = 0.5,
) -> Response:
    if language not in LANGUAGES:
        raise HTTPException(422, f"Unsupported language {language}")
    ref = reference.file.read(MAX_REFERENCE_BYTES + 1)
    if not ref or len(ref) > MAX_REFERENCE_BYTES:
        raise HTTPException(413, "Reference audio is missing or too large")
    started = time.time()
    audio = MODEL.speak(text.strip(), language, ref, exaggeration, cfg_weight)
    seconds = time.time() - started
    logger.info("tts %s %d chars in %.1fs", language, len(text), seconds)
    return Response(audio, media_type="audio/wav", headers={"X-Generation-Seconds": f"{seconds:.2f}"})


MAX_VIDEO_BYTES = 400 * 1024 * 1024


@app.post("/v1/enhance", dependencies=[Depends(_auth)])
def enhance(
    video: Annotated[UploadFile, File()],
    out_w: Annotated[int, Form(ge=64, le=2560)],
    out_h: Annotated[int, Form(ge=64, le=2560)],
    rotation: Annotated[int, Form()] = 0,
    denoise: Annotated[float, Form(ge=0.0, le=1.0)] = 0.5,
    stabilize: Annotated[float, Form(ge=0.0, le=0.8)] = 0.5,
) -> FileResponse:
    """One piece of video (a few seconds, cut on key frames by the worker) in, sharpened out."""
    from pathlib import Path

    from enhance import ENHANCER

    if out_w % 2 or out_h % 2:
        raise HTTPException(422, "Output size must be even")
    work = Path(tempfile.mkdtemp(prefix="enh_"))
    src, dst = work / "in.mp4", work / "out.mp4"

    def cleanup() -> None:
        for f in (src, dst):
            f.unlink(missing_ok=True)
        work.rmdir()

    total = 0
    with src.open("wb") as f:
        while chunk := video.file.read(1 << 20):
            total += len(chunk)
            if total > MAX_VIDEO_BYTES:
                cleanup()
                raise HTTPException(413, "Video piece too large")
            f.write(chunk)
    try:
        stats = ENHANCER.run(src, dst, out_w=out_w, out_h=out_h, rotation=rotation, denoise=denoise, stabilize=stabilize)
    except ValueError as e:
        cleanup()
        raise HTTPException(422, f"Can't enhance this video: {e}") from e
    except Exception as e:  # damaged input, codec trouble
        cleanup()
        logger.exception("enhance failed")
        raise HTTPException(422, "Can't read this video") from e
    logger.info(
        "enhance %dx%d -> %dx%d, %d frames in %.1fs on %s",
        stats.in_w, stats.in_h, stats.out_w, stats.out_h, stats.frames, stats.seconds, stats.device,
    )
    return FileResponse(
        dst,
        media_type="video/mp4",
        headers={"X-Frames": str(stats.frames), "X-Generation-Seconds": f"{stats.seconds:.2f}", "X-Device": stats.device},
        background=BackgroundTask(cleanup),
    )