"""Audit patch, remaining provider steps. Idempotent exact-match replacements (run from anywhere)."""

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def sub(rel: str, old: str, new: str) -> None:
    p = ROOT / rel
    s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
    if new in s:
        print("already", rel)
        return
    if s.count(old) != 1:
        raise SystemExit(f"{rel}: {s.count(old)} matches for {old[:80]!r}")
    p.write_text(s.replace(old, new), encoding="utf-8", newline="\n")
    print("ok", rel)


# Gemini translation
sub(
    "backend/app/ai/dub.py",
    "        for attempt in range(2):\n            try:\n                r = httpx.post(\n                    url, json=body",
    "        for attempt in range(5):\n            try:\n                r = httpx.post(\n                    url, json=body",
)
sub(
    "backend/app/ai/dub.py",
    "                if attempt == 0:\n                    time.sleep(2)\n                    continue\n                raise ProviderError(\n"
    '                    "gemini", "AI_UNAVAILABLE", "Translation is busy. Try again shortly."',
    "                if attempt < 4:\n                    time.sleep(backoff_delay(attempt, hint=retry_after_seconds(r.headers)))\n                    continue\n                raise ProviderError(\n"
    '                    "gemini", "AI_UNAVAILABLE", "Translation is busy. Try again shortly."',
)
sub(
    "backend/app/ai/dub.py",
    "from app.ai.base import ProviderError, ProviderInfo\n",
    "from app.ai.base import ProviderError, ProviderInfo\n"
    "from app.ai.retry import RETRY_STATUSES, backoff_delay, retry_after_seconds\n",
)

# GPU voice client
p = ROOT / "backend/app/ai/dub.py"
s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
if "for attempt in range(7)" not in s:
    a = s.index("    def speak(self, text: str, language: str, reference: Path) -> bytes:\n        ref = reference.read_bytes()")
    b = s.index("class DemoVoice:")
    s = (
        s[:a]
        + '''    def speak(self, text: str, language: str, reference: Path) -> bytes:
        ref = reference.read_bytes()
        last: ProviderError | None = None
        # A serverless GPU may need minutes to start and load the model: keep trying with growing
        # waits (about 5 minutes in all) before giving up on a line.
        for attempt in range(7):
            try:
                r = httpx.post(
                    f"{self._url}/v1/tts",
                    data={"text": text, "language": language},
                    files={"reference": ("reference.wav", ref, "audio/wav")},
                    headers={"Authorization": f"Bearer {self._token}"},
                    timeout=self._timeout,
                )
            except httpx.TimeoutException as exc:
                raise ProviderError(
                    "dub_gpu", "AI_TIMEOUT", "The voice service took too long."
                ) from exc
            except httpx.HTTPError:
                last = ProviderError(
                    "dub_gpu", "AI_UNAVAILABLE", "The voice service is not reachable."
                )
                time.sleep(backoff_delay(attempt, base=4.0, cap=60.0))
                continue
            if r.status_code in (401, 403):
                raise ProviderError(
                    "dub_gpu", "AI_NOT_CONFIGURED", "The voice service refused the request."
                )
            if r.status_code in RETRY_STATUSES:
                last = ProviderError(
                    "dub_gpu", "AI_UNAVAILABLE", "The voice service is busy or starting."
                )
                hint = retry_after_seconds(r.headers)
                time.sleep(backoff_delay(attempt, base=4.0, cap=60.0, hint=hint))
                continue
            if r.status_code != 200 or not r.content.startswith(b"RIFF"):
                raise ProviderError(
                    "dub_gpu", "AI_FAILED", f"The voice service failed ({r.status_code})."
                )
            return r.content
        raise last or ProviderError(
            "dub_gpu", "AI_UNAVAILABLE", "The voice service is not reachable."
        )


'''
        + s[b:]
    )
    p.write_text(s, encoding="utf-8", newline="\n")
    print("ok gpu client")

# GPU service: constant-time compare; an unset token is a config error, not "unavailable"
sub(
    "gpu/app.py",
    '    if not TOKEN:\n        raise HTTPException(503, "DUB_GPU_TOKEN is not set on the GPU service")\n'
    '    if authorization != f"Bearer {TOKEN}":\n        raise HTTPException(401, "Bad token")',
    '    if not TOKEN:\n        raise HTTPException(403, "DUB_GPU_TOKEN is not set on the GPU service")\n'
    '    if not hmac.compare_digest(authorization or "", f"Bearer {TOKEN}"):\n        raise HTTPException(401, "Bad token")',
)
sub("gpu/app.py", "import hashlib\n", "import hashlib\nimport hmac\n")

# Sarvam
sub(
    "backend/app/ai/sarvam.py",
    "        for attempt in range(3):\n            try:\n                with wav.open",
    "        for attempt in range(5):\n            try:\n                with wav.open",
)
sub(
    "backend/app/ai/sarvam.py",
    "            except httpx.TimeoutException as exc:\n                if attempt < 2:\n                    continue",
    "            except httpx.TimeoutException as exc:\n                if attempt < 2:\n                    time.sleep(backoff_delay(attempt))\n                    continue",
)
sub(
    "backend/app/ai/sarvam.py",
    "            except httpx.HTTPError as exc:\n                if attempt < 2:\n                    time.sleep(1 + attempt)\n                    continue",
    "            except httpx.HTTPError as exc:\n                if attempt < 4:\n                    time.sleep(backoff_delay(attempt))\n                    continue",
)
sub(
    "backend/app/ai/sarvam.py",
    "            if r.status_code in (429, 500, 502, 503, 504) and attempt < 2:\n                time.sleep(2 + 2 * attempt)\n                continue",
    "            if r.status_code in RETRY_STATUSES and attempt < 4:\n                time.sleep(backoff_delay(attempt, hint=retry_after_seconds(r.headers)))\n                continue",
)
sub(
    "backend/app/ai/sarvam.py",
    "from app.ai.base import ProviderError, ProviderInfo, Segment, Transcript, Word\n",
    "from app.ai.base import ProviderError, ProviderInfo, Segment, Transcript, Word\n"
    "from app.ai.retry import RETRY_STATUSES, backoff_delay, retry_after_seconds\n",
)
