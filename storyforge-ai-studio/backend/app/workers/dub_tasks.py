"""Dubbing (docs/DUBBING.md).

verify_voice: the uploaded consent recording -> transcribed and checked against the consent
sentence -> prepared voice sample. The raw upload is deleted whatever happens, except while the
task is waiting to retry a temporary provider failure (then the user need not record again).

run_dub: the project's clip transcripts -> timing-aware translation -> each sentence spoken in the
user's voice by the GPU service -> one clip-length track per clip in `dubs/<owner>/<job>/`.
Temporary provider failures retry with backoff; a job left "running" by a dead worker is taken
over; the reaper (app.workers.maintenance) fails anything stuck longer than any real run.
"""

from __future__ import annotations

import logging
from datetime import UTC, datetime, timedelta
from typing import Any

from celery import Task

from app.workers.celery_app import celery_app

logger = logging.getLogger(__name__)

STALE_RUNNING = timedelta(minutes=10)  # a running dub updates its row at least this often


def _aware(t: datetime | None) -> datetime:
    t = t or datetime.now(UTC)
    return t if t.tzinfo else t.replace(tzinfo=UTC)


@celery_app.task(
    bind=True, name="app.workers.dub_tasks.verify_voice", acks_late=True, max_retries=2
)
def verify_voice(self: Task, voice_id: str) -> dict:
    from app.ai.base import ProviderError
    from app.ai.retry import backoff_delay
    from app.config import settings
    from app.db.base import SessionLocal
    from app.db.models import VoiceProfile
    from app.services.voices import CONSENT_THRESHOLD, SampleError, consent_score, prepare_sample
    from app.storage.factory import get_storage
    from app.workers.tasks import _transcribe

    db = SessionLocal()
    storage = get_storage()
    voice = db.get(VoiceProfile, voice_id)
    if voice is None or voice.status != "verifying":
        db.close()
        return {"status": "skipped"}
    upload_key, owner_id = voice.upload_key, voice.owner_id
    retrying = False

    def fail(code: str, message: str) -> dict:
        voice.status, voice.error_code, voice.message = "failed", code, message
        db.commit()
        return {"status": "failed", "error_code": code}

    try:
        if not upload_key or not storage.exists(upload_key):
            return fail("UPLOAD_MISSING", "The recording never arrived. Record it again.")
        sample_key = f"voices/{voice.owner_id}/{voice.id}/sample.wav"
        try:
            seconds = prepare_sample(storage.get_path(upload_key), storage.get_path(sample_key))
        except SampleError as exc:
            return fail("SAMPLE_UNUSABLE", str(exc))
        try:
            heard = _transcribe(storage.get_path(sample_key), settings, seconds, voice.language)
        except ProviderError as exc:
            if exc.retryable and self.request.retries < self.max_retries:
                retrying = True
                raise self.retry(
                    exc=exc, countdown=backoff_delay(self.request.retries, base=20.0, cap=300.0)
                ) from exc
            return fail(exc.code, exc.message)
        text = " ".join(str(s.get("text", "")) for s in heard.segments)
        score = consent_score(text, voice.language)
        voice.heard_text, voice.consent_score = text[:2000], score
        if score < CONSENT_THRESHOLD:
            storage.delete_prefix(f"voices/{voice.owner_id}/{voice.id}")
            return fail(
                "CONSENT_NOT_HEARD",
                "We could not hear the consent sentence clearly. "
                "Read it aloud again, in a quiet place.",
            )
        voice.sample_key, voice.sample_seconds = sample_key, seconds
        voice.status, voice.message, voice.consented_at = "ready", "Ready", datetime.now(UTC)
        db.commit()
        return {"status": "ready", "score": score}
    except Exception as exc:
        if retrying:
            raise
        logger.exception("voice %s verification failed", voice_id)
        db.rollback()
        fail("VOICE_FAILED", "Your voice could not be prepared. Try again.")
        raise exc
    finally:
        if upload_key and not retrying:
            try:
                storage.delete_object(upload_key)
            except Exception:
                logger.warning("could not delete the voice upload of %s", voice_id)
        if db.get(VoiceProfile, voice_id) is None:  # deleted meanwhile: leave nothing behind
            storage.delete_prefix(f"voices/{owner_id}/{voice_id}")
        db.close()


def _set(db, job, **values: Any) -> bool:
    """Update the job unless it was cancelled meanwhile."""
    db.refresh(job)
    if job.status not in ("queued", "running"):
        return False
    for k, v in values.items():
        setattr(job, k, v)
    db.commit()
    return True


