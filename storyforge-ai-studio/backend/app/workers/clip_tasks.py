"""Audio-only clip analysis (architecture v2).

run_clip_analysis: uploaded clip audio -> voice cleanup (clean + studio) -> transcription with
word timestamps -> silence on the cleaned audio -> result JSON. The uploaded audio is deleted
as soon as the job ends; the cleaned voice files and the result expire after the retention period.

purge_expired_clip_jobs: deletes expired files and results (runs every hour from Celery beat).
"""

from __future__ import annotations

import logging
from datetime import UTC, datetime
from typing import Any

from celery import Task
from sqlalchemy import update

from app.workers.celery_app import celery_app

logger = logging.getLogger(__name__)


def _advance(db, job_id: str, **values: Any) -> bool:
    """Update while the job is still active, so a cancel always wins."""
    from app.db.models import CLIP_JOB_ACTIVE, ClipJob

    values["updated_at"] = datetime.now(UTC)
    r = db.execute(
        update(ClipJob)
        .where(ClipJob.id == job_id, ClipJob.status.in_(CLIP_JOB_ACTIVE))
        .values(**values)
        .execution_options(synchronize_session=False)
    )
    db.commit()
    return bool(getattr(r, "rowcount", 0) == 1)


@celery_app.task(
    bind=True,
    name="app.workers.clip_tasks.run_clip_analysis",
    autoretry_for=(OSError,),
    retry_backoff=True,
    max_retries=2,
    acks_late=True,
)
def run_clip_analysis(self: Task, job_id: str) -> dict:
    from app.ai.base import ProviderError
    from app.ai.retry import backoff_delay
    from app.config import settings
    from app.db.base import SessionLocal
    from app.db.models import ClipJob, ClipJobStatus
    from app.media.pauses import PauseDetectionError, detect_pauses
    from app.media.probe import probe
    from app.services.clip_analysis import build_result
    from app.services.voice import VoiceError, clean_voice
    from app.storage.factory import get_storage
    from app.workers.tasks import _provenance, _transcribe

    db = SessionLocal()
    storage = get_storage()
    job = db.get(ClipJob, job_id)
    if job is None:
        db.close()
        return {"status": "not_found"}
    audio_key = job.audio_key
    owner_id = job.owner_id
    retrying = False

    def fail(code: str, message: str) -> dict:
        db.rollback()
        _advance(db, job_id, status=ClipJobStatus.failed, error_code=code, message=message)
        return {"status": "failed", "error_code": code}

    try:
        if not _advance(db, job_id, status=ClipJobStatus.running, stage="checking", progress=5):
            return {"status": "cancelled"}
        if not audio_key or not storage.exists(audio_key):
            return fail("UPLOAD_MISSING", "The audio never arrived. Analyse the clip again.")
        src = storage.get_path(audio_key)
        try:
            meta = probe(src)
            if not meta.has_audio:
                return fail("NO_AUDIO", "This clip has no sound to analyse.")
            duration = float(meta.duration_seconds or job.declared_duration_seconds)
        except Exception:
            duration = job.declared_duration_seconds
        if duration <= 0:
            return fail("NO_DURATION", "This clip has no audio to analyse.")
        if duration > settings.max_video_duration_seconds + 5:
            return fail("TOO_LONG", "Clips can be up to 15 minutes long.")

        prefix = f"clips/{job.owner_id}/{job.id}"
        if not _advance(db, job_id, stage="cleaning_voice", progress=15):
            return {"status": "cancelled"}
        try:
            voice = clean_voice(src, storage.get_path(f"{prefix}/voice"))
        except VoiceError as exc:
            return fail("VOICE_FAILED", str(exc))
        clean_key, studio_key = f"{prefix}/voice/clean.m4a", f"{prefix}/voice/studio.m4a"

        if not _advance(
            db,
            job_id,
            stage="transcribing",
            progress=35,
            clean_key=clean_key,
            studio_key=studio_key,
        ):
            return {"status": "cancelled"}
        # Whisper reads the cleaned voice: less noise, fewer invented words in silence.
        transcript = _transcribe(voice.clean, settings, duration, job.language)

        if not _advance(db, job_id, stage="finding_pauses", progress=85):
            return {"status": "cancelled"}
        # Silence is measured on the original audio, relative to its own level: loudness
        # normalisation lifts the noise floor of the cleaned file.
        level = voice.measured_lufs if voice.measured_lufs is not None else -24.0
        # Room noise sits roughly 8-15 dB under the voice of a sit-down recording.
        noise_db = max(-50.0, min(-30.0, level - 8.0))
        try:
            silences = [
                (p.start, p.end)
                for p in detect_pauses(src, duration, noise_db=noise_db, min_silence=0.3)
            ]
        except PauseDetectionError as exc:
            return fail("PAUSES_FAILED", str(exc))

        provenance = _provenance(settings, transcript)
        provenance["voice"] = {
            "denoiser": "ffmpeg-afftdn",
            "target_lufs": -14.0,
            "measured_lufs": voice.measured_lufs,
        }
        result = build_result(
            duration=duration,
            transcript_segments=[dict(s) for s in transcript.segments],
            language=transcript.language,
            language_probability=transcript.language_probability,
            silences=silences,
            provenance=provenance,
        )
        if not _advance(
            db,
            job_id,
            status=ClipJobStatus.completed,
            stage="completed",
            progress=100,
            message="Demo transcript" if provenance.get("is_demo") else "Ready",
            result=result,
            completed_at=datetime.now(UTC),
        ):
            return {"status": "cancelled"}
        return {"status": "completed", "segments": len(result["segments"])}
    except ProviderError as exc:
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
        return fail(exc.code, exc.message)
    except Exception:
        logger.exception("clip job %s failed", job_id)
        fail("ANALYSIS_ERROR", "Analysis failed. Try again.")
        raise
    finally:
        # Privacy: the uploaded audio is never kept, whatever happened.
        if audio_key and not retrying:
            try:
                storage.delete_object(audio_key)
            except Exception:
                logger.warning("could not delete uploaded audio for clip job %s", job_id)
        if db.get(ClipJob, job_id) is None:  # the clip was deleted while we worked: leave nothing
            storage.delete_prefix(f"clips/{owner_id}/{job_id}")
        db.close()


