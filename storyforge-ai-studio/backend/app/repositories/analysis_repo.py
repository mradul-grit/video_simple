"""Analysis repository — transcript, beats, cuts, captions, visual suggestions."""

from __future__ import annotations

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.db.models import (
    CutProposal,
    EditorialCaption,
    StoryBeat,
    TranscriptSegment,
    VisualSuggestion,
)
from app.domain.timeline import overlap_ratio

# ---------------------------------------------------------------------------
# Transcript
# ---------------------------------------------------------------------------


def save_transcript_segments(
    db: Session, project_id: str, segments: list[dict]
) -> list[TranscriptSegment]:
    """Replace the transcript, reusing a row's id when start, end and text are unchanged.

    Stable ids keep editorial captions and saved manifests that cite segments valid
    across a re-analysis that produces the same speech.
    """

    def key(start: float, end: float, text: str) -> tuple[float, float, str]:
        return (round(start, 2), round(end, 2), text.strip())

    existing = {
        key(s.start_seconds, s.end_seconds, s.text): s
        for s in db.query(TranscriptSegment).filter(TranscriptSegment.project_id == project_id)
    }
    rows: list[TranscriptSegment] = []
    for seg in segments:
        row = existing.pop(key(seg["start_seconds"], seg["end_seconds"], seg["text"]), None)
        if row is None:
            row = TranscriptSegment(project_id=project_id)
            db.add(row)
        row.media_asset_id = seg["media_asset_id"]
        row.sequence = seg["sequence"]
        row.start_seconds = seg["start_seconds"]
        row.end_seconds = seg["end_seconds"]
        row.text = seg["text"]
        row.language = seg.get("language")
        row.confidence = seg.get("confidence")
        row.is_speech = seg.get("is_speech", True)
        row.words = seg.get("words")
        rows.append(row)
    for stale in existing.values():
        db.delete(stale)
    db.flush()
    return rows


def list_transcript_segments(db: Session, project_id: str) -> list[TranscriptSegment]:
    stmt = (
        select(TranscriptSegment)
        .where(TranscriptSegment.project_id == project_id)
        .order_by(TranscriptSegment.sequence)
    )
    return list(db.scalars(stmt))


# ---------------------------------------------------------------------------
# Story beats
# ---------------------------------------------------------------------------


def save_story_beats(db: Session, project_id: str, beats: list[dict]) -> list[StoryBeat]:
    existing = db.query(StoryBeat).filter(StoryBeat.project_id == project_id).all()
    for b in existing:
        db.delete(b)
    db.flush()

    rows = []
    for beat in beats:
        row = StoryBeat(
            project_id=project_id,
            sequence=beat["sequence"],
            start_seconds=beat["start_seconds"],
            end_seconds=beat["end_seconds"],
            topic=beat.get("topic"),
            summary=beat.get("summary"),
            transcript_segment_ids=beat.get("transcript_segment_ids", []),
            visual_query_terms=beat.get("visual_query_terms", []),
            visual_query_rationale=beat.get("visual_query_rationale"),
            confidence=beat.get("confidence"),
            role=beat.get("role"),
        )
        db.add(row)
        rows.append(row)
    db.flush()
    return rows


def _latest_job(db: Session, project_id: str, job_type, *, completed: bool):
    from app.db.models import Job, JobStatus

    stmt = select(Job).where(Job.project_id == project_id, Job.job_type == job_type)
    if completed:
        stmt = stmt.where(Job.status == JobStatus.completed)
    return db.scalar(stmt.order_by(Job.created_at.desc(), Job.updated_at.desc()).limit(1))


def latest_story_job(db: Session, project_id: str):
    from app.db.models import JobType

    return _latest_job(db, project_id, JobType.story_analyse, completed=False)


def latest_analysis_provenance(db: Session, project_id: str) -> dict | None:
    """Providers behind the current transcript and the current story analysis."""
    from app.db.models import JobType

    t_job = _latest_job(db, project_id, JobType.transcribe, completed=True)
    t = t_job.result if t_job is not None and isinstance(t_job.result, dict) else None
    if t is None:
        return None
    s_job = _latest_job(db, project_id, JobType.story_analyse, completed=True)
    story = (
        (s_job.result or {}).get("story")
        if s_job is not None and isinstance(s_job.result, dict)
        else None
    )
    story = story or t.get("story")  # analyses made before the split stored both together
    transcription = t.get("transcription", t)
    is_demo = bool(transcription.get("is_demo") or (story or {}).get("is_demo"))
    return {"transcription": transcription, "story": story, "is_demo": is_demo}


