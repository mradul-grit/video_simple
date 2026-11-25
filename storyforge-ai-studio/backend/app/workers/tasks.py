"""Celery tasks for StoryForge AI Studio.

Each task is idempotent and reports progress via Job DB row updates.
Workers never shell-interpolate user data into subprocess calls.
"""

from __future__ import annotations

import logging
from datetime import UTC, datetime
from pathlib import Path

from celery import Task

from app.workers.celery_app import celery_app

logger = logging.getLogger(__name__)


def _get_db_and_job(job_id: str):
    """Helper — returns (db session, job row)."""
    from app.db.base import SessionLocal
    from app.repositories.project_repo import get_job

    db = SessionLocal()
    job = get_job(db, job_id)
    return db, job


def _update_job(db, job, **kwargs):
    from app.repositories.project_repo import update_job

    return update_job(db, job, **kwargs)


# ---------------------------------------------------------------------------
# Analysis task (transcription + story analysis)
# ---------------------------------------------------------------------------


@celery_app.task(
    bind=True,
    name="app.workers.tasks.run_analysis",
    autoretry_for=(OSError,),
    retry_backoff=True,
    max_retries=3,
    acks_late=True,
)
def run_analysis(self: Task, job_id: str, project_id: str, media_asset_id: str) -> dict:
    """Transcribe, analyse and detect pauses, then store everything atomically.

    Results and the `completed` status are written in one transaction, and only while
    the job is still active: a job cancelled at any point leaves no partial results and
    is never flipped back to `completed`.
    """
    from app.ai.base import ProviderError
    from app.config import settings
    from app.db.models import JobStatus, JobType, Project
    from app.domain.timeline import bound_items
    from app.repositories.analysis_repo import (
        MEASURED_CUT_TYPES,
        save_cut_proposals,
        save_story_beats,
        save_transcript_segments,
    )
    from app.repositories.project_repo import create_job, get_media_asset
    from app.services.job_state import advance
    from app.storage.factory import get_storage

    db, job = _get_db_and_job(job_id)
    if job is None:
        logger.error("run_analysis: job %s not found", job_id)
        return {"status": "not_found"}

    def step(**values: object) -> bool:
        ok = advance(db, job_id, **values)
        db.commit()
        return ok

    try:
        if not step(status=JobStatus.running, stage="preparing", progress=5):
            return {"status": "cancelled", "job_id": job_id}

        asset = get_media_asset(db, media_asset_id)
        if asset is None or asset.storage_key is None:
            raise ValueError(f"Media asset {media_asset_id} not found or has no storage key")
        duration = asset.duration_seconds
        media_path = get_storage().get_path(asset.storage_key)
        project = db.get(Project, project_id)
        pref = (project.language_preference if project else None) or "auto"
        language = None if pref in ("auto", "") else pref

        if not step(stage="transcribing", progress=20):
            return {"status": "cancelled", "job_id": job_id}
        transcript = _transcribe(media_path, settings, duration, language)
        segments = bound_items([dict(s) for s in transcript.segments], duration)
        for i, seg in enumerate(segments):
            seg["sequence"], seg["media_asset_id"] = i, media_asset_id

        provenance = _provenance(settings, transcript)

        pause_cuts: list[dict] = []
        if asset.has_audio and duration:
            from app.media.pauses import detect_pauses, pause_cut_proposals

            if not step(stage="detecting_pauses", progress=75):
                return {"status": "cancelled", "job_id": job_id}
            pause_cuts = pause_cut_proposals(detect_pauses(media_path, duration), duration)

        # --- one transaction: results + completion, only if still active ---
        saved = save_transcript_segments(db, project_id, segments)
        seg_ids = {s.sequence: s.id for s in saved}

        def cite(item: dict) -> list[str]:
            return [seg_ids[i] for i in item.get("segment_sequences", []) if i in seg_ids]

        # Measured cuts only: pauses from the audio, fillers from word timestamps.
        from app.ai.fillers import filler_cut_proposals

        cuts = [{**c, "media_asset_id": media_asset_id} for c in pause_cuts]
        for c in bound_items(filler_cut_proposals(segments), duration):
            cuts.append({**c, "media_asset_id": media_asset_id, "transcript_segment_ids": cite(c)})
        save_cut_proposals(db, project_id, cuts, only_types=MEASURED_CUT_TYPES)

        if not advance(
            db,
            job_id,
            status=JobStatus.completed,
            stage="completed",
            progress=100,
            message="Transcript ready (demo data)" if provenance["is_demo"] else "Transcript ready",
            result=provenance,
            completed_at=datetime.now(UTC),
        ):
            db.rollback()  # cancelled while we worked: keep the previous results untouched
            return {"status": "cancelled", "job_id": job_id}
        # The transcript is saved now. Story analysis runs as its own job, so its failure can
        # never undo this work, and it can be retried on its own.
        story_job = None
        if any(s.get("is_speech") and str(s.get("text", "")).strip() for s in segments):
            story_job = create_job(
                db,
                project_id=project_id,
                job_type=JobType.story_analyse.value,
                media_asset_id=media_asset_id,
            )
            story_job.status, story_job.celery_task_id = JobStatus.queued, story_job.id
        else:
            save_story_beats(db, project_id, [])  # no speech: no story to show
        db.commit()
        if story_job is not None:
            run_story_analysis.apply_async(args=[story_job.id, project_id], task_id=story_job.id)
    except ProviderError as exc:
        # A real provider could not run. Say so; never substitute demo output.
        logger.warning("analysis job %s: %s (%s)", job_id, exc, exc.code)
        db.rollback()
        advance(db, job_id, status=JobStatus.failed, message=exc.message, error_code=exc.code)
        db.commit()
        return {"status": "failed", "job_id": job_id, "error_code": exc.code}
    except Exception:
        logger.exception("run_analysis failed for job %s", job_id)
        db.rollback()
        try:
            from app.db.models import JobStatus as JS

            advance(
                db,
                job_id,
                status=JS.failed,
                message="Analysis failed. Please retry.",
                error_code="ANALYSIS_ERROR",
            )
            db.commit()
        except Exception:
            logger.exception("could not mark job %s failed", job_id)
        raise
    finally:
        db.close()

    return {"status": "completed", "job_id": job_id}


