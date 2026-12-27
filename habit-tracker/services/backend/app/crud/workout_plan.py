# [review:need-review] PHASE-03/325
# summary: persistence of the workout of a date — the numbers gathered for a proposal in a constant number of queries, writes of one date queued by an advisory lock, and the one place where a status change crosses over to `training_day` and the state of the body
"""
Database access for the workout of a date (`#325`).

**`training_day` follows the status and nothing else.** `done` writes patterns,
sets and the text, `skipped` raises the flag, and leaving either of them takes
back what it wrote. Every write names its values rather than adding to them, so
`done` sent twice is the same row.

**Writers of one date queue.** Each write reads the plan and then writes over
it, and a new date has no row for `FOR UPDATE` to hold, so the date is held by
an advisory lock, as `app.crud.entry.lock_day` does.
"""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import asdict
from datetime import date, timedelta

from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.daytime import now_utc, today_local
from app.core.locks import lock_key
from app.crud import day as day_crud
from app.crud import health as health_crud
from app.crud import training as training_crud
from app.health.workouts import activity_label
from app.models.training import (
    WORKOUT_ACCEPTED,
    WORKOUT_DONE,
    WORKOUT_SKIPPED,
    WorkoutPlan,
)
from app.schemas.workout_plan import WorkoutContent
from app.training.gates import CATALOGUE, Exercise, Suggestion
from app.training.state import TrainingSnapshot
from app.training.workout import (
    HealthReading,
    PastWorkout,
    WorkoutFacts,
    training_fact,
)

__all__ = [
    "allowed_exercises",
    "gather_facts",
    "get_plan",
    "hold_plan",
    "save_plan",
    "set_progress",
    "set_status",
]

# How far back «обычно» and «прошлые тренировки» look.
WINDOW_DAYS = 7
AVERAGE_DIGITS = 1

SLEEP_KEY = "sleep"
RESTING_KEY = "resting_hr"


async def get_plan(db: AsyncSession, on: date) -> WorkoutPlan | None:
    """The workout of `on`, or None when the date has none."""
    result = await db.execute(select(WorkoutPlan).where(WorkoutPlan.day_date == on))
    return result.scalar_one_or_none()


async def hold_plan(db: AsyncSession, on: date) -> WorkoutPlan | None:
    """
    The workout of `on` as last committed, held until the transaction ends.

    The row is read again over a copy the session may already have: between a
    first read and this one the model was thinking, and the person could have
    accepted another plan.
    """
    key = lock_key(f"workout_plan:{on.isoformat()}")
    await db.execute(text("SELECT pg_advisory_xact_lock(:key)"), {"key": key})
    result = await db.execute(
        select(WorkoutPlan)
        .where(WorkoutPlan.day_date == on)
        .execution_options(populate_existing=True)
    )
    return result.scalar_one_or_none()


def allowed_exercises(offer: Suggestion) -> tuple[Exercise, ...]:
    """The movements of the offer with their patterns."""
    offered = set(offer.exercises)
    return tuple(one for one in CATALOGUE if one.name in offered)


def _reading(days: health_crud.MetricDays, latest_from: date) -> HealthReading:
    """
    The latest value not older than `latest_from`, against the days before it.

    Without a fresh value every day of the window is «before»: the average is
    still worth telling, and the missing value is said to be missing.
    """
    latest = max((day for day in days.by_day if day >= latest_from), default=None)
    earlier = [value for day, value in days.by_day.items() if day != latest]
    return HealthReading(
        key=days.spec.key,
        unit=days.unit,
        on=latest,
        value=None if latest is None else round(days.by_day[latest], AVERAGE_DIGITS),
        average=round(sum(earlier) / len(earlier), AVERAGE_DIGITS) if earlier else None,
        average_days=len(earlier),
    )


async def gather_facts(
    db: AsyncSession,
    on: date,
    snapshot: TrainingSnapshot,
    offer: Suggestion,
    *,
    wish: str | None,
    minutes: int | None,
) -> WorkoutFacts:
    """
    The numbers a proposal for `on` is written from.

    The night is the one that ended on `on` and no other: «прошлая ночь» of
    three days ago is not a reason to train lighter today. The resting heart
    rate arrives late, so its latest day in the window counts, with its date.
    """
    since = on - timedelta(days=WINDOW_DAYS)
    metrics = {
        one.spec.key: one
        for one in await health_crud.metric_days(
            db, (SLEEP_KEY, RESTING_KEY), since, on
        )
    }
    workouts = await health_crud.workouts_between(db, since, on)
    return WorkoutFacts(
        on=on,
        window_days=WINDOW_DAYS,
        sleep=_reading(metrics[SLEEP_KEY], on),
        resting_hr=_reading(metrics[RESTING_KEY], since),
        workouts=tuple(
            PastWorkout(
                on=one.local_date,
                label=activity_label(one.activity_type),
                minutes=one.duration_min,
                distance_m=one.distance_m,
                avg_heart_rate=one.avg_heart_rate,
            )
            for one in workouts
        ),
        week_sets=snapshot.week_sets,
        rir=offer.rir,
        volume_factor=offer.volume_factor,
        allowed=allowed_exercises(offer),
        wish=wish,
        minutes=minutes,
    )


