"""workout_plan: the training of one date

Revision ID: d5f7a9b1c3e6
Revises: a2c4e6f8b0d3
Create Date: 2026-12-27 12:00:00.000000+00:00
"""

# [review:need-review] PHASE-03/325
# summary: reversible — `workout_plan` (one row per date of `day`: status, source, title, minutes, why, the answer of the gates, the movements with the sets done and the training of the day as it was before the plan wrote into it); downgrade drops the table and nothing else

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "d5f7a9b1c3e6"
down_revision: str | None = "a2c4e6f8b0d3"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

CODE_LENGTH = 16


def _json_list(name: str) -> sa.Column[list[object]]:
    return sa.Column(name, postgresql.JSONB(), nullable=False, server_default="[]")


def _moment(name: str) -> sa.Column[object]:
    return sa.Column(
        name,
        sa.DateTime(timezone=True),
        nullable=False,
        server_default=sa.func.now(),
    )


def upgrade() -> None:
    op.create_table(
        "workout_plan",
        sa.Column(
            "day_date",
            sa.Date(),
            sa.ForeignKey("day.date", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("status", sa.String(length=CODE_LENGTH), nullable=False),
        sa.Column("source", sa.String(length=CODE_LENGTH), nullable=False),
        sa.Column("title", sa.Text(), nullable=False),
        sa.Column("minutes", sa.Integer(), nullable=False),
        sa.Column("why", sa.Text(), nullable=False, server_default=""),
        sa.Column("rir", sa.Text(), nullable=False),
        sa.Column("volume_factor", sa.Float(), nullable=False),
        _json_list("exercises"),
        _json_list("excluded"),
        _json_list("gates"),
        sa.Column("day_before", postgresql.JSONB(), nullable=True),
        _moment("created_at"),
        _moment("updated_at"),
        sa.CheckConstraint(
            "status IN ('proposed', 'accepted', 'done', 'skipped')",
            name="ck_workout_plan_status",
        ),
        sa.CheckConstraint(
            "source IN ('ai', 'manual', 'mcp')", name="ck_workout_plan_source"
        ),
    )


def downgrade() -> None:
    op.drop_table("workout_plan")
