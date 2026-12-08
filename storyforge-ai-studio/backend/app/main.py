"""StoryForge AI Studio — FastAPI application entry point."""

from __future__ import annotations

from fastapi import FastAPI, Request, Response
from fastapi.middleware.cors import CORSMiddleware

from app.api import errors
from app.api.health import router as health_router
from app.api.v1.account import router as account_router
from app.api.v1.analysis import router as analysis_router
from app.api.v1.auth import router as auth_router
from app.api.v1.clip_jobs import router as clip_jobs_router
from app.api.v1.dubbing import router as dubbing_router
from app.api.v1.enhance import router as enhance_router
from app.api.v1.feedback import router as feedback_router
from app.api.v1.images import router as images_router
from app.api.v1.jobs import router as jobs_router
from app.api.v1.line_priorities import router as line_priorities_router
from app.api.v1.manifest import router as manifest_router
from app.api.v1.media import router as media_router
from app.api.v1.project_ai import router as project_ai_router
from app.api.v1.projects import router as projects_router
from app.api.v1.renders import router as renders_router
from app.api.v1.storage import router as storage_router
from app.api.v1.subtitles import router as subtitles_router
from app.api.v1.system import router as system_router
from app.api.v1.visual import router as visual_router
from app.config import settings
from app.logging_setup import request_id_var
from app.logging_setup import setup as setup_logging

setup_logging(settings.log_level, settings.sentry_dsn, settings.app_env)

_DEV = settings.app_env == "development"

app = FastAPI(
    title=settings.app_name,
    version="0.1.0",
    description=("Story-aware short-form video creation API. All routes versioned under /api/v1."),
    docs_url="/docs" if _DEV else None,  # the API map is not for the public internet
    redoc_url="/redoc" if _DEV else None,
    openapi_url="/openapi.json" if _DEV else None,
)

# ---------------------------------------------------------------------------
# CORS — tighten in production
# ---------------------------------------------------------------------------
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"] if settings.app_env == "development" else [],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


# ---------------------------------------------------------------------------
# Request ID middleware
# ---------------------------------------------------------------------------
@app.middleware("http")
async def attach_request_id(request: Request, call_next) -> Response:
    request_id = errors.request_id_for(request)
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
    return response


errors.install(app)


# ---------------------------------------------------------------------------
# Routers
# ---------------------------------------------------------------------------
_V1 = settings.api_v1_prefix

app.include_router(health_router, prefix=_V1)
app.include_router(system_router, prefix=_V1)
app.include_router(auth_router, prefix=_V1)
app.include_router(projects_router, prefix=_V1)  # kept: the app lists earlier server projects
if settings.legacy_enabled:  # v1 server-side editing: heavy, unused by the app, off in production
    app.include_router(media_router, prefix=_V1)
    app.include_router(analysis_router, prefix=_V1)
    app.include_router(visual_router, prefix=_V1)
    app.include_router(manifest_router, prefix=_V1)
    app.include_router(renders_router, prefix=_V1)
    app.include_router(jobs_router, prefix=_V1)
app.include_router(clip_jobs_router, prefix=_V1)
app.include_router(project_ai_router, prefix=_V1)
app.include_router(line_priorities_router, prefix=_V1)
app.include_router(account_router, prefix=_V1)
app.include_router(images_router, prefix=_V1)
app.include_router(dubbing_router, prefix=_V1)
app.include_router(enhance_router, prefix=_V1)
app.include_router(feedback_router, prefix=_V1)
app.include_router(subtitles_router, prefix=_V1)

if settings.storage_backend == "local":
    app.include_router(storage_router, prefix=_V1)


# ---------------------------------------------------------------------------
# Root redirect
# ---------------------------------------------------------------------------
@app.get("/", include_in_schema=False)
async def root() -> dict[str, str]:
    return {
        "name": settings.app_name,
        "docs": "/docs",
        "health": f"{_V1}/health/live",
    }