async def _move(db: AsyncSession, plan: WorkoutPlan, status: str) -> None:
    """
    Give the plan its new status and make the training of the day agree with it.

    Leaving `done` takes back what `done` wrote. Otherwise a day marked done by
    mistake and then skipped would be a skipped day with sets in the weekly
    volume. Only the plan's own three fields are taken back, and only when the
    plan wrote them: a morning run recorded by `/day-close` is not this module's.
    """
    left = plan.status
    plan.status = status
    if not {left, status} & {WORKOUT_DONE, WORKOUT_SKIPPED}:
        return
    if status == WORKOUT_DONE:
        fact = training_fact(plan.title, plan.exercises)
        await training_crud.upsert_training_day(
            db,
            plan.day_date,
            patterns=fact.patterns,
            sets=fact.sets,
            done_md=fact.done_md,
            skipped=False,
        )
    else:
        day = await training_crud.upsert_training_day(
            db, plan.day_date, skipped=status == WORKOUT_SKIPPED
        )
        if left == WORKOUT_DONE:
            day.patterns, day.sets, day.done_md = [], {}, None
            await db.flush()
    await training_crud.recompute_state(db, today_local())


async def _stamp(db: AsyncSession, plan: WorkoutPlan) -> WorkoutPlan:
    """
    Date the write on the plan and on its day, and flush both.

    A value and not the database's `now()`: the answer reads `updated_at` back.
    """
    plan.updated_at = now_utc()
    day = await day_crud.ensure_day(db, plan.day_date)
    await day_crud.touch_day(db, day, opened=False)
    return plan


async def save_plan(
    db: AsyncSession,
    on: date,
    held: WorkoutPlan | None,
    content: WorkoutContent,
    offer: Suggestion,
    *,
    status: str,
    source: str,
) -> WorkoutPlan:
    """
    Write `content` as the workout of `on`, over the one `hold_plan` returned.

    Sets already done survive a person's edit by the name of the movement,
    capped by its new number of sets: swapping one movement in the middle of a
    training must not untick the others. A new proposal starts from zero.
    """
    await day_crud.ensure_day(db, on)
    done: dict[str, list[int]] = {}
    for one in held.exercises if held and status == WORKOUT_ACCEPTED else ():
        done.setdefault(one["name"], []).append(one["done_sets"])

    plan = held or WorkoutPlan(day_date=on)
    if held is None:
        db.add(plan)
    plan.source = source
    plan.title = content.title
    plan.minutes = content.minutes
    plan.why = content.why
    plan.rir = offer.rir
    plan.volume_factor = offer.volume_factor
    plan.excluded = [asdict(one) for one in offer.excluded]
    plan.gates = [asdict(one) for one in offer.gates]
    plan.exercises = [
        {
            **one.model_dump(),
            "done_sets": min(done[one.name].pop(0), one.sets)
            if done.get(one.name)
            else 0,
        }
        for one in content.exercises
    ]
    await _move(db, plan, status)
    return await _stamp(db, plan)


async def set_status(db: AsyncSession, plan: WorkoutPlan, status: str) -> WorkoutPlan:
    """Accept, finish or skip the plan; repeating a status changes nothing more."""
    await _move(db, plan, status)
    return await _stamp(db, plan)


async def set_progress(
    db: AsyncSession, plan: WorkoutPlan, done_sets: Sequence[int]
) -> WorkoutPlan:
    """
    Record the sets done, one number per movement of the plan.

    A plan already `done` corrects the training of the day with it: the day was
    counted from these very numbers.
    """
    plan.exercises = [
        {**one, "done_sets": count} for one, count in zip(plan.exercises, done_sets)
    ]
    if plan.status == WORKOUT_DONE:
        await _move(db, plan, WORKOUT_DONE)
    return await _stamp(db, plan)
