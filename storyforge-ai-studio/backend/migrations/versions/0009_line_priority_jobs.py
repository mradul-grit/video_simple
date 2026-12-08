"""Line_Priorities jobs (ranks transcript lines for the style-match Structure dimension).

Revision ID: 0009
Revises: 0008
Create Date: 2026-12-10

Additive: one new table, shaped like project_ai_jobs.
"""

from __future__ import annotations

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0009"
down_revision: str | None = "0008"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "line_priority_jobs",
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
    op.create_index("ix_line_priority_jobs_owner_id", "line_priority_jobs", ["owner_id"])
    op.create_index(
        "ix_line_priority_jobs_client_project_id", "line_priority_jobs", ["client_project_id"]
    )
    op.create_index("ix_line_priority_jobs_status", "line_priority_jobs", ["status"])
    op.create_index("ix_line_priority_jobs_expires_at", "line_priority_jobs", ["expires_at"])


def downgrade() -> None:
    op.drop_table("line_priority_jobs")
