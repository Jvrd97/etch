# [review:need-review] PHASE-03/325
# summary: the two pure halves of the workout of a date — WorkoutFacts, the numbers a proposal is written from (with nothing about complaints in it), and TrainingFact, what a finished plan says about the day and how it joins what a person already wrote there
"""
The workout of a date without a database and without a model (`#325`).

`WorkoutFacts` is everything the model is told. It has no field for a complaint
on purpose: the gates have already turned complaints into the list of allowed
movements, and a type that cannot carry the symptom is a stronger promise than a
prompt that remembers to leave it out.
"""

from __future__ import annotations

from collections.abc import Mapping, Sequence
from dataclasses import dataclass, field
from datetime import date
from typing import Any

from app.training.gates import Exercise

__all__ = [
    "HealthReading",
    "PastWorkout",
    "TrainingFact",
    "WorkoutFacts",
    "join_facts",
    "training_fact",
]


@dataclass(frozen=True)
class HealthReading:
    """One health figure: its latest value and the average of the days before it."""

    key: str
    unit: str | None
    on: date | None = None
    value: float | None = None
    average: float | None = None
    average_days: int = 0


@dataclass(frozen=True)
class PastWorkout:
    """One HealthKit workout, already named in Russian."""

    on: date
    label: str
    minutes: float
    distance_m: float | None
    avg_heart_rate: float | None


@dataclass(frozen=True)
class WorkoutFacts:
    """The numbers a proposal is written from."""

    on: date
    window_days: int
    sleep: HealthReading
    resting_hr: HealthReading
    workouts: tuple[PastWorkout, ...]
    week_sets: Mapping[str, int]
    rir: str
    volume_factor: float
    allowed: tuple[Exercise, ...]
    wish: str | None = None
    minutes: int | None = None


@dataclass(frozen=True)
class TrainingFact:
    """The fields of `training_day` a plan may write; the defaults are an empty day."""

    patterns: list[str] = field(default_factory=list)
    sets: dict[str, int] = field(default_factory=dict)
    done_md: str | None = None
    skipped: bool = False


def _done_line(exercise: Mapping[str, Any]) -> str:
    text = f"{exercise['name']} {exercise['done_sets']}x{exercise['reps']}"
    weight = exercise["weight_kg"]
    return text if weight is None else f"{text}, {weight:g} кг"


def training_fact(title: str, exercises: Sequence[Mapping[str, Any]]) -> TrainingFact:
    """
    Count what was done, not what was planned.

    A movement with no set done was not trained: it adds neither its pattern nor
    a line, otherwise the weekly volume would grow from a plan.
    """
    done = [one for one in exercises if one["done_sets"] > 0]
    sets: dict[str, int] = {}
    for one in done:
        sets[one["pattern"]] = sets.get(one["pattern"], 0) + one["done_sets"]
    lines = "; ".join(_done_line(one) for one in done) or "подходы не отмечены"
    return TrainingFact(patterns=list(sets), sets=sets, done_md=f"{title}: {lines}")


def join_facts(before: TrainingFact, done: TrainingFact) -> TrainingFact:
    """
    A finished plan over what the day already said.

    A pattern named by both counts once, by the larger number: a person who
    wrote the training into the day and then finished the plan has most likely
    written the same training down twice. The text is added under the old one,
    unless it is already there.
    """
    texts = [before.done_md] if before.done_md else []
    if done.done_md and done.done_md not in (before.done_md or ""):
        texts.append(done.done_md)
    patterns = list(dict.fromkeys([*before.patterns, *done.patterns]))
    return TrainingFact(
        patterns=patterns,
        sets={
            pattern: max(before.sets.get(pattern, 0), done.sets.get(pattern, 0))
            for pattern in {**before.sets, **done.sets}
        },
        done_md="\n".join(texts) or None,
    )
