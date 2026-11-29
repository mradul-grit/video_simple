"""Audio-only clip analysis jobs (architecture v2).

Revision ID: 0003
Revises: 0002
Create Date: 2026-11-28

Additive: one new table, nothing existing is touched.
"""

from __future__ import annotations

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0003"
down_revision: str | None = "0002"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

_STATUSES = (
    "awaiting_upload", "uploaded", "queued", "running",
    "completed", "failed", "cancelled", "expired",
)  # fmt: skip


def upgrade() -> None:
    op.create_table(
        "clip_jobs",
        sa.Column("id", sa.String(length=36), primary_key=True),
        sa.Column(
            "owner_id",
            sa.String(length=36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("client_project_id", sa.String(length=64), nullable=False),
        sa.Column("client_clip_id", sa.String(length=64), nullable=False),
        sa.Column("language", sa.String(length=16), nullable=True),
        sa.Column("declared_duration_seconds", sa.Float(), nullable=False),
        sa.Column("status", sa.Enum(*_STATUSES, name="clipjobstatus"), nullable=False),
        sa.Column("stage", sa.String(length=100), nullable=True),
        sa.Column("progress", sa.Integer(), nullable=True),
        sa.Column("message", sa.String(length=500), nullable=True),
        sa.Column("error_code", sa.String(length=100), nullable=True),
        sa.Column("audio_key", sa.String(length=500), nullable=True),
        sa.Column("audio_bytes", sa.BigInteger(), nullable=True),
        sa.Column("clean_key", sa.String(length=500), nullable=True),
        sa.Column("studio_key", sa.String(length=500), nullable=True),
        sa.Column("result", sa.JSON(), nullable=True),
        sa.Column("retry_count", sa.Integer(), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("completed_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("owner_id", "client_clip_id", "created_at", name="uq_clip_job_attempt"),
    )
    op.create_index("ix_clip_jobs_owner_id", "clip_jobs", ["owner_id"])
    op.create_index("ix_clip_jobs_client_project_id", "clip_jobs", ["client_project_id"])
    op.create_index("ix_clip_jobs_status", "clip_jobs", ["status"])
    op.create_index("ix_clip_jobs_expires_at", "clip_jobs", ["expires_at"])


def downgrade() -> None:
    op.drop_table("clip_jobs")
    sa.Enum(name="clipjobstatus").drop(op.get_bind(), checkfirst=True)
