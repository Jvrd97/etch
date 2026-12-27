# [review:need-review] PHASE-03/325
# summary: wire types of the workout of a date — the plan with the sets done per movement, the read that adds the movements allowed today, the ask for a proposal, the write of a person's plan, the status and the progress
"""
Wire types of the workout of a date (`#325`).

The iOS screen and the MCP service are written against these names, so a field
here is a contract and not a detail of the storage.
"""

from __future__ import annotations

from datetime import date as date_type
from datetime import datetime
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field

from app.schemas.training import ExcludedResponse, FiredGateResponse

Pattern = Literal["pull", "push", "legs", "core", "run", "cardio"]

# JSON may carry a NUL character and Postgres stores none, in text or in JSONB:
# without this check it is a database error instead of a refused field.
PlainText = Annotated[str, Field(pattern=r"^[^\x00]*$")]

MIN_SETS = 1
MAX_SETS = 10
MIN_ASKED_MINUTES = 10
MAX_ASKED_MINUTES = 180
MAX_WISH_LENGTH = 300

# Bounds of a stored plan. Not product rules: they stop a runaway answer of the
# model and a value the database or the screen could not hold.
MAX_PLAN_MINUTES = 24 * 60
MAX_EXERCISES = 30
MAX_NAME_LENGTH = 120
MAX_REPS_LENGTH = 40
MAX_TEXT_LENGTH = 2000
MAX_WEIGHT_KG = 1000


class Movement(BaseModel):
    """One line of a training without its pattern: what, how many, how heavy."""

    model_config = ConfigDict(str_strip_whitespace=True)

    name: PlainText = Field(min_length=1, max_length=MAX_NAME_LENGTH)
    sets: int = Field(ge=MIN_SETS, le=MAX_SETS)
    reps: PlainText = Field(
        min_length=1,
        max_length=MAX_REPS_LENGTH,
        description="«6-8», «30 сек», «20 мин»",
    )
    weight_kg: float | None = Field(
        default=None, ge=0, le=MAX_WEIGHT_KG, allow_inf_nan=False
    )
    note: PlainText | None = Field(default=None, max_length=MAX_TEXT_LENGTH)


class WorkoutExerciseIn(Movement):
    """One movement as it is planned."""

    pattern: Pattern


class WorkoutExerciseResponse(WorkoutExerciseIn):
    """One movement of a stored plan, with the sets already done."""

    done_sets: int = Field(ge=0, description="0..sets")


class WorkoutContent(BaseModel):
    """What a training says, whoever wrote it."""

    model_config = ConfigDict(str_strip_whitespace=True)

    title: PlainText = Field(min_length=1, max_length=MAX_TEXT_LENGTH)
    minutes: int = Field(ge=1, le=MAX_PLAN_MINUTES)
    why: PlainText = Field(default="", max_length=MAX_TEXT_LENGTH)
    exercises: list[WorkoutExerciseIn] = Field(min_length=1, max_length=MAX_EXERCISES)


class WorkoutPlanIn(WorkoutContent):
    """A plan a person wrote or corrected; it replaces the stored one."""

    source: Literal["manual", "mcp"] = "manual"


class WorkoutProposeIn(BaseModel):
    """What the person adds to the numbers when asking for a proposal."""

    model_config = ConfigDict(str_strip_whitespace=True)

    wish: PlainText | None = Field(default=None, max_length=MAX_WISH_LENGTH)
    minutes: int | None = Field(
        default=None, ge=MIN_ASKED_MINUTES, le=MAX_ASKED_MINUTES
    )


class WorkoutStatusIn(BaseModel):
    """What became of the plan. `proposed` is the server's and cannot be sent."""

    status: Literal["accepted", "done", "skipped"]


class WorkoutProgressIn(BaseModel):
    """Sets done, one number per movement of the plan, in its order."""

    done_sets: list[int]


class WorkoutPlanResponse(BaseModel):
    """The workout of one date."""

    date: date_type
    status: Literal["proposed", "accepted", "done", "skipped"]
    source: Literal["ai", "manual", "mcp"]
    title: str
    minutes: int
    why: str
    rir: str
    volume_factor: float
    exercises: list[WorkoutExerciseResponse]
    excluded: list[ExcludedResponse]
    gates: list[FiredGateResponse]
    updated_at: datetime


class AllowedExerciseResponse(BaseModel):
    """One movement the gates leave open on that date."""

    name: str
    pattern: Pattern


class WorkoutPlanDayResponse(BaseModel):
    """The plan of a date, or null, and what may be put into one."""

    date: date_type
    plan: WorkoutPlanResponse | None
    allowed_exercises: list[AllowedExerciseResponse]
