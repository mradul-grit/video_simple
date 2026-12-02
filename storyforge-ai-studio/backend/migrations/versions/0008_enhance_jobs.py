"""AI video sharpening jobs.

Revision ID: 0008
Revises: 0007
Create Date: 2026-12-01

Additive: one new table.
"""

from __future__ import annotations

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0008"
down_revision: str | None = "0007"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "enhance_jobs",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "owner_id", sa.String(36), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False
        ),
        sa.Column("client_project_id", sa.String(64), nullable=False),
        sa.Column("client_clip_id", sa.String(64), nullable=False),
        sa.Column("status", sa.String(20), nullable=False),
        sa.Column("stage", sa.String(100)),
        sa.Column("progress", sa.Integer()),
        sa.Column("message", sa.String(500)),
        sa.Column("error_code", sa.String(100)),
        sa.Column("declared_seconds", sa.Float(), nullable=False),
        sa.Column("upload_bytes", sa.BigInteger()),
        sa.Column("upload_key", sa.String(500)),
        sa.Column("result_key", sa.String(500)),
        sa.Column("result_bytes", sa.BigInteger()),
        sa.Column("out_w", sa.Integer(), nullable=False),
        sa.Column("out_h", sa.Integer(), nullable=False),
        sa.Column("strength", sa.String(20), nullable=False),
        sa.Column("frames", sa.Integer()),
        sa.Column("gpu_seconds", sa.Float()),
        sa.Column("provenance", sa.JSON()),
        sa.Column("consented_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("completed_at", sa.DateTime(timezone=True)),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_enhance_jobs_owner_id", "enhance_jobs", ["owner_id"])
    op.create_index("ix_enhance_jobs_status", "enhance_jobs", ["status"])
    op.create_index("ix_enhance_jobs_expires_at", "enhance_jobs", ["expires_at"])


def downgrade() -> None:
    for name in (
        "ix_enhance_jobs_expires_at",
        "ix_enhance_jobs_status",
        "ix_enhance_jobs_owner_id",
    ):
        op.drop_index(name, table_name="enhance_jobs")
    op.drop_table("enhance_jobs")