# ---------------------------------------------------------------------------
# Visual search task
# ---------------------------------------------------------------------------


@celery_app.task(
    bind=True,
    name="app.workers.tasks.run_visual_search",
    autoretry_for=(OSError,),
    retry_backoff=True,
    max_retries=2,
    acks_late=True,
)
def run_visual_search(self: Task, job_id: str, project_id: str, beat_ids: list[str]) -> dict:
    from app.config import settings
    from app.db.models import JobStatus
    from app.repositories.analysis_repo import get_story_beat, save_visual_suggestions

    db, job = _get_db_and_job(job_id)
    if job is None:
        return {"status": "not_found"}

    try:
        from app.services.job_state import advance

        if not advance(db, job_id, status=JobStatus.running, stage="searching", progress=10):
            db.commit()
            return {"status": "cancelled", "job_id": job_id}
        db.commit()

        suggestions = []
        for beat_id in beat_ids:
            beat = get_story_beat(db, beat_id, project_id)
            if beat is None:
                continue
            results = _search_visuals(beat, settings)
            for r in results:
                r["story_beat_id"] = beat_id
            suggestions.extend(results)

        save_visual_suggestions(db, project_id, suggestions)
        if not advance(
            db,
            job_id,
            status=JobStatus.completed,
            stage="completed",
            progress=100,
            message=f"Found {len(suggestions)} visual candidates",
            completed_at=datetime.now(UTC),
        ):
            db.rollback()
            return {"status": "cancelled", "job_id": job_id}
        db.commit()

    except Exception:
        logger.exception("run_visual_search failed for job %s", job_id)
        try:
            from app.db.models import JobStatus as JS

            _update_job(db, job, status=JS.failed, message="Visual search failed")
            db.commit()
        except Exception:
            pass
        raise
    finally:
        db.close()

    return {"status": "completed", "job_id": job_id}


# ---------------------------------------------------------------------------
# Render task
# ---------------------------------------------------------------------------


