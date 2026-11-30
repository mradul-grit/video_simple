"""Indexes for the reaper and the purge (status/age scans).

Revision ID: 0006
Revises: 0005
Create Date: 2026-11-30

Additive: indexes only.
"""

from __future__ import annotations

from collections.abc import Sequence

from alembic import op

revision: str = "0006"
down_revision: str | None = "0005"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

_INDEXES = (
    ("ix_dub_jobs_status", "dub_jobs", ["status"]),
    ("ix_project_ai_jobs_status", "project_ai_jobs", ["status"]),
    ("ix_voice_profiles_status", "voice_profiles", ["status"]),
    ("ix_clip_jobs_status_updated", "clip_jobs", ["status", "updated_at"]),
    ("ix_media_assets_storage_key", "media_assets", ["storage_key"]),
)


def upgrade() -> None:
    for name, table, cols in _INDEXES:
        op.create_index(name, table, cols)


def downgrade() -> None:
    for name, table, _ in reversed(_INDEXES):
        op.drop_index(name, table_name=table)
