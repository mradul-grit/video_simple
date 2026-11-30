"""Infra patch: split workers per queue, scheduler process, APP_ENV, non-root image."""

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def rd(rel):
    return (ROOT / rel).read_text(encoding="utf-8").replace("\r\n", "\n")


def wr(rel, s):
    (ROOT / rel).write_text(s, encoding="utf-8", newline="\n")
    print("ok", rel)


def sub(rel, old, new, count=1):
    s = rd(rel)
    if new in s:
        print("already", rel)
        return
    if s.count(old) != count:
        raise SystemExit(f"{rel}: {s.count(old)} matches (want {count}) for {old[:70]!r}")
    wr(rel, s.replace(old, new))


C = "docker-compose.yml"
# development is explicit in the dev compose file: the server itself defaults to production
sub(
    C,
    "    environment:\n      # Supabase Auth: public values only",
    "    environment:\n      APP_ENV: ${APP_ENV:-development}  # this file is for development; see docker-compose.prod.yml\n      # Supabase Auth: public values only",
)
sub(
    C,
    "    environment:\n      DATABASE_URL: postgresql+psycopg://storyforge:storyforge_dev_only@postgres:5432/storyforge\n      REDIS_URL: redis://redis:6379/0\n      LOCAL_STORAGE_ROOT: /app/media_data\n      MANIFEST_SCHEMA_PATH: /schema/EDIT_MANIFEST.schema.json\n      OLLAMA_BASE_URL: http://host.docker.internal:11434\n      # Real AI providers (see app/ai). Set both to \"mock\" for labelled demo data instead.\n      TRANSCRIPTION_PROVIDER: ${TRANSCRIPTION_PROVIDER:-faster_whisper}\n      WHISPER_MODEL: ${WHISPER_MODEL:-small}\n      WHISPER_CPU_THREADS: ${WHISPER_CPU_THREADS:-4}\n      LLM_PROVIDER: ${LLM_PROVIDER:-ollama}\n      OLLAMA_MODEL: ${OLLAMA_MODEL:-llama3.2:3b}\n      # Editorial AI pass",
    "    environment:\n      APP_ENV: ${APP_ENV:-development}\n      DATABASE_URL: postgresql+psycopg://storyforge:storyforge_dev_only@postgres:5432/storyforge\n      REDIS_URL: redis://redis:6379/0\n      LOCAL_STORAGE_ROOT: /app/media_data\n      MANIFEST_SCHEMA_PATH: /schema/EDIT_MANIFEST.schema.json\n      OLLAMA_BASE_URL: http://host.docker.internal:11434\n      # Real AI providers (see app/ai). Set both to \"mock\" for labelled demo data instead.\n      TRANSCRIPTION_PROVIDER: ${TRANSCRIPTION_PROVIDER:-faster_whisper}\n      WHISPER_MODEL: ${WHISPER_MODEL:-small}\n      WHISPER_CPU_THREADS: ${WHISPER_CPU_THREADS:-4}\n      LLM_PROVIDER: ${LLM_PROVIDER:-ollama}\n      OLLAMA_MODEL: ${OLLAMA_MODEL:-llama3.2:3b}\n      # Editorial AI pass",
)
sub(
    C,
    '    # -Q: default queue plus the clip-analysis queue. -B: hourly purge of expired clip audio.\n    command: ["celery", "-A", "app.workers.celery_app", "worker", "--loglevel=INFO", "--concurrency=1", "-Q", "celery,clips", "-B"]\n',
    '''    # Default queue only (media validation, legacy renders, maintenance). Clip analysis, project AI
    # and voice checks have their own worker below; dubbing has `dub-worker`; `beat` schedules.
    command: ["celery", "-A", "app.workers.celery_app", "worker", "--loglevel=INFO", "--concurrency=1", "-Q", "celery", "-n", "default@%h"]
    restart: unless-stopped
  # Clip analysis, the editorial AI pass and voice checks: the user is waiting on these, so they
  # get their own worker (two at a time; raise --concurrency with RAM: each Whisper job uses ~1 GB).
  clips-worker:
    extends:
      service: worker
    command: ["celery", "-A", "app.workers.celery_app", "worker", "--loglevel=INFO", "--concurrency=2", "-Q", "clips,voice", "-n", "clips@%h"]
  # The scheduler: one process only (it enqueues the reaper, the purge and the heartbeat).
  beat:
    extends:
      service: worker
    command: ["celery", "-A", "app.workers.celery_app", "beat", "--loglevel=INFO", "-s", "/tmp/celerybeat-schedule"]
''',
)
sub(C, '"-Q", "dub", "-n", "dub@%h"]', '"-Q", "dub", "-n", "dub@%h"]\n    restart: unless-stopped')
sub(C, "    profiles: [\"dub\"]\n    build:\n      context: ./backend\n      args:\n        EXTRAS: dev,ai\n    environment:\n", "    profiles: [\"dub\"]\n    build:\n      context: ./backend\n      args:\n        EXTRAS: dev,ai\n    environment:\n      APP_ENV: ${APP_ENV:-development}\n")

# non-root image
sub(
    "backend/Dockerfile",
    'EXPOSE 8000\nCMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]',
    'RUN useradd --create-home --uid 10001 storyforge \\\n    && mkdir -p /app/media_data \\\n    && chown -R storyforge /app/media_data\nUSER storyforge\nEXPOSE 8000\nCMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "2", "--proxy-headers"]',
)
