"""Backend wiring for AI video sharpening (idempotent, exact matches)."""

from pathlib import Path

root = Path(__file__).resolve().parents[1]


def patch(rel: str, pairs: list[tuple[str, str]]) -> None:
    p = root / rel
    s = p.read_text(encoding="utf-8").replace("\r\n", "\n")
    for old, new in pairs:
        if new in s:
            continue
        if old not in s:
            raise SystemExit(f"{rel}: missing {old[:80]!r}")
        s = s.replace(old, new, 1)
    p.write_text(s, encoding="utf-8")
    print("ok", rel)


patch(
    "backend/pyproject.toml",
    [('  "PyJWT[crypto]>=2.8,<3",\n]', '  "PyJWT[crypto]>=2.8,<3",\n  "av>=14,<16",  # exact-timestamp joins of AI-sharpened video\n]')],
)

patch(
    "backend/app/config.py",
    [
        (
            "    max_active_dubs: int = 2\n    max_dubs_per_day: int = 20\n",
            "    max_active_dubs: int = 2\n    max_dubs_per_day: int = 20\n"
            "    # AI video sharpening (docs/ENHANCEMENT.md). \"gpu\" = the GPU service, \"demo\" = a labelled\n"
            "    # stand-in (classical scaling) for development, \"off\" = not offered.\n"
            "    enhance_provider: str = \"off\"\n"
            "    enhance_gpu_url: str = \"\"  # empty: the dubbing GPU service\n"
            "    enhance_gpu_token: str = \"\"  # empty: the dubbing GPU token\n"
            "    enhance_gpu_timeout_seconds: int = 900\n"
            "    enhance_piece_seconds: float = 6.0\n"
            "    max_enhance_seconds: int = 300  # per clip\n"
            "    max_enhance_minutes_per_day: int = 20  # per user\n"
            "    max_active_enhances: int = 2\n"
            "    enhance_result_hours: int = 24  # the phone downloads it; then it is deleted\n"
            "    stuck_enhance_minutes: int = 120\n",
        ),
    ],
)

patch(
    "backend/app/db/models.py",
    [
        (
            "class Feedback(Base):",
            '''class EnhanceJob(Base):
    """AI sharpening of one clip's picture (docs/ENHANCEMENT.md). The phone uploads the video
    track only (no sound), for the part of the clip the edit uses; the result replaces the
    clip's picture on the phone. Upload deleted after processing, result after a day."""

    __tablename__ = "enhance_jobs"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    owner_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    client_project_id: Mapped[str] = mapped_column(String(64), nullable=False)
    client_clip_id: Mapped[str] = mapped_column(String(64), nullable=False)
    # awaiting_upload | uploaded | queued | running | completed | failed | cancelled | expired
    status: Mapped[str] = mapped_column(String(20), default="awaiting_upload", nullable=False, index=True)
    stage: Mapped[str | None] = mapped_column(String(100))
    progress: Mapped[int] = mapped_column(Integer, default=0)
    message: Mapped[str | None] = mapped_column(String(500))
    error_code: Mapped[str | None] = mapped_column(String(100))
    declared_seconds: Mapped[float] = mapped_column(Float, nullable=False)
    upload_bytes: Mapped[int | None] = mapped_column(BigInteger)
    upload_key: Mapped[str | None] = mapped_column(String(500))
    result_key: Mapped[str | None] = mapped_column(String(500))
    result_bytes: Mapped[int | None] = mapped_column(BigInteger)
    out_w: Mapped[int] = mapped_column(Integer, nullable=False)
    out_h: Mapped[int] = mapped_column(Integer, nullable=False)
    strength: Mapped[str] = mapped_column(String(20), nullable=False)  # natural | strong
    frames: Mapped[int | None] = mapped_column(Integer)
    gpu_seconds: Mapped[float | None] = mapped_column(Float)
    provenance: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    # When the user agreed to send this picture for processing (required to create the job).
    consented_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=_now, onupdate=_now
    )
    completed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    expires_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, index=True
    )


class Feedback(Base):''',
        ),
    ],
)

patch(
    "backend/app/workers/celery_app.py",
    [
        (
            '        "app.workers.dub_tasks.run_dub": {"queue": "dub"},\n',
            '        "app.workers.dub_tasks.run_dub": {"queue": "dub"},\n'
            '        "app.workers.enhance_tasks.run_enhance": {"queue": "enhance"},\n',
        ),
    ],
)

patch(
    "backend/app/api/v1/system.py",
    [
        (
            "class AuthInfo(BaseModel):",
            '''class EnhanceInfo(BaseModel):
    """AI sharpening limits, so the app can say what is possible before uploading anything."""

    available: bool
    demo: bool
    max_seconds: int
    max_minutes_per_day: int


class AuthInfo(BaseModel):''',
        ),
        ("    providers: ProviderInfo\n    auth: AuthInfo\n", "    providers: ProviderInfo\n    auth: AuthInfo\n    enhance: EnhanceInfo | None = None\n"),
        (
            "        auth=AuthInfo(\n",
            "        enhance=EnhanceInfo(\n"
            "            available=settings.enhance_provider in (\"gpu\", \"demo\"),\n"
            "            demo=settings.enhance_provider == \"demo\",\n"
            "            max_seconds=settings.max_enhance_seconds,\n"
            "            max_minutes_per_day=settings.max_enhance_minutes_per_day,\n"
            "        ),\n"
            "        auth=AuthInfo(\n",
        ),
    ],
)

patch(
    "backend/app/api/ratelimit.py",
    [('    "feedback:create": (5, 3600),\n', '    "feedback:create": (5, 3600),\n    "enhance:create": (20, 3600),\n')],
)