def list_story_beats(db: Session, project_id: str) -> list[StoryBeat]:
    stmt = select(StoryBeat).where(StoryBeat.project_id == project_id).order_by(StoryBeat.sequence)
    return list(db.scalars(stmt))


def get_story_beat(db: Session, beat_id: str, project_id: str) -> StoryBeat | None:
    stmt = select(StoryBeat).where(
        StoryBeat.id == beat_id,
        StoryBeat.project_id == project_id,
    )
    return db.scalar(stmt)


# ---------------------------------------------------------------------------
# Cut proposals
# ---------------------------------------------------------------------------


MEASURED_CUT_TYPES = frozenset({"pause", "silence", "filler"})  # from audio and word timestamps
STORY_CUT_TYPES = frozenset({"removal"})  # suggested by story analysis


def save_cut_proposals(
    db: Session,
    project_id: str,
    proposals: list[dict],
    only_types: frozenset[str] | None = None,
) -> list[CutProposal]:
    """Merge new proposals into existing ones without touching anything the user reviewed.

    - A reviewed cut (accepted or rejected, possibly with adjusted bounds) is kept as is.
    - An unreviewed cut matching a new proposal (same type, >= 50% overlap) is updated
      in place, so its id is stable.
    - Unreviewed cuts with no match are removed; unmatched new proposals are added.
    - With *only_types*, unreviewed cuts of other types are left alone, so transcription
      (pauses, fillers) and story analysis (removals) can be saved independently.
    """
    existing = list(db.query(CutProposal).filter(CutProposal.project_id == project_id))
    reviewed = [c for c in existing if c.accepted is not None]
    unreviewed = [
        c
        for c in existing
        if c.accepted is None and (only_types is None or c.cut_type in only_types)
    ]
    untouched = [
        c
        for c in existing
        if c.accepted is None and only_types is not None and c.cut_type not in only_types
    ]

    def matches(c: CutProposal, prop: dict) -> bool:
        return (
            c.cut_type == prop["cut_type"]
            and overlap_ratio(
                c.start_seconds, c.end_seconds, prop["start_seconds"], prop["end_seconds"]
            )
            >= 0.5
        )

    rows: list[CutProposal] = list(reviewed) + untouched
    for prop in proposals:
        if any(matches(c, prop) for c in reviewed):
            continue  # the user already decided on this cut
        row = next((c for c in unreviewed if matches(c, prop)), None)
        if row is not None:
            unreviewed.remove(row)
        else:
            row = CutProposal(project_id=project_id)
            db.add(row)
        row.media_asset_id = prop["media_asset_id"]
        row.start_seconds = prop["start_seconds"]
        row.end_seconds = prop["end_seconds"]
        row.reason = prop["reason"]
        row.cut_type = prop["cut_type"]
        row.confidence = prop["confidence"]
        row.transcript_segment_ids = prop.get("transcript_segment_ids", [])
        rows.append(row)
    for stale in unreviewed:
        db.delete(stale)
    db.flush()
    return rows


def list_cut_proposals(db: Session, project_id: str) -> list[CutProposal]:
    stmt = (
        select(CutProposal)
        .where(CutProposal.project_id == project_id)
        .order_by(CutProposal.start_seconds)
    )
    return list(db.scalars(stmt))


def get_cut_proposal(db: Session, cut_id: str, project_id: str) -> CutProposal | None:
    stmt = select(CutProposal).where(
        CutProposal.id == cut_id,
        CutProposal.project_id == project_id,
    )
    return db.scalar(stmt)


def review_cut_proposal(
    db: Session,
    cut: CutProposal,
    *,
    accepted: bool,
    start_seconds: float | None = None,
    end_seconds: float | None = None,
) -> CutProposal:
    cut.accepted = accepted
    if start_seconds is not None:
        cut.start_seconds = start_seconds
    if end_seconds is not None:
        cut.end_seconds = end_seconds
    db.flush()
    return cut