@celery_app.task(bind=True, name="app.workers.tasks.run_render", acks_late=True)
def run_render(
    self: Task, render_job_id: str, project_id: str, manifest_id: str, preset: str
) -> dict:
    """Render a manifest version. Only a verified output is ever marked completed.

    Deletion safety (SECURITY_PRIVACY.md: deleting a project removes its exports):
    the output is stored first and then published with one conditional UPDATE that
    succeeds only while the render is active AND its project is active. Project
    deletion commits `deleting` before purging storage, so either the purge removes
    the stored file or the publish fails and the worker removes it. Every status
    write goes through job_state, so a deleted or cancelled render never raises
    ObjectDeletedError and never comes back to life.
    """
    import shutil

    from app.db.base import SessionLocal
    from app.db.models import EditManifest, JobStatus, MediaAsset, MediaStatus
    from app.repositories.project_repo import get_render_job
    from app.services.job_state import advance_render
    from app.services.renderer import (
        RenderError,
        SourceMedia,
        render_manifest,
        video_items,
    )
    from app.storage.factory import get_storage

    class RenderAborted(Exception):
        """The render was cancelled or its project deleted while it ran."""

    stopped = {
        "status": "cancelled",
        "render_job_id": render_job_id,
    }  # cancelled or project deleted
    db = SessionLocal()
    try:
        rj = get_render_job(db, render_job_id)
        if rj is None or rj.project_id != project_id:
            return {"status": "not_found"}
        if rj.status == JobStatus.completed:
            return {"status": "completed", "render_job_id": render_job_id}  # idempotent
        if not advance_render(
            db,
            render_job_id,
            project_id=project_id,
            status=JobStatus.running,
            stage="preparing",
            progress=5,
            message=None,
        ):
            db.commit()
            return stopped
        db.commit()

        manifest = db.get(EditManifest, manifest_id)
        if manifest is None or manifest.project_id != project_id:
            raise RenderError("The edit version to render was not found.")

        storage = get_storage()
        sources: dict[str, SourceMedia] = {}
        for item in video_items(manifest.manifest_json):
            mid = item["source_media_id"]
            if mid in sources:
                continue
            asset = db.get(MediaAsset, mid)
            if (
                asset is None
                or asset.project_id != project_id
                or asset.status != MediaStatus.ready
                or not asset.storage_key
                or not storage.exists(asset.storage_key)
            ):
                raise RenderError("A source video for this edit is no longer available.")
            sources[mid] = SourceMedia(storage.get_path(asset.storage_key), bool(asset.has_audio))
        db.commit()  # end the read transaction before the long render

        def progress(pct: int, stage: str) -> None:
            ok = advance_render(db, render_job_id, project_id=project_id, progress=pct, stage=stage)
            db.commit()
            if not ok:
                raise RenderAborted  # render_manifest removes its temp dir on any exception

        try:
            output, probe, tmpdir = render_manifest(
                manifest_json=manifest.manifest_json,
                sources=sources,
                preset=preset,
                progress_callback=progress,
            )
        except RenderAborted:
            return stopped

        key = f"projects/{project_id}/renders/{render_job_id}/output.mp4"
        try:
            storage.put_file(key, output)  # W: store ...
            size = storage.get_path(key).stat().st_size
        finally:
            shutil.rmtree(tmpdir, ignore_errors=True)

        published = advance_render(  # U: ... then publish, only if render and project are active
            db,
            render_job_id,
            project_id=project_id,
            status=JobStatus.completed,
            stage="completed",
            progress=100,
            message="Export ready",
            output_storage_key=key,
            output_size_bytes=size,
            output_duration_seconds=float(probe.get("format", {}).get("duration", 0) or 0),
            output_probe=probe,
            completed_at=datetime.now(UTC),
        )
        db.commit()
        if not published:
            storage.delete_object(
                key
            )  # deleted or cancelled meanwhile: never leave the export behind
            return stopped
        return {"status": "completed", "render_job_id": render_job_id}

    except RenderError as exc:
        db.rollback()
        advance_render(
            db,
            render_job_id,
            status=JobStatus.failed,
            stage="failed",
            message=str(exc),
            output_storage_key=None,
        )
        db.commit()
        return {"status": "failed", "render_job_id": render_job_id}
    except Exception:
        logger.exception("run_render crashed for %s", render_job_id)
        db.rollback()
        try:
            advance_render(
                db,
                render_job_id,
                status=JobStatus.failed,
                stage="failed",
                message="The render failed unexpectedly. Please retry.",
            )
            db.commit()
        except Exception:
            logger.exception("could not mark render %s failed", render_job_id)
        return {"status": "failed", "render_job_id": render_job_id}
    finally:
        db.close()


# ---------------------------------------------------------------------------
# Scaffold health task (kept for smoke-testing workers)
# ---------------------------------------------------------------------------