@celery_app.task(name="app.workers.clip_tasks.purge_expired_clip_jobs")
def purge_expired_clip_jobs() -> dict:
    from app.db.base import SessionLocal
    from app.db.models import ClipJob, ClipJobStatus
    from app.storage.factory import get_storage

    db = SessionLocal()
    storage = get_storage()
    purged = 0
    try:
        now = datetime.now(UTC)
        expired = (
            db.query(ClipJob)
            .filter(ClipJob.expires_at <= now, ClipJob.status != ClipJobStatus.expired)
            .limit(500)
            .all()
        )
        for job in expired:
            storage.delete_prefix(f"clips/{job.owner_id}/{job.id}")
            job.status, job.result = ClipJobStatus.expired, None
            job.audio_key = job.clean_key = job.studio_key = None
            purged += 1
        db.commit()
    finally:
        db.close()
    if purged:
        logger.info("purged %d expired clip jobs", purged)
    return {"purged": purged}


@celery_app.task(
    bind=True,
    name="app.workers.clip_tasks.run_project_ai",
    autoretry_for=(OSError,),
    retry_backoff=True,
    max_retries=2,
    acks_late=True,
)
def run_project_ai(self: Task, job_id: str) -> dict:
    """Retakes, off-topic runs, hook, captions, image moments and music mood for a project."""
    from app.ai.base import ProviderError
    from app.ai.edit_brain import Line, get_edit_brain, to_suggestions, validate
    from app.config import settings
    from app.db.base import SessionLocal
    from app.db.models import ClipJob, ProjectAiJob

    db = SessionLocal()
    try:
        job = db.get(ProjectAiJob, job_id)
        if job is None or job.status not in ("queued", "running"):
            return {"status": "skipped"}
        job.status, job.stage, job.progress = "running", "reading", 10
        db.commit()

        lines: list[Line] = []
        for jid in job.clip_job_ids:
            clip = db.get(ClipJob, jid)
            if clip is None:
                continue
            for seg in (clip.result or {}).get("segments", []):
                text = " ".join(str(seg.get("text", "")).split())
                if text:
                    lines.append(
                        Line(len(lines) + 1, clip.client_clip_id, seg["start"], seg["end"], text)
                    )
        if not lines:
            job.status, job.stage, job.progress = "completed", "completed", 100
            job.message, job.completed_at = "No speech to edit", datetime.now(UTC)
            job.result = {"version": 1, "cuts": [], "captions": [], "hook": None, "images": [],
                          "music_mood": "calm", "dropped": 0}  # fmt: skip
            db.commit()
            return {"status": "completed", "lines": 0}

        brain = get_edit_brain(settings)
        job.stage, job.progress = "thinking", 30
        db.commit()
        started = datetime.now(UTC)
        raw = brain.analyse(lines)
        result = to_suggestions(validate(raw, lines), lines)
        db.refresh(job)
        if job.status != "running":
            return {"status": "cancelled"}
        job.status, job.stage, job.progress = "completed", "completed", 100
        job.message = "Demo suggestions" if brain.info.is_demo else "Ready"
        job.result = result
        job.provenance = {
            **brain.info.as_dict(),
            "lines": len(lines),
            "seconds": round((datetime.now(UTC) - started).total_seconds(), 1),
        }
        job.completed_at = datetime.now(UTC)
        db.commit()
        return {"status": "completed", "lines": len(lines)}
    except ProviderError as exc:
        db.rollback()
        job = db.get(ProjectAiJob, job_id)
        if job is not None:
            job.status, job.error_code, job.message = "failed", exc.code, exc.message
            db.commit()
        return {"status": "failed", "error_code": exc.code}
    except Exception:
        logger.exception("project ai job %s failed", job_id)
        db.rollback()
        job = db.get(ProjectAiJob, job_id)
        if job is not None:
            job.status, job.error_code, job.message = (
                "failed",
                "ANALYSIS_ERROR",
                "AI editing failed. Try again.",
            )
            db.commit()
        raise
    finally:
        db.close()


