# [review:need-review] PHASE-03/325
# summary: the model half of the workout of a date — the prompt rendered from WorkoutFacts (numbers, allowed names, «данных нет» where there is nothing), and the answer checked against the same allowed names in code; fewer than two movements left is an error, and so it is when a complaint opened meanwhile takes them out
"""
A workout proposed by the model (`#325`).

**The gates decide in code, twice.** The prompt lists only the movements
`app.training.gates` left open, and the answer is filtered by the same list: a
model that ignores the instruction changes nothing. The pattern of a movement is
taken from the catalogue and is not asked for.

**The model is not told what is closed or why.** A complaint is a symptom, and
the docstring of `BodyComplaint` keeps it out of any prompt. `WorkoutFacts` has
no field for it, so this module could not mention one.

**One call, no repair pass.** The person is waiting at the screen and the button
is still there; a second call would double the wait to save one tap.
"""

from __future__ import annotations

from collections.abc import Sequence

from pydantic import BaseModel, ConfigDict, Field

from app.llm.client import LLMClient
from app.llm.health_format import average_basis, health_value
from app.llm.plan_flow import PlanError, parse_json_plan
from app.schemas.workout_plan import (
    MAX_EXERCISES,
    MAX_PLAN_MINUTES,
    MAX_TEXT_LENGTH,
    Movement,
    PlainText,
    WorkoutContent,
    WorkoutExerciseIn,
)
from app.training.gates import Exercise, normal_name
from app.training.workout import HealthReading, PastWorkout, WorkoutFacts

__all__ = [
    "WorkoutPlanError",
    "build_workout_prompt",
    "propose_workout",
    "still_allowed",
]

# One movement is an exercise, not a training.
MIN_EXERCISES = 2
METERS_PER_KM = 1000
NO_DATA = "данных нет"

WORKOUT_PLAN_PROMPT = """\
Ты составляешь тренировку на один день для личного трекера. Тебе дают цифры о
сне, пульсе покоя и прошлых тренировках и список разрешённых движений.

Верни ТОЛЬКО JSON-объект, без текста вокруг и без markdown:
{
  "title": "<короткое название: «Верх и кор»>",
  "minutes": <длительность всей тренировки в минутах, целое число>,
  "why": "<1-3 предложения: почему сегодня именно так, с цифрами из данных>",
  "exercises": [
    {
      "name": "<название из списка разрешённых, дословно>",
      "sets": <число подходов, 1-10>,
      "reps": "<«6-8», «30 сек», «20 мин»>",
      "weight_kg": <число или null>,
      "note": "<короткая подсказка по технике или null>"
    }
  ]
}

Правила:
- Бери движения только из списка «Разрешённые движения». Любое другое название
  будет выброшено. Не повторяй одно движение дважды.
- Дай от 3 до 7 движений. Бег и кардио — это один подход, время пиши в reps.
- Запас до отказа и множитель объёма уже решены. Множитель 1 — обычный объём,
  0.7 — на 30% меньше подходов; пиши подходы уже с его учётом.
- Паттерн, который набрал за неделю много подходов, уступает место другому.
- Короткий сон или пульс покоя выше обычного — тренировка легче и короче.
- Опирайся только на цифры из данных. Где написано «данных нет», не делай
  выводов и ничего не выдумывай.
- Рабочих весов человека в данных нет: weight_kg — null, если он не назвал вес сам.
- Не ставь диагнозов и не объясняй цифры болезнями."""


class WorkoutPlanError(PlanError):
    """The answer did not parse, or too few allowed movements were left in it."""


class _DraftMovement(Movement):
    """One movement as the model writes it: `"reps": 8` is an ordinary slip."""

    model_config = ConfigDict(str_strip_whitespace=True, coerce_numbers_to_str=True)


class _Draft(BaseModel):
    """The answer of the model before the allowed names are applied to it."""

    model_config = ConfigDict(str_strip_whitespace=True)

    title: PlainText = Field(min_length=1, max_length=MAX_TEXT_LENGTH)
    minutes: int = Field(ge=1, le=MAX_PLAN_MINUTES)
    why: PlainText | None = Field(default=None, max_length=MAX_TEXT_LENGTH)
    exercises: list[_DraftMovement] = Field(max_length=MAX_EXERCISES)