# ---------------------------------------------------------------------------
# Editorial captions
# ---------------------------------------------------------------------------


def save_editorial_captions(
    db: Session, project_id: str, captions: list[dict]
) -> list[EditorialCaption]:
    """Replace suggested captions but keep every caption the user accepted, rejected or edited.

    A kept caption whose cited segments no longer exist is flagged for review.
    """
    existing = list(db.query(EditorialCaption).filter(EditorialCaption.project_id == project_id))
    kept = [c for c in existing if c.accepted is not None or c.edited_text]
    live_segments = {
        s.id
        for s in db.query(TranscriptSegment.id).filter(TranscriptSegment.project_id == project_id)
    }
    for c in existing:
        if c not in kept:
            db.delete(c)
    for c in kept:
        if not set(c.transcript_segment_ids or []) <= live_segments:
            c.low_confidence = True
    rows: list[EditorialCaption] = list(kept)
    for cap in captions:
        if any(
            overlap_ratio(c.start_seconds, c.end_seconds, cap["start_seconds"], cap["end_seconds"])
            >= 0.5
            for c in kept
        ):
            continue  # the user's version of this caption wins
        row = EditorialCaption(
            project_id=project_id,
            sequence=cap["sequence"],
            start_seconds=cap["start_seconds"],
            end_seconds=cap["end_seconds"],
            text=cap["text"],
            transcript_segment_ids=cap.get("transcript_segment_ids", []),
            confidence=cap.get("confidence"),
            low_confidence=cap.get("low_confidence", False),
        )
        db.add(row)
        rows.append(row)
    db.flush()
    return rows


def list_editorial_captions(db: Session, project_id: str) -> list[EditorialCaption]:
    stmt = (
        select(EditorialCaption)
        .where(EditorialCaption.project_id == project_id)
        .order_by(EditorialCaption.sequence)
    )
    return list(db.scalars(stmt))


# ---------------------------------------------------------------------------
# Visual suggestions
# ---------------------------------------------------------------------------


def save_visual_suggestions(
    db: Session, project_id: str, suggestions: list[dict]
) -> list[VisualSuggestion]:
    rows = []
    for sug in suggestions:
        row = VisualSuggestion(
            project_id=project_id,
            story_beat_id=sug.get("story_beat_id"),
            provider=sug["provider"],
            external_id=sug.get("external_id"),
            preview_url=sug.get("preview_url"),
            source_url=sug["source_url"],
            creator=sug.get("creator"),
            license_spdx=sug.get("license_spdx"),
            attribution_text=sug.get("attribution_text"),
            relevance_score=sug.get("relevance_score"),
            suggested_start_seconds=sug.get("suggested_start_seconds"),
            suggested_end_seconds=sug.get("suggested_end_seconds"),
        )
        db.add(row)
        rows.append(row)
    db.flush()
    return rows


def list_visual_suggestions(db: Session, project_id: str) -> list[VisualSuggestion]:
    stmt = (
        select(VisualSuggestion)
        .where(VisualSuggestion.project_id == project_id)
        .order_by(VisualSuggestion.relevance_score.desc().nullslast())
    )
    return list(db.scalars(stmt))


def get_visual_suggestion(
    db: Session, suggestion_id: str, project_id: str
) -> VisualSuggestion | None:
    stmt = select(VisualSuggestion).where(
        VisualSuggestion.id == suggestion_id,
        VisualSuggestion.project_id == project_id,
    )
    return db.scalar(stmt)


def get_editorial_caption(db: Session, caption_id: str, project_id: str) -> EditorialCaption | None:
    stmt = select(EditorialCaption).where(
        EditorialCaption.id == caption_id, EditorialCaption.project_id == project_id
    )
    return db.scalar(stmt)


def edit_caption(
    db: Session, caption: EditorialCaption, *, text: str | None, accepted: bool | None
) -> EditorialCaption:
    """Non-destructive: `text` (the AI suggestion) is never overwritten. Saving the original
    text again clears the user's edit."""
    if text is not None:
        caption.edited_text = None if text == caption.text else text
    if accepted is not None:
        caption.accepted = accepted
    db.flush()
    return caption