@celery_app.task(bind=True, name="app.workers.tasks.scaffold_health_task")
def scaffold_health_task(self: Task) -> dict:
    """Harmless worker smoke-test task."""
    return {"status": "ok", "task_id": str(self.request.id)}


# ---------------------------------------------------------------------------
# Providers (see app/ai). Thin wrappers keep one seam for tests to replace.
# ---------------------------------------------------------------------------


def _transcribe(media_path: Path, settings, duration: float | None, language: str | None):
    """Real transcription or labelled demo data; raises ProviderError, never falls back."""
    from app.ai.registry import get_transcriber

    return get_transcriber(settings).transcribe(media_path, duration=duration, language=language)


def _analyse_story(segments: list[dict], settings) -> dict:
    """Beats, removal suggestions and captions; raises ProviderError, never falls back."""
    from app.ai.registry import get_story_analyser

    return dict(get_story_analyser(settings).analyse(segments, language=None))


def _provenance(settings, transcript) -> dict:
    """Which transcription provider and model produced this transcript, stored with the job."""
    from app.ai.registry import get_transcriber

    t = get_transcriber(settings).info.as_dict()
    t.update(
        language=transcript.language,
        language_probability=transcript.language_probability,
        processing_seconds=round(transcript.processing_seconds, 2),
    )
    return {"transcription": t, "is_demo": bool(t["is_demo"])}


# ---------------------------------------------------------------------------
# Story analysis task (runs after the transcript is saved; retried on its own)
# ---------------------------------------------------------------------------


@celery_app.task(
    bind=True,
    name="app.workers.tasks.run_story_analysis",
    autoretry_for=(OSError,),
    retry_backoff=True,
    max_retries=3,
    acks_late=True,
)
def run_story_analysis(self: Task, job_id: str, project_id: str) -> dict:
    """Beats, editorial captions and removal suggestions from the saved transcript.

    Never touches the transcript, pauses or filler cuts. Results and `completed` are written
    in one transaction while the job is active; a failure leaves earlier results as they were.
    """
    from app.ai.base import ProviderError
    from app.ai.registry import get_story_analyser
    from app.config import settings
    from app.db.models import JobStatus, MediaAsset
    from app.domain.timeline import bound_items
    from app.repositories.analysis_repo import (
        STORY_CUT_TYPES,
        list_transcript_segments,
        save_cut_proposals,
        save_editorial_captions,
        save_story_beats,
    )
    from app.services.job_state import advance

    db, job = _get_db_and_job(job_id)
    if job is None:
        logger.error("run_story_analysis: job %s not found", job_id)
        return {"status": "not_found"}
    try:
        if not advance(db, job_id, status=JobStatus.running, stage="analysing", progress=10):
            db.commit()
            return {"status": "cancelled", "job_id": job_id}
        db.commit()
        rows = list_transcript_segments(db, project_id)
        segments = [
            {"sequence": r.sequence, "start_seconds": r.start_seconds, "end_seconds": r.end_seconds,
             "text": r.text, "is_speech": r.is_speech}
            for r in rows
        ]  # fmt: skip
        seg_ids = {r.sequence: r.id for r in rows}
        asset = db.get(MediaAsset, job.media_asset_id) if job.media_asset_id else None
        duration = asset.duration_seconds if asset else None

        analysis = _analyse_story(segments, settings)

        def cite(item: dict) -> list[str]:
            return [seg_ids[i] for i in item.get("segment_sequences", []) if i in seg_ids]

        save_story_beats(
            db,
            project_id,
            [
                {**b, "transcript_segment_ids": cite(b)}
                for b in bound_items(analysis.get("beats", []), duration)
            ],
        )
        removals = [
            {**c, "media_asset_id": job.media_asset_id, "transcript_segment_ids": cite(c)}
            for c in bound_items(analysis.get("cuts", []), duration)
            if c.get("cut_type") == "removal"
        ]
        save_cut_proposals(db, project_id, removals, only_types=STORY_CUT_TYPES)
        captions = []
        for cap in bound_items(analysis.get("captions", []), duration):
            cited = cite(cap)
            low = not cited or cap.get("confidence", 1.0) < 0.6
            captions.append({**cap, "transcript_segment_ids": cited, "low_confidence": low})
        save_editorial_captions(db, project_id, captions)

        info = get_story_analyser(settings).info.as_dict()
        if not advance(
            db, job_id, status=JobStatus.completed, stage="completed", progress=100,
            message="Story analysis complete" + (" (demo data)" if info["is_demo"] else ""),
            result={"story": info}, completed_at=datetime.now(UTC),
        ):  # fmt: skip
            db.rollback()
            return {"status": "cancelled", "job_id": job_id}
        db.commit()
    except ProviderError as exc:
        logger.warning("story job %s: %s (%s)", job_id, exc, exc.code)
        db.rollback()
        advance(db, job_id, status=JobStatus.failed, message=exc.message, error_code=exc.code)
        db.commit()
        return {"status": "failed", "job_id": job_id, "error_code": exc.code}
    except Exception:
        logger.exception("run_story_analysis failed for job %s", job_id)
        db.rollback()
        try:
            advance(
                db, job_id, status=JobStatus.failed,
                message="Story analysis failed. Please retry.", error_code="ANALYSIS_ERROR",
            )  # fmt: skip
            db.commit()
        except Exception:
            logger.exception("could not mark job %s failed", job_id)
        raise
    finally:
        db.close()
    return {"status": "completed", "job_id": job_id}


