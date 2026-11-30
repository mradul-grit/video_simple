"""Voice profiles (consent + sample) and dub jobs.

Revision ID: 0005
Revises: 0004
Create Date: 2026-11-30

Additive: two new tables.
"""

from __future__ import annotations

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0005"
down_revision: str | None = "0004"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "voice_profiles",
        sa.Column("id", sa.String(length=36), primary_key=True),
        sa.Column(
            "owner_id",
            sa.String(length=36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),  # fmt: skip
        sa.Column("name", sa.String(length=100), nullable=False),
        sa.Column("language", sa.String(length=16), nullable=False),
        sa.Column("status", sa.String(length=20), nullable=False),
        sa.Column("message", sa.String(length=500), nullable=True),
        sa.Column("error_code", sa.String(length=100), nullable=True),
        sa.Column("consent_text", sa.Text(), nullable=False),
        sa.Column("heard_text", sa.Text(), nullable=True),
        sa.Column("consent_score", sa.Float(), nullable=True),
        sa.Column("consented_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("upload_key", sa.String(length=500), nullable=True),
        sa.Column("sample_key", sa.String(length=500), nullable=True),
        sa.Column("sample_seconds", sa.Float(), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=True),
    )
    op.create_index("ix_voice_profiles_owner_id", "voice_profiles", ["owner_id"])
    op.create_table(
        "dub_jobs",
        sa.Column("id", sa.String(length=36), primary_key=True),
        sa.Column(
            "owner_id",
            sa.String(length=36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),  # fmt: skip
        sa.Column(
            "voice_id",
            sa.String(length=36),
            sa.ForeignKey("voice_profiles.id", ondelete="SET NULL"),
            nullable=True,
        ),  # fmt: skip
        sa.Column("client_project_id", sa.String(length=64), nullable=False),
        sa.Column("clip_job_ids", sa.JSON(), nullable=False),
        sa.Column("target_language", sa.String(length=16), nullable=False),
        sa.Column("status", sa.String(length=20), nullable=False),
        sa.Column("stage", sa.String(length=100), nullable=True),
        sa.Column("progress", sa.Integer(), nullable=True),
        sa.Column("message", sa.String(length=500), nullable=True),
        sa.Column("error_code", sa.String(length=100), nullable=True),
        sa.Column("result", sa.JSON(), nullable=True),
        sa.Column("provenance", sa.JSON(), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("completed_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_dub_jobs_owner_id", "dub_jobs", ["owner_id"])
    op.create_index("ix_dub_jobs_client_project_id", "dub_jobs", ["client_project_id"])
    op.create_index("ix_dub_jobs_expires_at", "dub_jobs", ["expires_at"])


def downgrade() -> None:
    op.drop_table("dub_jobs")
    op.drop_table("voice_profiles")
