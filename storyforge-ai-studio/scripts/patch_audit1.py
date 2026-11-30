"""One-off patch script for audit findings (provider backoff, GPU auth). Exact-match replacements."""

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def sub(rel: str, old: str, new: str, count: int = 1) -> None:
    p = ROOT / rel
    s = p.read_text(encoding="utf-8")
    s = s.replace("\r\n", "\n")
    n = s.count(old)
    if n != count:
        raise SystemExit(f"{rel}: expected {count} match(es), found {n} for: {old[:70]!r}")
    p.write_text(s.replace(old, new), encoding="utf-8", newline="\n")
    print("ok", rel)


# ---- Gemini editorial pass: backoff that respects Retry-After ----
sub(
    "backend/app/ai/edit_brain.py",
    """        for attempt in range(2):
            try:
                r = httpx.post(
                    url, json=body, headers={"x-goog-api-key": self._key}, timeout=self._timeout
                )""",
    """        for attempt in range(5):
            try:
                r = httpx.post(
                    url, json=body, headers={"x-goog-api-key": self._key}, timeout=self._timeout
                )""",
)
sub(
    "backend/app/ai/edit_brain.py",
    """            if r.status_code == 429 or r.status_code >= 500:
                if attempt == 0:
                    time.sleep(2)
                    continue
                raise ProviderError(
                    "gemini", "AI_UNAVAILABLE", "The AI service is busy. Try again shortly."
                )""",
    """            if r.status_code == 429 or r.status_code >= 500:
                if attempt < 4:
                    time.sleep(backoff_delay(attempt, hint=retry_after_seconds(r.headers)))
                    continue
                raise ProviderError(
                    "gemini", "AI_UNAVAILABLE", "The AI service is busy. Try again shortly."
                )""",
)
sub(
    "backend/app/ai/edit_brain.py",
    "import httpx\n",
    "import httpx\n\nfrom app.ai.retry import backoff_delay, retry_after_seconds\n",
)

# ---- Gemini translation ----
sub(
    "backend/app/ai/dub.py",
    """        for attempt in range(2):
            try:
                r = httpx.post(
                    url,
                    json=body,
                    headers={"x-goog-api-key": self._key},
                    timeout=self._timeout,
                )""",
    """        for attempt in range(5):
            try:
                r = httpx.post(
                    url,
                    json=body,
                    headers={"x-goog-api-key": self._key},
                    timeout=self._timeout,
                )""",
)
sub(
    "backend/app/ai/dub.py",
    """            if r.status_code == 429 or r.status_code >= 500:
                if attempt == 0:
                    time.sleep(2)
                    continue""",
    """            if r.status_code == 429 or r.status_code >= 500:
                if attempt < 4:
                    time.sleep(backoff_delay(attempt, hint=retry_after_seconds(r.headers)))
                    continue""",
)
sub(
    "backend/app/ai/dub.py",
    "from app.ai.base import ProviderError, ProviderInfo\n",
    "from app.ai.base import ProviderError, ProviderInfo\nfrom app.ai.retry import RETRY_STATUSES, backoff_delay, retry_after_seconds\n",
)

# ---- GPU voice client: cold starts, 429/502/503/504, connection errors ----
p = ROOT / "backend/app/ai/dub.py"
s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
a = s.index("    def speak(self, text: str, language: str, reference: Path) -> bytes:\n        ref = reference.read_bytes()")
b = s.index("class DemoVoice:")
new_speak = '''    def speak(self, text: str, language: str, reference: Path) -> bytes:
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
                raise ProviderError("dub_gpu", "AI_TIMEOUT", "The voice service took too long.") from exc
            except httpx.HTTPError as exc:
                last = ProviderError("dub_gpu", "AI_UNAVAILABLE", "The voice service is not reachable.")
                last.__cause__ = exc
                time.sleep(backoff_delay(attempt, base=4.0, cap=60.0))
                continue
            if r.status_code in (401, 403):
                raise ProviderError("dub_gpu", "AI_NOT_CONFIGURED", "The voice service refused the request.")
            if r.status_code in RETRY_STATUSES:
                last = ProviderError("dub_gpu", "AI_UNAVAILABLE", "The voice service is busy or starting.")
                time.sleep(backoff_delay(attempt, base=4.0, cap=60.0, hint=retry_after_seconds(r.headers)))
                continue
            if r.status_code != 200 or not r.content.startswith(b"RIFF"):
                raise ProviderError("dub_gpu", "AI_FAILED", f"The voice service failed ({r.status_code}).")
            return r.content
        raise last or ProviderError("dub_gpu", "AI_UNAVAILABLE", "The voice service is not reachable.")


'''
s = s[:a] + new_speak + s[b:]
p.write_text(s, encoding="utf-8", newline="\n")
print("ok gpu client")

# ---- GPU service: constant-time token compare, unset token is a config error not 'unavailable' ----
sub(
    "gpu/app.py",
    '''    if not TOKEN:
        raise HTTPException(503, "DUB_GPU_TOKEN is not set on the GPU service")
    if authorization != f"Bearer {TOKEN}":
        raise HTTPException(401, "Bad token")''',
    '''    if not TOKEN:
        raise HTTPException(403, "DUB_GPU_TOKEN is not set on the GPU service")
    if not hmac.compare_digest(authorization or "", f"Bearer {TOKEN}"):
        raise HTTPException(401, "Bad token")''',
)
sub("gpu/app.py", "import hashlib\n", "import hashlib\nimport hmac\n")

# ---- Sarvam: more attempts with backoff and Retry-After ----
sub(
    "backend/app/ai/sarvam.py",
    "        for attempt in range(3):\n            try:\n                with wav.open",
    "        for attempt in range(5):\n            try:\n                with wav.open",
)
sub(
    "backend/app/ai/sarvam.py",
    """            except httpx.TimeoutException as exc:
                if attempt < 2:
                    continue""",
    """            except httpx.TimeoutException as exc:
                if attempt < 2:
                    time.sleep(backoff_delay(attempt))
                    continue""",
)
sub(
    "backend/app/ai/sarvam.py",
    """            except httpx.HTTPError as exc:
                if attempt < 2:
                    time.sleep(1 + attempt)
                    continue""",
    """            except httpx.HTTPError as exc:
                if attempt < 4:
                    time.sleep(backoff_delay(attempt))
                    continue""",
)
sub(
    "backend/app/ai/sarvam.py",
    """            if r.status_code in (429, 500, 502, 503, 504) and attempt < 2:
                time.sleep(2 + 2 * attempt)
                continue""",
    """            if r.status_code in RETRY_STATUSES and attempt < 4:
                time.sleep(backoff_delay(attempt, hint=retry_after_seconds(r.headers)))
                continue""",
)
