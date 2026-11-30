"""Audit patch 3: config, celery, auth hardening, quotas, retries, protocol whitelists, cleanup."""

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def rd(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8").replace("\r\n", "\n")


def wr(rel: str, s: str) -> None:
    (ROOT / rel).write_text(s, encoding="utf-8", newline="\n")
    print("ok", rel)


def sub(rel: str, old: str, new: str, count: int = 1) -> None:
    s = rd(rel)
    if new in s and old not in s:
        print("already", rel)
        return
    if s.count(old) != count:
        raise SystemExit(f"{rel}: {s.count(old)} matches (want {count}) for {old[:80]!r}")
    wr(rel, s.replace(old, new))


# ------------------------------------------------------------------ config
sub("backend/app/config.py", '    app_env: str = "development"\n', '    app_env: str = "production"  # development must be chosen on purpose (APP_ENV=development)\n')
sub(
    "backend/app/config.py",
    "    max_voices_per_user: int = 3\n",
    '''    max_voices_per_user: int = 3
    # Limits on paid or heavy work per user (app.services.quota).
    max_active_clip_jobs: int = 30
    max_clip_jobs_per_day: int = 300
    max_active_project_ai: int = 3
    max_project_ai_per_day: int = 60
    max_active_dubs: int = 2
    max_dubs_per_day: int = 20
    # A job still queued/running after this long is failed by the reaper.
    stuck_clip_job_minutes: int = 45
    stuck_project_ai_minutes: int = 30
    stuck_dub_minutes: int = 60
    stuck_voice_minutes: int = 15
    # Operations
    sentry_dsn: str = ""
    internal_health_token: str = ""  # enables /health/internal
    legacy_api_enabled: bool | None = None  # the v1 server-side editor; None = development only
    db_pool_size: int = 10
    db_max_overflow: int = 20
''',
)
sub(
    "backend/app/config.py",
    "@lru_cache\ndef get_settings",
    '''    @property
    def legacy_enabled(self) -> bool:
        return self.app_env == "development" if self.legacy_api_enabled is None else self.legacy_api_enabled


@lru_cache
def get_settings''',
)

# ------------------------------------------------------------------ database pool
sub(
    "backend/app/db/base.py",
    """engine = create_engine(
    settings.database_url,
    pool_pre_ping=True,
    pool_size=5,
    max_overflow=10,
)""",
    """_pg = settings.database_url.startswith("postgresql")
engine = create_engine(
    settings.database_url,
    pool_pre_ping=True,
    pool_size=settings.db_pool_size,
    max_overflow=settings.db_max_overflow,
    pool_timeout=10,  # a saturated pool answers 503 quickly instead of freezing requests
    pool_recycle=1800,
    **({"connect_args": {"connect_timeout": 5}} if _pg else {}),
)""",
)

# ------------------------------------------------------------------ celery
wr(
    "backend/app/workers/celery_app.py",
    '''from celery import Celery

from app.config import settings

celery_app = Celery(
    "storyforge",
    broker=settings.redis_url,
    backend=settings.redis_url,
    include=[
        "app.workers.tasks",
        "app.workers.clip_tasks",
        "app.workers.dub_tasks",
        "app.workers.maintenance",
    ],
)
celery_app.conf.update(
    task_serializer="json",
    accept_content=["json"],
    result_serializer="json",
    task_acks_late=True,
    # A worker killed mid-task (out of memory) re-queues the task instead of losing it silently.
    task_reject_on_worker_lost=True,
    worker_prefetch_multiplier=1,
    task_track_started=True,
    timezone="UTC",
    enable_utc=True,
    # No task may run for ever: soft limit raises inside the task, hard limit kills it.
    task_soft_time_limit=1500,
    task_time_limit=1800,
    # Redis redelivers an unacknowledged task after this long; it must exceed the longest task.
    broker_transport_options={"visibility_timeout": 3 * 3600},
    result_expires=3600,
    broker_connection_retry_on_startup=True,
    # Each kind of work has its own queue and worker, so a long dub or render never blocks analysis.
    task_routes={
        "app.workers.clip_tasks.run_clip_analysis": {"queue": "clips"},
        "app.workers.clip_tasks.run_project_ai": {"queue": "clips"},
        "app.workers.dub_tasks.verify_voice": {"queue": "voice"},
        "app.workers.dub_tasks.run_dub": {"queue": "dub"},
        "app.workers.clip_tasks.purge_expired_clip_jobs": {"queue": "celery"},
        "app.workers.maintenance.reap_stuck_jobs": {"queue": "celery"},
        "app.workers.maintenance.purge_expired": {"queue": "celery"},
        "app.workers.maintenance.heartbeat": {"queue": "celery"},
    },
    beat_schedule={
        "purge-expired-clip-jobs": {
            "task": "app.workers.clip_tasks.purge_expired_clip_jobs",
            "schedule": 3600.0,
        },
        "purge-expired": {"task": "app.workers.maintenance.purge_expired", "schedule": 3600.0},
        "reap-stuck-jobs": {"task": "app.workers.maintenance.reap_stuck_jobs", "schedule": 300.0},
        "heartbeat": {"task": "app.workers.maintenance.heartbeat", "schedule": 60.0},
    },
)
''',
)

# ------------------------------------------------------------------ main: docs, headers, logging, legacy
sub(
    "backend/app/main.py",
    'from app.config import settings\n\napp = FastAPI(',
    'from app.config import settings\nfrom app.logging_setup import request_id_var, setup as setup_logging\n\nsetup_logging(settings.log_level, settings.sentry_dsn, settings.app_env)\n\n_DEV = settings.app_env == "development"\n\napp = FastAPI(',
)
sub(
    "backend/app/main.py",
    '    docs_url="/docs",\n    redoc_url="/redoc",\n',
    '    docs_url="/docs" if _DEV else None,  # the API map is not for the public internet\n    redoc_url="/redoc" if _DEV else None,\n    openapi_url="/openapi.json" if _DEV else None,\n',
)
sub(
    "backend/app/main.py",
    """    request_id = errors.request_id_for(request)
    response = await call_next(request)
    response.headers["X-Request-Id"] = request_id
    return response""",
    """    request_id = errors.request_id_for(request)
    token = request_id_var.set(request_id)
    try:
        response = await call_next(request)
    finally:
        request_id_var.reset(token)
    response.headers["X-Request-Id"] = request_id
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["X-Frame-Options"] = "DENY"
    if not _DEV:
        response.headers["Strict-Transport-Security"] = "max-age=31536000; includeSubDomains"
    return response""",
)
sub(
    "backend/app/main.py",
    """app.include_router(projects_router, prefix=_V1)
app.include_router(media_router, prefix=_V1)
app.include_router(analysis_router, prefix=_V1)
app.include_router(visual_router, prefix=_V1)
app.include_router(manifest_router, prefix=_V1)
app.include_router(renders_router, prefix=_V1)
app.include_router(jobs_router, prefix=_V1)
""",
    """app.include_router(projects_router, prefix=_V1)  # kept: the app lists earlier server projects
if settings.legacy_enabled:  # v1 server-side editing: heavy, unused by the app, off in production
    app.include_router(media_router, prefix=_V1)
    app.include_router(analysis_router, prefix=_V1)
    app.include_router(visual_router, prefix=_V1)
    app.include_router(manifest_router, prefix=_V1)
    app.include_router(renders_router, prefix=_V1)
    app.include_router(jobs_router, prefix=_V1)
""",
)

# ------------------------------------------------------------------ auth hardening
sub(
    "backend/app/api/deps.py",
    "import logging\nimport threading\nimport uuid\n",
    "import logging\nimport threading\nimport time\nimport uuid\n",
)
sub(
    "backend/app/api/deps.py",
    """    _lock = threading.Lock()

    @classmethod
    def key_for(cls, token: str) -> Any:
        url =""",
    """    _lock = threading.Lock()
    _unknown: dict[str, float] = {}  # key id -> when it was not found (no refetch for 60 s)

    @classmethod
    def key_for(cls, token: str) -> Any:
        kid = jwt.get_unverified_header(token).get("kid")
        if kid and time.monotonic() - cls._unknown.get(kid, -1e9) < 60:
            raise jwt.InvalidTokenError("unknown signing key")
        url =""",
)
sub(
    "backend/app/api/deps.py",
    "        return client.get_signing_key_from_jwt(token).key\n",
    """        try:
            return client.get_signing_key_from_jwt(token).key
        except jwt.PyJWKClientError as exc:
            if kid and "Unable to find" in str(exc):
                if len(cls._unknown) > 200:
                    cls._unknown.clear()
                cls._unknown[kid] = time.monotonic()
                raise jwt.InvalidTokenError("unknown signing key") from exc
            raise
""",
)
sub("backend/app/api/deps.py", '        raise _unauthorized(f"Invalid token: {exc}") from exc', '        raise _unauthorized("Invalid token") from exc')
sub(
    "backend/app/api/deps.py",
    """    user = db.query(User).filter(func.lower(User.email) == email).first()
    if user is not None:
        return user  # same person, earlier development account: keep their projects
""",
    """    # Only on a developer machine: an earlier development account with this email is the same
    # person. In production an account is found by its Supabase id alone, so signing up with
    # someone else's address (before confirming it) can never open their data.
    if settings.app_env == "development":
        user = db.query(User).filter(func.lower(User.email) == email).first()
        if user is not None:
            return user
""",
)
sub(
    "backend/app/api/deps.py",
    """        db.rollback()
        user = db.query(User).filter(func.lower(User.email) == email).one()
    return user""",
    """        db.rollback()
        user = db.get(User, sub)
        if user is None and settings.app_env == "development":
            user = db.query(User).filter(func.lower(User.email) == email).first()
        if user is None:
            raise _unauthorized("This account could not be opened") from None
    return user""",
)
sub(
    "backend/app/api/v1/auth.py",
    "    if settings.app_env != \"development\":",
    "    if settings.app_env != \"development\" or not settings.dev_auth_enabled:",
)

# ------------------------------------------------------------------ quotas and conditional start
sub("backend/app/api/v1/clip_jobs.py", "from fastapi import APIRouter, Depends, HTTPException\n", "from fastapi import APIRouter, Depends, HTTPException\nfrom sqlalchemy import update\n")
sub("backend/app/api/v1/clip_jobs.py", "from app.config import settings\n", "from app.config import settings\nfrom app.services.quota import enforce\n")
sub(
    "backend/app/api/v1/clip_jobs.py",
    '    "VOICE_FAILED",\n}',
    '    "VOICE_FAILED",\n    "ANALYSIS_TIMEOUT",\n}',
)
sub(
    "backend/app/api/v1/clip_jobs.py",
    """        raise HTTPException(413, "Clips can be up to 15 minutes long.")
    job = ClipJob(""",
    """        raise HTTPException(413, "Clips can be up to 15 minutes long.")
    enforce(
        db,
        ClipJob,
        current_user.id,
        active_statuses=(ClipJobStatus.uploaded, *CLIP_JOB_ACTIVE),
        max_active=settings.max_active_clip_jobs,
        max_per_day=settings.max_clip_jobs_per_day,
        what="clip analyses",
    )
    job = ClipJob(""",
)
sub(
    "backend/app/api/v1/clip_jobs.py",
    """    job.status, job.stage, job.progress = ClipJobStatus.queued, "queued", 0
    db.commit()
    try:
        from app.workers.clip_tasks import run_clip_analysis""",
    """    claimed = db.execute(
        update(ClipJob)
        .where(ClipJob.id == job.id, ClipJob.status == ClipJobStatus.uploaded)
        .values(status=ClipJobStatus.queued, stage="queued", progress=0)
    ).rowcount
    db.commit()
    if claimed != 1:  # a second tap or retry started it first: do not queue it twice
        db.refresh(job)
        return _out(job)
    try:
        from app.workers.clip_tasks import run_clip_analysis""",
)
sub("backend/app/api/v1/project_ai.py", "from app.config import settings\n", "from app.config import settings\nfrom app.services.quota import enforce\n")
sub(
    "backend/app/api/v1/project_ai.py",
    '''            raise HTTPException(409, "Every clip must finish its analysis first.")
    job = ProjectAiJob(''',
    '''            raise HTTPException(409, "Every clip must finish its analysis first.")
    enforce(
        db,
        ProjectAiJob,
        current_user.id,
        active_statuses=("queued", "running"),
        max_active=settings.max_active_project_ai,
        max_per_day=settings.max_project_ai_per_day,
        what="AI edits",
    )
    job = ProjectAiJob(''',
)
sub("backend/app/api/v1/dubbing.py", "from app.config import settings\n", "from app.config import settings\nfrom app.services.quota import enforce\n")
sub(
    "backend/app/api/v1/dubbing.py",
    '''    if total > settings.max_video_duration_seconds:
        raise HTTPException(413, "Dubbing works on videos up to 15 minutes.")
''',
    '''    if total > settings.max_video_duration_seconds:
        raise HTTPException(413, "Dubbing works on videos up to 15 minutes.")
    enforce(
        db,
        DubJob,
        current_user.id,
        active_statuses=("queued", "running"),
        max_active=settings.max_active_dubs,
        max_per_day=settings.max_dubs_per_day,
        what="dubs",
    )
''',
)
sub(
    "backend/app/api/v1/dubbing.py",
    '.filter(VoiceProfile.owner_id == current_user.id, VoiceProfile.status != "failed")',
    '.filter(\n            VoiceProfile.owner_id == current_user.id,\n            VoiceProfile.status.in_(("ready", "verifying")),  # unfinished tries do not count\n        )',
)

# ------------------------------------------------------------------ clip task retries and orphans
sub(
    "backend/app/workers/clip_tasks.py",
    "    audio_key = job.audio_key\n\n    def fail(",
    "    audio_key = job.audio_key\n    owner_id = job.owner_id\n    retrying = False\n\n    def fail(",
)
sub(
    "backend/app/workers/clip_tasks.py",
    """    except ProviderError as exc:
        logger.warning("clip job %s: %s (%s)", job_id, exc, exc.code)
        return fail(exc.code, exc.message)""",
    """    except ProviderError as exc:
        logger.warning("clip job %s: %s (%s)", job_id, exc, exc.code)
        if exc.retryable and self.request.retries < self.max_retries:
            # A busy or briefly unreachable provider: keep the uploaded audio and try again later.
            retrying = True
            _advance(
                db,
                job_id,
                status=ClipJobStatus.queued,
                stage="retrying",
                message="The speech service is busy. Trying again.",
            )
            raise self.retry(
                exc=exc, countdown=backoff_delay(self.request.retries, base=30.0, cap=600.0)
            ) from exc
        return fail(exc.code, exc.message)""",
)
sub(
    "backend/app/workers/clip_tasks.py",
    """        if audio_key:
            try:
                storage.delete_object(audio_key)
            except Exception:
                logger.warning("could not delete uploaded audio for clip job %s", job_id)
        db.close()""",
    """        if audio_key and not retrying:
            try:
                storage.delete_object(audio_key)
            except Exception:
                logger.warning("could not delete uploaded audio for clip job %s", job_id)
        if db.get(ClipJob, job_id) is None:  # the clip was deleted while we worked: leave nothing
            storage.delete_prefix(f"clips/{owner_id}/{job_id}")
        db.close()""",
)
sub(
    "backend/app/workers/clip_tasks.py",
    "    from app.ai.base import ProviderError\n    from app.config import settings\n    from app.db.base import SessionLocal\n    from app.db.models import ClipJob, ClipJobStatus\n    from app.media.pauses",
    "    from app.ai.base import ProviderError\n    from app.ai.retry import backoff_delay\n    from app.config import settings\n    from app.db.base import SessionLocal\n    from app.db.models import ClipJob, ClipJobStatus\n    from app.media.pauses",
)

# ------------------------------------------------------------------ account deletion covers dub folders
sub(
    "backend/app/api/v1/account.py",
    '    storage.delete_prefix(f"voices/{user_id}")  # AI voice samples\n',
    '    storage.delete_prefix(f"voices/{user_id}")  # AI voice samples\n    storage.delete_prefix(f"dubs/{user_id}")  # dub tracks\n',
)

# ------------------------------------------------------------------ ffmpeg/ffprobe: files only
sub("backend/app/services/voices.py", '["ffprobe", "-v", "error", "-show_entries"', '["ffprobe", "-v", "error", "-protocol_whitelist", "file", "-show_entries"')
sub("backend/app/services/voices.py", '["ffmpeg", "-v", "error", "-y", "-i", str(src)', '["ffmpeg", "-v", "error", "-protocol_whitelist", "file", "-y", "-i", str(src)')
sub("backend/app/services/dubbing.py", 'cmd = ["ffmpeg", "-v", "error", "-i", "pipe:0"]', 'cmd = ["ffmpeg", "-v", "error", "-protocol_whitelist", "pipe", "-i", "pipe:0"]')

# ------------------------------------------------------------------ voice fixes
sub("backend/app/workers/dub_tasks.py", '    upload_key = voice.upload_key\n    retrying = False\n', '    upload_key, owner_id = voice.upload_key, voice.owner_id\n    retrying = False\n')
sub("backend/app/workers/dub_tasks.py", 'storage.delete_prefix(f"voices/{voice.owner_id}/{voice_id}")', 'storage.delete_prefix(f"voices/{owner_id}/{voice_id}")')

# ------------------------------------------------------------------ test env: tests run as development
sub("backend/tests/conftest.py", "import os\nimport shutil\n", 'import os\n\nos.environ.setdefault("APP_ENV", "development")  # before app.config is imported\n\nimport shutil\n')
sub(
    "backend/tests/test_dubbing.py",
    "assert key.startswith(f\"clips/{owner}/{c1}/dub/\")",
    "assert key.startswith(f\"dubs/{owner}/{job_id}/\")",
)