@celery_app.task(
    bind=True,
    name="app.workers.clip_tasks.run_line_priorities",
    autoretry_for=(OSError,),
    retry_backoff=True,
    max_retries=2,
    acks_late=True,
)
def run_line_priorities(self: Task, job_id: str) -> dict:
    """Rank every transcript line of a project (0 = cut first, 1 = keep) for the Structure trim."""
    import time

    from app.ai.base import ProviderError
    from app.ai.edit_brain import Line, get_edit_brain, validate_priorities
    from app.config import settings
    from app.db.base import SessionLocal
    from app.db.models import ClipJob, ClipJobStatus, LinePriorityJob

    db = SessionLocal()
    t0 = time.monotonic()
    try:
        job = db.get(LinePriorityJob, job_id)
        if job is None or job.status not in ("queued", "running"):
            return {"status": "skipped"}
        job.status, job.stage, job.progress = "running", "reading", 10
        db.commit()

        # Only the owner's own finished analyses, in the order the phone sent them.
        lines: list[Line] = []
        for jid in job.clip_job_ids:
            clip = db.get(ClipJob, jid)
            if (
                clip is None
                or clip.owner_id != job.owner_id
                or clip.status != ClipJobStatus.completed
            ):
                continue
            for seg in (clip.result or {}).get("segments", []):
                text = " ".join(str(seg.get("text", "")).split())
                if text:
                    lines.append(
                        Line(len(lines) + 1, clip.client_clip_id, seg["start"], seg["end"], text)
                    )
        if not lines:
            job.status, job.stage, job.progress = "completed", "completed", 100
            job.message, job.completed_at = "No speech to rank", datetime.now(UTC)
            job.result = {"version": 1, "priorities": {}}
            db.commit()
            return {"status": "completed", "lines": 0}

        brain = get_edit_brain(settings)
        job.stage, job.progress = "thinking", 30
        db.commit()
        started = datetime.now(UTC)
        ranked = validate_priorities(brain.rank_lines(lines), lines, brain.info.name)
        db.refresh(job)
        if job.status != "running":
            return {"status": "cancelled"}
        job.status, job.stage, job.progress = "completed", "completed", 100
        job.message = "Demo ranks" if brain.info.is_demo else "Ready"
        job.result = {
            "version": 1,
            "priorities": {str(i): p for i, p in ranked["priorities"].items()},
        }
        job.provenance = {
            **brain.info.as_dict(),
            "lines": len(lines),
            "defaulted": ranked["defaulted"],
            "dropped": ranked["dropped"],
            "seconds": round((datetime.now(UTC) - started).total_seconds(), 1),
        }
        job.completed_at = datetime.now(UTC)
        db.commit()
        return {"status": "completed", "lines": len(lines)}
    except ProviderError as exc:
        db.rollback()
        job = db.get(LinePriorityJob, job_id)
        if job is not None:
            job.status, job.error_code, job.message = "failed", exc.code, exc.message
            db.commit()
        return {"status": "failed", "error_code": exc.code}
    except Exception:
        logger.exception("line priorities job %s failed", job_id)
        db.rollback()
        job = db.get(LinePriorityJob, job_id)
        if job is not None:
            job.status, job.error_code, job.message = (
                "failed",
                "ANALYSIS_ERROR",
                "Ranking the lines failed. Try again.",
            )
            db.commit()
        raise
    finally:
        logger.info(
            "line_priorities.metric event=finished job=%s seconds=%.1f",
            job_id,
            time.monotonic() - t0,
        )
        db.close()
