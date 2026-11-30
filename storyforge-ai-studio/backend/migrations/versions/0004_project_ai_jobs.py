"""Editorial AI pass per project (retakes, captions, hook, images), architecture v2.

Revision ID: 0004
Revises: 0003
Create Date: 2026-11-29

Additive: one new table.
"""

from __future__ import annotations

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0004"
down_revision: str | None = "0003"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "project_ai_jobs",
        sa.Column("id", sa.String(length=36), primary_key=True),
        sa.Column(
            "owner_id",
            sa.String(length=36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("client_project_id", sa.String(length=64), nullable=False),
        sa.Column("clip_job_ids", sa.JSON(), nullable=False),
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
    op.create_index("ix_project_ai_jobs_owner_id", "project_ai_jobs", ["owner_id"])
    op.create_index(
        "ix_project_ai_jobs_client_project_id", "project_ai_jobs", ["client_project_id"]
    )
    op.create_index("ix_project_ai_jobs_expires_at", "project_ai_jobs", ["expires_at"])


def downgrade() -> None:
    op.drop_table("project_ai_jobs")