@celery_app.task(
    bind=True,
    name="app.workers.dub_tasks.run_dub",
    retry_backoff=True,
    max_retries=2,
    acks_late=True,
)
def run_dub(self: Task, job_id: str) -> dict:
    from app.ai.base import ProviderError
    from app.ai.dub import Line, char_rate, get_dub_voice, get_translator
    from app.ai.retry import backoff_delay
    from app.config import settings
    from app.db.base import SessionLocal
    from app.db.models import ClipJob, DubJob, VoiceProfile
    from app.services.dubbing import (
        DubMixError,
        Sentence,
        fit,
        mix,
        natural_limit,
        sentences,
        slots,
    )
    from app.storage.factory import get_storage

    db = SessionLocal()
    storage = get_storage()
    job = db.get(DubJob, job_id)
    stale = (
        job is not None
        and job.status == "running"
        and datetime.now(UTC) - _aware(job.updated_at) > STALE_RUNNING
    )
    if job is None or (job.status != "queued" and not stale):
        db.close()
        return {"status": "skipped"}
    owner_id = job.owner_id
    prefix = f"dubs/{owner_id}/{job_id}"
    retrying = False

    def fail(code: str, message: str) -> dict:
        db.rollback()
        db.refresh(job)
        if job.status in ("queued", "running"):
            job.status, job.error_code, job.message = "failed", code, message
            db.commit()
        return {"status": "failed", "error_code": code}

    started = datetime.now(UTC)
    try:
        if not _set(db, job, status="running", stage="reading", progress=3):
            return {"status": "cancelled"}
        voice = db.get(VoiceProfile, job.voice_id) if job.voice_id else None
        if (
            voice is None
            or voice.status != "ready"
            or not voice.sample_key
            or not storage.exists(voice.sample_key)
        ):
            return fail("VOICE_MISSING", "Your AI voice is not ready. Create it again.")
        reference = storage.get_path(voice.sample_key)

        clips: list[tuple[ClipJob, float]] = []
        all_sentences: list[Sentence] = []
        source = None
        for jid in job.clip_job_ids:
            clip = db.get(ClipJob, jid)
            if clip is None or clip.owner_id != job.owner_id or not clip.result:
                return fail("ANALYSIS_MISSING", "Analyse every clip before dubbing.")
            duration = float(clip.result.get("duration_s") or clip.declared_duration_seconds)
            clips.append((clip, duration))
            all_sentences += sentences(clip.client_clip_id, clip.result, len(all_sentences))
            source = source or clip.result.get("language")
        if not all_sentences:
            return fail("NO_SPEECH", "There is no speech to dub in this video.")

        by_clip: dict[str, list] = {}
        for s in all_sentences:
            by_clip.setdefault(s.clip_id, []).append(s)
        room = {}
        for clip, duration in clips:
            room.update(slots(by_clip.get(clip.client_clip_id, []), duration))

        if not _set(db, job, stage="translating", progress=8):
            return {"status": "cancelled"}
        translator = get_translator(settings)
        target = job.target_language
        source_code = (source or "").split("-")[0].lower()
        if source_code == target:
            translated = {s.index: s.text for s in all_sentences}  # same language: re-voice only
        else:
            lines = [Line(s.index, s.text, room[s.index][1]) for s in all_sentences]
            translated = translator.translate(lines, source_code, target)

        voice_model = get_dub_voice(settings)
        out_clips: dict[str, Any] = {}
        done, total = 0, len(all_sentences)
        sped_up = 0
        for clip, duration in clips:
            placed, segs = [], []
            for s in by_clip.get(clip.client_clip_id, []):
                text = translated.get(s.index)
                if not text:
                    continue  # the translator skipped it: keep that moment silent
                # Touch the row every line: it is the heartbeat the reaper and takeover rely on.
                if not _set(
                    db,
                    job,
                    stage="speaking",
                    progress=10 + int(85 * done / total),
                    message=f"Speaking sentence {done + 1} of {total}",
                ):
                    return {"status": "cancelled"}
                wav = voice_model.speak(text, target, reference)
                start, available = room[s.index]
                samples, tempo = fit(wav, available, natural_limit(text, char_rate(target)))
                sped_up += tempo > 1.01
                placed.append((start, samples))
                segs.append(
                    {
                        "start": round(start, 3),
                        "end": round(start + len(samples) / 24000, 3),
                        "source": s.text,
                        "text": text,
                    }
                )
                done += 1
            key = f"{prefix}/{clip.id}.m4a"
            mix(placed, duration, storage.get_path(key))
            out_clips[clip.client_clip_id] = {
                "clip_job_id": clip.id,
                "audio_key": key,
                "segments": segs,
            }

        db.refresh(job)
        if job.status != "running":
            return {"status": "cancelled"}
        demo = translator.info.is_demo or voice_model.info.is_demo
        job.status, job.stage, job.progress = "completed", "completed", 100
        job.message = "Demo dub" if demo else "Ready"
        job.result = {"version": 1, "target_language": target, "clips": out_clips}
        job.provenance = {
            "translator": translator.info.as_dict(),
            "voice": voice_model.info.as_dict(),
            "sentences": total,
            "sped_up": sped_up,
            "seconds": round((datetime.now(UTC) - started).total_seconds(), 1),
            "is_demo": demo,
        }
        job.completed_at = datetime.now(UTC)
        db.commit()
        return {"status": "completed", "sentences": total}
    except ProviderError as exc:
        logger.warning("dub job %s: %s (%s)", job_id, exc, exc.code)
        if exc.retryable and self.request.retries < self.max_retries:
            retrying = True
            db.rollback()
            db.refresh(job)
            if job.status in ("queued", "running"):
                job.status, job.stage = "queued", "retrying"
                job.message = "The voice service is busy. Trying again."
                db.commit()
            raise self.retry(
                exc=exc, countdown=backoff_delay(self.request.retries, base=30.0, cap=600.0)
            ) from exc
        return fail(exc.code, exc.message)
    except DubMixError as exc:
        return fail("DUB_FAILED", str(exc))
    except Exception as exc:
        if retrying:
            raise
        logger.exception("dub job %s failed", job_id)
        fail("DUB_FAILED", "Dubbing failed. Try again.")
        raise exc
    finally:
        if db.get(DubJob, job_id) is None:  # deleted (account deletion) while running
            storage.delete_prefix(prefix)
        db.close()
