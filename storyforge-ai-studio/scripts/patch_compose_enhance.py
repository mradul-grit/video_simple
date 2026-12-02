"""docker-compose.yml: AI sharpening (enhance-worker, API setting, GPU service profile)."""

from pathlib import Path

p = Path(__file__).resolve().parents[1] / "docker-compose.yml"
s = p.read_text(encoding="utf-8").replace("\r\n", "\n")


def sub(old: str, new: str) -> None:
    global s
    if new in s:
        return
    if old not in s:
        raise SystemExit(f"missing: {old[:70]!r}")
    s = s.replace(old, new, 1)


sub(
    "      COMFYUI_BASE_URL: http://host.docker.internal:8188\n    extra_hosts:\n",
    "      COMFYUI_BASE_URL: http://host.docker.internal:8188\n"
    "      # AI video sharpening (docs/ENHANCEMENT.md): gpu | demo | off.\n"
    "      ENHANCE_PROVIDER: ${ENHANCE_PROVIDER:-gpu}\n"
    "    extra_hosts:\n",
)
sub(
    "  # Voice model service (Chatterbox Multilingual, MIT).",
    """  # AI video sharpening: one clip at a time (the GPU is the bottleneck), its own queue.
  enhance-worker:
    profiles: ["enhance"]
    user: "0:0"
    build:
      context: ./backend
    environment:
      APP_ENV: ${APP_ENV:-development}
      DATABASE_URL: postgresql+psycopg://storyforge:storyforge_dev_only@postgres:5432/storyforge
      REDIS_URL: redis://redis:6379/0
      LOCAL_STORAGE_ROOT: /app/media_data
      ENHANCE_PROVIDER: ${ENHANCE_PROVIDER:-gpu}
      ENHANCE_GPU_URL: ${ENHANCE_GPU_URL:-http://gpu:8100}
      ENHANCE_GPU_TOKEN: ${ENHANCE_GPU_TOKEN:-${DUB_GPU_TOKEN:-}}
      # A CPU-only dev machine needs about a second per small frame: short pieces, long waits.
      ENHANCE_PIECE_SECONDS: ${ENHANCE_PIECE_SECONDS:-2}
      ENHANCE_GPU_TIMEOUT_SECONDS: ${ENHANCE_GPU_TIMEOUT_SECONDS:-3600}
      STUCK_ENHANCE_MINUTES: ${STUCK_ENHANCE_MINUTES:-600}
    volumes:
      - ./backend:/app
      - media_data:/app/media_data
    depends_on:
      postgres:
        condition: service_healthy
      redis:
        condition: service_healthy
    command: ["celery", "-A", "app.workers.celery_app", "worker", "--loglevel=INFO", "--concurrency=1", "-Q", "enhance", "-n", "enhance@%h"]
    restart: unless-stopped
  # Voice model service (Chatterbox Multilingual, MIT).""",
)
sub('  gpu:\n    profiles: ["dub"]\n', '  gpu:\n    profiles: ["dub", "enhance"]\n')
sub(
    "      context: ./gpu\n    environment:\n      DUB_GPU_TOKEN: ${DUB_GPU_TOKEN:-}\n",
    "      context: ./gpu\n    environment:\n      DUB_GPU_TOKEN: ${DUB_GPU_TOKEN:-}\n"
    "      ENHANCE_MODEL_DIR: /models/realesrgan\n",
)
p.write_text(s, encoding="utf-8")
print("ok")