def _reading(name: str, reading: HealthReading, window_days: int) -> str:
    """The latest value and the average it is compared with, or «данных нет»."""
    latest = (
        NO_DATA
        if reading.value is None
        else f"{health_value(reading.key, reading.unit, reading.value)} ({reading.on})"
    )
    if reading.average is None:
        return f"{name}: {latest}. Среднее до этого: {NO_DATA}."
    return (
        f"{name}: {latest}. Среднее до этого: "
        f"{health_value(reading.key, reading.unit, reading.average)}, "
        f"{average_basis(reading.average_days, window_days)}"
    )


def _workout_line(workout: PastWorkout) -> str:
    parts = [f"{round(workout.minutes)} мин"]
    if workout.distance_m:
        parts.append(f"{workout.distance_m / METERS_PER_KM:.1f} км")
    if workout.avg_heart_rate:
        parts.append(f"средний пульс {round(workout.avg_heart_rate)} уд/мин")
    return f"- {workout.on}: {workout.label}, {', '.join(parts)}"


def _workout_lines(workouts: Sequence[PastWorkout], window_days: int) -> list[str]:
    title = f"Тренировки за последние {window_days} дн."
    if not workouts:
        return [f"{title}: {NO_DATA}."]
    return [f"{title}:", *(_workout_line(one) for one in workouts)]


def _fact_lines(facts: WorkoutFacts) -> list[str]:
    week = ", ".join(f"{pattern}: {sets}" for pattern, sets in facts.week_sets.items())
    minutes = "выбери сам" if facts.minutes is None else f"{facts.minutes} мин"
    lines = [
        f"День: {facts.on}.",
        _reading("Сон прошлой ночи", facts.sleep, facts.window_days),
        _reading("Пульс покоя", facts.resting_hr, facts.window_days),
        *_workout_lines(facts.workouts, facts.window_days),
        f"Подходы за неделю с понедельника: {week or NO_DATA}.",
        f"Запас до отказа: {facts.rir}. Множитель объёма: {facts.volume_factor:g}.",
        f"Время на тренировку: {minutes}.",
    ]
    if facts.wish:
        # On one line: a line break in it would pose as another line of the data.
        lines.append(f"Пожелание человека: {' '.join(facts.wish.split())}")
    return lines


def build_workout_prompt(facts: WorkoutFacts) -> str:
    """The instruction, the numbers and the movements the gates left open."""
    allowed = [f"- {one.name} ({one.pattern})" for one in facts.allowed]
    return "\n".join(
        [
            WORKOUT_PLAN_PROMPT,
            "\nДанные:",
            *_fact_lines(facts),
            "\nРазрешённые движения:",
            *allowed,
        ]
    )


def _allowed_only(
    movements: Sequence[Movement], allowed: Sequence[Exercise]
) -> list[WorkoutExerciseIn]:
    """
    The movements the gates left open, each once, spelled as the catalogue does.

    Fewer than `MIN_EXERCISES` of them are not a training: `WorkoutPlanError`.
    """
    known = {normal_name(one.name): one for one in allowed}
    kept: dict[str, WorkoutExerciseIn] = {}
    for movement in movements:
        exercise = known.get(normal_name(movement.name))
        if exercise is None or exercise.name in kept:
            continue
        kept[exercise.name] = WorkoutExerciseIn.model_validate(
            {
                **movement.model_dump(),
                "name": exercise.name,
                "pattern": exercise.pattern,
            }
        )
    if len(kept) < MIN_EXERCISES:
        raise WorkoutPlanError("too few allowed movements in the answer")
    return list(kept.values())


def still_allowed(
    content: WorkoutContent, allowed: Sequence[Exercise]
) -> WorkoutContent:
    """
    The proposal without the movements that closed while it was being written.

    The model thinks for up to two minutes, and a complaint opened meanwhile is
    exactly the one the plan must obey. Raises as `propose_workout` does.
    """
    return content.model_copy(
        update={"exercises": _allowed_only(content.exercises, allowed)}
    )


async def propose_workout(llm: LLMClient, facts: WorkoutFacts) -> WorkoutContent:
    """
    A workout for `facts.on` made of allowed movements only.

    `LLMError` from the client is the caller's; so is `WorkoutPlanError`, raised
    when the answer does not parse or keeps fewer than `MIN_EXERCISES` allowed
    movements. The error text can quote the answer and must not be logged.
    """
    draft = parse_json_plan(
        await llm.generate(build_workout_prompt(facts)), _Draft, WorkoutPlanError
    )
    return WorkoutContent(
        title=draft.title,
        minutes=draft.minutes,
        why=draft.why or "",
        exercises=_allowed_only(draft.exercises, facts.allowed),
    )
