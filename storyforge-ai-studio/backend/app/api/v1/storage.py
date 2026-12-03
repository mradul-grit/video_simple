"""Local-development endpoints behind the HMAC "signed" storage URLs.

PUT  /storage/upload  - receive an upload for a grant issued by /media/upload-url,
                        /analysis-jobs or /voices
GET  /storage/serve   - serve an object for a grant issued by a download URL

Tokens bind method, key, expiry and (for uploads) the byte cap. In production
these are replaced by S3/R2 presigned URLs and this router is not mounted.

The database is only touched briefly: the grant is checked, the transaction is ended so the
connection goes back to the pool, the bytes stream to disk, and the row is then moved on with a
conditional UPDATE (so a grant can be used once, even by two requests at the same time).
"""

from __future__ import annotations

import uuid
from pathlib import Path

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import FileResponse
from sqlalchemy import update

from app.api.deps import DbSession
from app.db.base import rows_changed
from app.db.models import (
    ClipJob,
    ClipJobStatus,
    EnhanceJob,
    MediaAsset,
    MediaStatus,
    VoiceProfile,
)
from app.storage.factory import get_storage

router = APIRouter(prefix="/storage", tags=["storage (local dev)"])

_USED = "Upload grant already used or the upload was not found"


def _owner_row_id(key: str, prefix: str) -> str | None:
    """`clips/<owner>/<id>/upload.m4a` -> <id>."""
    parts = key.split("/")
    return (
        parts[2]
        if len(parts) == 4 and parts[0] == prefix and parts[3].startswith("upload")
        else None
    )


def _check_grant(db, key: str) -> tuple[str, str | None]:
    """(kind, row id) when the row for [key] is still waiting for its bytes, else 409."""
    clip_id = _owner_row_id(key, "clips")
    if clip_id is not None:
        clip = db.get(ClipJob, clip_id)
        if clip is None or clip.audio_key != key or clip.status != ClipJobStatus.awaiting_upload:
            raise HTTPException(409, _USED)
        return "clip", clip.id
    voice_id = _owner_row_id(key, "voices")
    if voice_id is not None:
        voice = db.get(VoiceProfile, voice_id)
        if voice is None or voice.upload_key != key or voice.status != "awaiting_upload":
            raise HTTPException(409, _USED)
        return "voice", voice.id
    enhance_id = _owner_row_id(key, "enhance")
    if enhance_id is not None:
        job = db.get(EnhanceJob, enhance_id)
        if job is None or job.upload_key != key or job.status != "awaiting_upload":
            raise HTTPException(409, _USED)
        return "enhance", job.id
    asset = db.query(MediaAsset).filter(MediaAsset.storage_key == key).first()
    if asset is None or asset.status not in (MediaStatus.pending, MediaStatus.uploading):
        raise HTTPException(409, _USED)
    return "media", asset.id


@router.put("/upload", status_code=204)
async def upload(
    request: Request,
    db: DbSession,
    key: str,
    expires: int,
    max_bytes: int,
    token: str,
) -> None:
    storage = get_storage()
    if not storage.verify_token("PUT", key, expires, max_bytes, token):
        raise HTTPException(403, "Invalid or expired upload grant")
    kind, row_id = _check_grant(db, key)
    db.rollback()  # end the read transaction: no pooled connection is held while bytes arrive
    declared = request.headers.get("content-length")
    if declared is not None and declared.isdigit() and int(declared) > max_bytes:
        raise HTTPException(413, "File exceeds the size granted for this upload")
    tmp = storage.root / f"_tmp_{uuid.uuid4().hex}"
    total = 0
    try:
        with tmp.open("wb") as fh:
            async for chunk in request.stream():
                total += len(chunk)
                if total > max_bytes:
                    raise HTTPException(413, "File exceeds the size granted for this upload")
                fh.write(chunk)
        if total == 0:
            raise HTTPException(422, "Empty upload")
        storage.put_file(key, tmp)
    finally:
        Path(tmp).unlink(missing_ok=True)

    if kind == "clip":
        claimed = rows_changed(
            db.execute(
                update(ClipJob)
                .where(ClipJob.id == row_id, ClipJob.status == ClipJobStatus.awaiting_upload)
                .values(status=ClipJobStatus.uploaded, audio_bytes=total)
            )
        )
    elif kind == "enhance":
        claimed = rows_changed(
            db.execute(
                update(EnhanceJob)
                .where(EnhanceJob.id == row_id, EnhanceJob.status == "awaiting_upload")
                .values(status="uploaded", upload_bytes=total)
            )
        )
    elif kind == "voice":
        claimed = rows_changed(
            db.execute(
                update(VoiceProfile)
                .where(VoiceProfile.id == row_id, VoiceProfile.status == "awaiting_upload")
                .values(message="Recording received")
            )
        )
    else:
        claimed = rows_changed(
            db.execute(
                update(MediaAsset)
                .where(
                    MediaAsset.id == row_id,
                    MediaAsset.status.in_((MediaStatus.pending, MediaStatus.uploading)),
                )
                .values(status=MediaStatus.uploaded, file_size_bytes=total)
            )
        )
    db.commit()
    if claimed != 1:
        raise HTTPException(409, _USED)


@router.get("/serve")
def serve(key: str, expires: int, token: str) -> FileResponse:
    storage = get_storage()
    if not storage.verify_token("GET", key, expires, 0, token):
        raise HTTPException(403, "Invalid or expired download link")
    if not storage.exists(key):
        raise HTTPException(404, "Object not found")
    return FileResponse(storage.get_path(key), headers={"Cache-Control": "private, no-store"})