def _search_visuals(beat, settings) -> list[dict]:
    """Search for visual assets relevant to a story beat."""
    if settings.visual_search_provider == "openverse":
        return _openverse_search(beat, settings)
    return []


def _openverse_search(beat, settings) -> list[dict]:
    """Search Openverse for open-licensed images."""
    import httpx

    terms = beat.visual_query_terms or []
    if not terms:
        return []

    query = " ".join(terms[:3])
    try:
        resp = httpx.get(
            "https://api.openverse.org/v1/images/",
            params={
                "q": query,
                "license_type": "commercial",
                "mature": "false",
                "page_size": 5,
            },
            timeout=15,
            headers={"User-Agent": "StoryForge-AI-Studio/0.1 (dev)"},
        )
        resp.raise_for_status()
        data = resp.json()
    except Exception as exc:
        logger.warning("Openverse search failed: %s", exc)
        return []

    results = []
    for item in data.get("results", []):
        license_id = item.get("license", "")
        # Skip non-commercial and no-derivatives licenses
        skip_patterns = ["nc", "nd", "noncommercial", "noderivatives"]
        if any(p in license_id.lower() for p in skip_patterns):
            continue

        results.append(
            {
                "provider": "openverse",
                "external_id": item.get("id"),
                "preview_url": item.get("thumbnail"),
                "source_url": item.get("foreign_landing_url") or item.get("url", ""),
                "creator": item.get("creator"),
                "license_spdx": _normalise_license(license_id),
                "attribution_text": item.get("attribution"),
                "relevance_score": None,
                "suggested_start_seconds": beat.start_seconds,
                "suggested_end_seconds": min(beat.start_seconds + 5.0, beat.end_seconds),
            }
        )

    return results


def _normalise_license(raw: str) -> str | None:
    """Convert Openverse license string to SPDX where possible."""
    mapping = {
        "cc0": "CC0-1.0",
        "pdm": "LicenseRef-PublicDomain",
        "by": "CC-BY-4.0",
        "by-sa": "CC-BY-SA-4.0",
        "by-nc": "CC-BY-NC-4.0",
        "by-nd": "CC-BY-ND-4.0",
        "by-nc-sa": "CC-BY-NC-SA-4.0",
        "by-nc-nd": "CC-BY-NC-ND-4.0",
    }
    return mapping.get(raw.lower().strip())


# ---------------------------------------------------------------------------
# Media validation task (ffprobe, size, duration) - never run in an HTTP request
# ---------------------------------------------------------------------------


@celery_app.task(bind=True, name="app.workers.tasks.run_media_validation", acks_late=True)
def run_media_validation(self: Task, job_id: str, media_asset_id: str) -> dict:
    from app.repositories.project_repo import get_media_asset
    from app.services.ingest import validate_media_asset
    from app.storage.factory import get_storage

    db, job = _get_db_and_job(job_id)
    try:
        asset = get_media_asset(db, media_asset_id)
        if job is None or asset is None:
            return {"status": "not_found"}
        validate_media_asset(db, get_storage(), asset, job)
        return {"status": asset.status.value, "job_id": job_id}
    finally:
        db.close()