patch(
    "backend/app/api/v1/storage.py",
    [
        (
            "from app.db.models import ClipJob, ClipJobStatus, MediaAsset, MediaStatus, VoiceProfile\n",
            "from app.db.models import (\n    ClipJob,\n    ClipJobStatus,\n    EnhanceJob,\n    MediaAsset,\n    MediaStatus,\n    VoiceProfile,\n)\n",
        ),
        (
            "    asset = db.query(MediaAsset).filter(MediaAsset.storage_key == key).first()\n",
            "    enhance_id = _owner_row_id(key, \"enhance\")\n"
            "    if enhance_id is not None:\n"
            "        job = db.get(EnhanceJob, enhance_id)\n"
            "        if job is None or job.upload_key != key or job.status != \"awaiting_upload\":\n"
            "            raise HTTPException(409, _USED)\n"
            "        return \"enhance\", job.id\n"
            "    asset = db.query(MediaAsset).filter(MediaAsset.storage_key == key).first()\n",
        ),
        (
            "    elif kind == \"voice\":\n",
            "    elif kind == \"enhance\":\n"
            "        claimed = db.execute(\n"
            "            update(EnhanceJob)\n"
            "            .where(EnhanceJob.id == row_id, EnhanceJob.status == \"awaiting_upload\")\n"
            "            .values(status=\"uploaded\", upload_bytes=total)\n"
            "        ).rowcount\n"
            "    elif kind == \"voice\":\n",
        ),
    ],
)

patch(
    "backend/app/main.py",
    [
        ("from app.api.v1.dubbing import router as dubbing_router\n", "from app.api.v1.dubbing import router as dubbing_router\nfrom app.api.v1.enhance import router as enhance_router\n"),
        ("app.include_router(dubbing_router, prefix=_V1)\n", "app.include_router(dubbing_router, prefix=_V1)\napp.include_router(enhance_router, prefix=_V1)\n"),
    ],
)

patch(
    "backend/app/api/v1/account.py",
    [
        (
            "from app.db.models import ClipJob, DubJob, Feedback, Project, ProjectAiJob, VoiceProfile\n",
            "from app.db.models import (\n    ClipJob,\n    DubJob,\n    EnhanceJob,\n    Feedback,\n    Project,\n    ProjectAiJob,\n    VoiceProfile,\n)\n",
        ),
        (
            "    storage.delete_prefix(f\"dubs/{user_id}\")  # dub tracks\n",
            "    storage.delete_prefix(f\"dubs/{user_id}\")  # dub tracks\n"
            "    storage.delete_prefix(f\"enhance/{user_id}\")  # AI-sharpened pictures\n",
        ),
        (
            "    db.query(Feedback).filter(Feedback.owner_id == user_id).delete()\n",
            "    db.query(Feedback).filter(Feedback.owner_id == user_id).delete()\n"
            "    db.query(EnhanceJob).filter(EnhanceJob.owner_id == user_id).delete()\n",
        ),
    ],
)

patch(
    "backend/app/workers/maintenance.py",
    [
        ("        DubJob,\n        ProjectAiJob,\n        VoiceProfile,\n    )\n", "        DubJob,\n        EnhanceJob,\n        ProjectAiJob,\n        VoiceProfile,\n    )\n"),
        (
            '    reaped = {"clip_jobs": 0, "project_ai_jobs": 0, "dub_jobs": 0, "voices": 0}\n',
            '    reaped = {"clip_jobs": 0, "project_ai_jobs": 0, "dub_jobs": 0, "voices": 0, "enhance_jobs": 0}\n',
        ),
        (
            "        cutoff = now - timedelta(minutes=settings.stuck_voice_minutes)\n",
            "        cutoff = now - timedelta(minutes=settings.stuck_enhance_minutes)\n"
            "        for e in db.query(EnhanceJob).filter(\n"
            "            EnhanceJob.status.in_((\"queued\", \"running\")), EnhanceJob.updated_at < cutoff\n"
            "        ):\n"
            "            e.status, e.error_code = \"failed\", \"ENHANCE_TIMEOUT\"\n"
            "            e.message = \"Sharpening took too long and was stopped. Try again.\"\n"
            "            reaped[\"enhance_jobs\"] += 1\n"
            "        cutoff = now - timedelta(minutes=settings.stuck_voice_minutes)\n",
        ),
        ("    from app.db.models import DubJob, Feedback, ProjectAiJob, VoiceProfile\n", "    from app.db.models import DubJob, EnhanceJob, Feedback, ProjectAiJob, VoiceProfile\n"),
        (
            '    out = {"project_ai_jobs": 0, "dub_jobs": 0, "voices": 0, "feedback": 0, "tmp_files": 0}\n',
            '    out = {"project_ai_jobs": 0, "dub_jobs": 0, "voices": 0, "feedback": 0, "enhance": 0, "tmp_files": 0}\n',
        ),
        (
            "        # Problem reports are kept 180 days.\n",
            "        # AI-sharpened pictures: the files go after a day (the phone has downloaded them), so\n"
            "        # do uploads nobody finished within an hour; the rows go at their expiry.\n"
            "        stale_upload = now - timedelta(hours=1)\n"
            "        for e in db.query(EnhanceJob).filter(\n"
            "            (EnhanceJob.expires_at <= now)\n"
            "            | ((EnhanceJob.status == \"awaiting_upload\") & (EnhanceJob.created_at < stale_upload))\n"
            "        ).limit(500):\n"
            "            storage.delete_prefix(f\"enhance/{e.owner_id}/{e.id}\")\n"
            "            db.delete(e)\n"
            "            out[\"enhance\"] += 1\n"
            "        # Problem reports are kept 180 days.\n",
        ),
    ],
)
