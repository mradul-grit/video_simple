"""AI sharpening of one clip's picture (docs/ENHANCEMENT.md).

upload (video track only) -> checked -> cut on key frames into ~6 s pieces -> each piece sharpened
by the GPU service (retried on its own when the service is busy or starting) -> pieces joined
with every frame at its original moment -> frame count and timestamps verified against the
upload -> stored for the phone to download. The upload is deleted when the job ends, whatever
happens; the result a day later. Cancelling stops between pieces.
"""

from __future__ import annotations

import logging
import shutil
import tempfile
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

from celery import Task

from app.workers.celery_app import celery_app

logger = logging.getLogger(__name__)

STALE_RUNNING = timedelta(minutes=15)  # a running job updates its row at least every piece


def _aware(t: datetime | None) -> datetime:
    t = t or datetime.now(UTC)
    return t if t.tzinfo else t.replace(tzinfo=UTC)


def _set(db, job, **values: Any) -> bool:
    """Update the job unless it was cancelled or deleted meanwhile."""
    try:
        db.refresh(job)
    except Exception:
        return False
    if job.status not in ("queued", "running"):
        return False
    for k, v in values.items():
        setattr(job, k, v)
    db.commit()
    return True


@celery_app.task(
    bind=True, name="app.workers.enhance_tasks.run_enhance", max_retries=2, acks_late=True
)
def run_enhance(self: Task, job_id: str) -> dict:
    from app.ai.base import ProviderError
    from app.ai.enhance import get_enhancer
    from app.ai.retry import backoff_delay
    from app.config import settings
    from app.db.base import SessionLocal
    from app.db.models import EnhanceJob
    from app.services import enhance_video as ev
    from app.storage.factory import get_storage

    db = SessionLocal()
    storage = get_storage()
    job = db.get(EnhanceJob, job_id)
    stale = (
        job is not None
        and job.status == "running"
        and datetime.now(UTC) - _aware(job.updated_at) > STALE_RUNNING
    )
    if job is None or (job.status != "queued" and not stale):
        db.close()
        return {"status": "skipped"}
    owner_id, upload_key = job.owner_id, job.upload_key
    prefix = f"enhance/{owner_id}/{job_id}"
    work = Path(tempfile.mkdtemp(prefix="enh_"))
    retrying = False

    def fail(code: str, message: str) -> dict:
        db.rollback()
        try:
            db.refresh(job)
        except Exception:
            return {"status": "deleted"}
        if job.status in ("queued", "running"):
            job.status, job.error_code, job.message = "failed", code, message
            db.commit()
        return {"status": "failed", "error_code": code}

    started = datetime.now(UTC)
    try:
        if not _set(
            db, job, status="running", stage="checking", progress=2, message="Checking the video"
        ):
            return {"status": "cancelled"}
        if not upload_key or not storage.exists(upload_key):
            return fail("UPLOAD_MISSING", "The video never arrived. Try again.")
        src = storage.get_path(upload_key)
        try:
            facts = ev.probe(src)
            ev.check(
                facts,
                declared_seconds=job.declared_seconds,
                max_seconds=settings.max_enhance_seconds,
            )
            pieces = ev.split(src, work / "in", settings.enhance_piece_seconds)
        except ev.EnhanceInputError as exc:
            return fail("INPUT_UNSUPPORTED", str(exc))
        enhancer = get_enhancer(settings)
        out_dir = work / "out"
        out_dir.mkdir()
        done: list[Path] = []
        gpu_seconds = 0.0
        for i, piece in enumerate(pieces):
            if not _set(
                db,
                job,
                stage="sharpening",
                progress=5 + int(85 * i / len(pieces)),
                message=f"Sharpening part {i + 1} of {len(pieces)}",
            ):
                return {"status": "cancelled"}
            dst = out_dir / piece.name
            gpu_seconds += enhancer.enhance(
                piece,
                dst,
                out_w=job.out_w,
                out_h=job.out_h,
                rotation=facts.rotation,
                strength=job.strength,
            )
            done.append(dst)
        if not _set(db, job, stage="joining", progress=92, message="Putting it together"):
            return {"status": "cancelled"}
        result = work / "result.mp4"
        # Anchor on the sharpened pieces themselves: their first frame lands exactly at 0.
        frames = ev.join(done, result, shift_s=ev.first_pts(done[0]))
        # The same frames at the same moments as the upload, or the sound would drift.
        src_times = ev.frame_times(src)
        want = [round(t - src_times[0], 3) for t in src_times]
        got = [round(t, 3) for t in ev.frame_times(result)]
        if len(got) != len(want) or any(
            abs(a - b) > 0.002 for a, b in zip(got, want, strict=False)
        ):
            logger.error("enhance %s: %d frames vs %d in the upload", job_id, len(got), len(want))
            return fail(
                "ENHANCE_FAILED", "The sharpened video did not line up with the clip. Try again."
            )
        key = f"{prefix}/result.mp4"
        size = result.stat().st_size
        storage.put_file(key, result)  # moves the file
        db.refresh(job)
        if job.status != "running":
            storage.delete_prefix(prefix)
            return {"status": "cancelled"}
        job.status, job.stage, job.progress = "completed", "completed", 100
        job.message = "Demo (not AI)" if enhancer.info.is_demo else "Ready"
        job.result_key, job.result_bytes, job.frames = key, size, frames
        job.gpu_seconds = round(gpu_seconds, 1)
        job.provenance = {
            "enhancer": enhancer.info.as_dict(),
            "pieces": len(pieces),
            "input": {
                "w": facts.width,
                "h": facts.height,
                "rotation": facts.rotation,
                "seconds": facts.seconds,
            },
            "seconds": round((datetime.now(UTC) - started).total_seconds(), 1),
            "is_demo": enhancer.info.is_demo,
        }
        job.completed_at = datetime.now(UTC)
        job.expires_at = datetime.now(UTC) + timedelta(hours=settings.enhance_result_hours)
        db.commit()
        logger.info(
            "enhance %s: %d frames, %d pieces, %.0fs GPU, %.0fs total",
            job_id, frames, len(pieces), gpu_seconds, job.provenance["seconds"],
        )  # fmt: skip
        return {"status": "completed", "frames": frames}
    except ev.EnhanceInputError as exc:
        return fail("INPUT_UNSUPPORTED", str(exc))
    except ProviderError as exc:
        logger.warning("enhance job %s: %s (%s)", job_id, exc, exc.code)
        if exc.retryable and self.request.retries < self.max_retries:
            retrying = True
            db.rollback()
            db.refresh(job)
            if job.status in ("queued", "running"):
                job.status, job.stage = "queued", "retrying"
                job.message = "The sharpening service is busy. Trying again."
                db.commit()
            raise self.retry(
                exc=exc, countdown=backoff_delay(self.request.retries, base=30.0, cap=600.0)
            ) from exc
        return fail(exc.code, exc.message)
    except Exception as exc:
        if retrying:
            raise
        logger.exception("enhance job %s failed", job_id)
        fail("ENHANCE_FAILED", "Sharpening failed. Try again.")
        raise exc
    finally:
        shutil.rmtree(work, ignore_errors=True)
        if not retrying and upload_key:
            try:
                storage.delete_object(
                    upload_key
                )  # the picture is not kept a moment longer than needed
            except Exception:
                logger.warning("could not delete the enhance upload of %s", job_id)
        if db.get(EnhanceJob, job_id) is None:  # deleted while running: leave nothing behind
            storage.delete_prefix(prefix)
        db.close()
