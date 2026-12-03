"""Liveness and readiness.

/health/live      the process answers (for the container restart policy)
/health/ready     database and queue reachable (for the load balancer); cached for 5 s so a
                  flood of probes cannot become load, and every call has short timeouts
/health/internal  what an on-call person needs: queue lengths, worker heartbeat age, free disk.
                  Needs the INTERNAL_HEALTH_TOKEN bearer token (404 when it is not set).
"""

from __future__ import annotations

import hmac
import shutil
import time
from typing import Annotated, Any

from fastapi import APIRouter, Header, HTTPException, Response, status
from redis import Redis
from sqlalchemy import text

from app.config import settings
from app.db.base import engine

router = APIRouter(tags=["health"])

_cache: dict[str, Any] = {"at": 0.0, "body": None, "ok": True}
_redis: Redis | None = None


def _client() -> Redis:
    global _redis
    if _redis is None:
        _redis = Redis.from_url(settings.redis_url, socket_connect_timeout=1, socket_timeout=1)
    return _redis


@router.get("/health/live")
def live() -> dict[str, str]:
    return {"status": "alive", "service": settings.app_name}


@router.get("/health/ready")
def ready(response: Response) -> dict[str, object]:
    now = time.monotonic()
    if _cache["body"] is not None and now - _cache["at"] < 5:
        if not _cache["ok"]:
            response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
        return _cache["body"]
    checks: dict[str, str] = {}
    try:
        with engine.connect() as connection:
            connection.execute(text("SELECT 1"))
        checks["database"] = "ok"
    except Exception:
        checks["database"] = "unavailable"
    try:
        _client().ping()
        checks["queue"] = "ok"
    except Exception:
        checks["queue"] = "unavailable"
    is_ready = all(value == "ok" for value in checks.values())
    body: dict[str, object] = {
        "status": "ready" if is_ready else "degraded",
        "service": settings.app_name,
        "checks": checks,
    }
    _cache.update(at=now, body=body, ok=is_ready)
    if not is_ready:
        response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
    return body


@router.get("/health/internal")
def internal(authorization: Annotated[str | None, Header()] = None) -> dict[str, Any]:
    if not settings.internal_health_token:
        raise HTTPException(404, "Not found")
    if not hmac.compare_digest(authorization or "", f"Bearer {settings.internal_health_token}"):
        raise HTTPException(401, "Bad token")
    out: dict[str, Any] = {}
    try:
        r = _client()
        out["queues"] = {q: int(r.llen(q)) for q in ("celery", "clips", "voice", "dub")}
        beat = r.get("sf:heartbeat")
        out["worker_heartbeat_age_s"] = (
            round(time.time() - float(beat), 1) if beat is not None else None
        )
    except Exception:
        out["queues"] = "unavailable"
    try:
        du = shutil.disk_usage(settings.local_storage_root)
        out["disk_free_gb"] = round(du.free / 1e9, 1)
        out["disk_free_percent"] = round(100 * du.free / du.total, 1)
    except OSError:
        out["disk_free_gb"] = None
    age = out.get("worker_heartbeat_age_s")
    out["problems"] = [
        p
        for p, bad in (
            ("workers silent for over 3 minutes", age is None or age > 180),
            ("disk almost full", (out.get("disk_free_percent") or 100) < 10),
            (
                "queue backlog",
                isinstance(out["queues"], dict) and sum(out["queues"].values()) > 200,
            ),
        )
        if bad
    ]
    return out
