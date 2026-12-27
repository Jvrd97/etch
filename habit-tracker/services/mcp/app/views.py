# [review:need-review] PHASE-03/326
# summary: everything a tool may answer with — one model per answer, each naming its fields one by one; what the backend sends beyond them is dropped, free text goes through clean_text, numbers of a dose are blanked
"""
The boundary of what leaves.

The models are allowlists: `extra="ignore"` drops whatever is not named here, so
a field the backend gains tomorrow stays inside until somebody adds it to this
file. Deliberately absent: the notebook of the day, every `note`, the prose of
the итог, supplements, `lede`/`why_md`/`plan_md` and the reasons of the training
gates, which are worded around a body complaint.

Names are those of the backend, so an answer can be matched with its API.
"""

from __future__ import annotations

from collections.abc import Iterator
from datetime import date, datetime
from typing import Annotated, Any
from uuid import UUID

from pydantic import (
    AfterValidator,
    BaseModel,
    BeforeValidator,
    ConfigDict,
    Field,
    model_validator,
)

from app.backend import read
from app.text import HIDDEN_DOSE, clean_text, is_shown_unit

OwnerText = Annotated[str, AfterValidator(clean_text)]

HEALTH_METRICS = frozenset(
    f"HKQuantityTypeIdentifier{name}"
    for name in (
        "StepCount",
        "DistanceWalkingRunning",
        "FlightsClimbed",
        "ActiveEnergyBurned",
        "AppleExerciseTime",
        "HeartRate",
        "RestingHeartRate",
        "WalkingHeartRateAverage",
        "HeartRateVariabilitySDNN",
        "RespiratoryRate",
        "OxygenSaturation",
        "VO2Max",
        "BodyMass",
    )
)

# The backend words a gate around the complaint or the numbers behind it. The
# sentence stays there; a code from this list is explained here.
GATE_MEANING = {
    "complaint": "упражнение нагружает место, на которое есть открытая жалоба",
    "complaint_unknown": "есть открытая жалоба, но её область не распознана и "
    "упражнения из-за неё не сняты: человеку стоит проверить план самому",
    "heavy_48h": "эта группа мышц тяжело работала меньше 48 часов назад",
    "near_failure": "прошлая тренировка была близко к отказу",
    "week_volume": "недельный объём для этой группы уже набран",
    "return_after_skips": "возвращение после пропусков, нагрузка снижена",
}
OTHER_GATE = "other"
OTHER_GATE_MEANING = "ограничение, о котором этот сервис не знает"


class View(BaseModel):
    model_config = ConfigDict(extra="ignore", hide_input_in_errors=True)


# --- the day -----------------------------------------------------------------


class DayHead(View):
    date: date
    kind: str


class PlanItem(View):
    id: UUID
    code: OwnerText | None
    kind: str
    rigidity: str
    text_plain: OwnerText
    starts_at: datetime | None
    ends_at: datetime | None
    state: str | None = Field(
        None, description="done, failed, skipped или null, если отметки нет"
    )
    children: list[PlanItem]


class PlanSection(View):
    title: OwnerText | None
    kind: str
    items: list[PlanItem]


class DayPlan(View):
    title: OwnerText | None
    status: str
    sections: list[PlanSection]

    def every_item(self) -> Iterator[PlanItem]:
        queue = [item for section in self.sections for item in section.items]
        while queue:
            item = queue.pop()
            queue.extend(item.children)
            yield item


class TaskCounts(View):
    planned: int
    done: int
    failed: int
    skipped: int
    pending: int


class Anchor(View):
    kind: str
    title: OwnerText
    state: str | None
    required_today: bool


class Anchors(View):
    done: int
    total: int
    anchors: list[Anchor]


class DayTraining(View):
    patterns: list[str]
    skipped: bool
    outdoor_done: bool | None


class DaySummary(View):
    closed: bool
    verdict: str | None
    anchors_done: int | None
    anchors_total: int | None
    tasks_done: int | None
    tasks_total: int | None
    streak_after: int | None


class DayWork(View):
    work_minutes: int | None
    running: bool


class DayView(View):
    day: DayHead
    plan: DayPlan | None
    task_counts: TaskCounts | None
    anchors: Anchors | None
    training: DayTraining | None
    summary: DaySummary | None
    work: DayWork | None


class ItemMark(BaseModel):
    """One mark as the backend sends it; the note never goes into a view."""

    model_config = ConfigDict(extra="ignore", hide_input_in_errors=True)

    item_id: UUID
    state: str | None
    note: str | None


class DayMarks(View):
    marks: list[ItemMark]

    def note_of(self, item_id: UUID) -> str | None:
        return next((one.note for one in self.marks if one.item_id == item_id), None)


def day_view(raw: Any) -> DayView:
    day = read(DayView, raw)
    states = {mark.item_id: mark.state for mark in read(DayMarks, raw).marks}
    if day.plan is not None:
        for item in day.plan.every_item():
            item.state = states.get(item.id)
    return day


# --- the week ----------------------------------------------------------------


class WeekWindow(View):
    iso_code: str
    starts_on: date
    ends_on: date
    is_complete: bool
    counted_days: int


class WeekTotals(View):
    won_days: int
    lost_days: int
    tasks_done: int
    tasks_total: int
    plan_pct: int | None
    anchors_done: int
    anchors_total: int
    work_minutes: int | None
    day_streak_end: int | None


class WeekDelta(View):
    won_days: int | None
    tasks_done: int | None
    plan_pct: int | None
    work_minutes: int | None


class WeekDay(View):
    date: date
    counted: bool
    verdict: str | None
    tasks_done: int | None
    tasks_total: int | None
    plan_pct: int | None
    work_minutes: int | None


class WeekRole(View):
    title: OwnerText
    minutes: int
    share_pct: int | None
    target_share_pct: int | None
    delta_minutes: int | None


class WeekCategory(View):
    name: OwnerText
    minutes: int
    delta_minutes: int | None
    entry_days: int


class WeekHabit(View):
    name: OwnerText
    current_streak: int
    relapses: int


class WeekHealth(View):
    name: OwnerText
    unit: str | None
    available: bool
    avg_per_day: float | None
    delta_avg_per_day: float | None
    days_with_data: int


class WeekView(View):
    window: WeekWindow
    totals: WeekTotals
    delta: WeekDelta | None
    is_won: bool | None
    verdict_line: OwnerText
    days: list[WeekDay]
    best_day: date | None
    worst_day: date | None
    roles: list[WeekRole]
    categories: list[WeekCategory]
    habit_streaks: list[WeekHabit]
    health: list[WeekHealth]


# --- habits ------------------------------------------------------------------


class HabitButton(View):
    quick_mark_id: int
    label: OwnerText
    kind: str
    step: float | None
    unit_label: OwnerText | None
    today_total: float | None
    done: bool
    planned: bool

    @model_validator(mode="after")
    def _without_a_dose(self) -> HabitButton:
        """
        «400» beside «Магний» is a dose with or without its unit.

        A number therefore leaves only with a unit that is listed as harmless; a
        list of dose units would miss the one the owner made up.
        """
        is_dose = HIDDEN_DOSE in self.label
        if is_dose or not self.unit_label or not is_shown_unit(self.unit_label):
            self.step = self.unit_label = self.today_total = None
        return self


class HabitStreak(View):
    category: OwnerText
    streak_mode: str
    current_streak: int
    best_streak: int
    last_relapse_date: date | None


class HabitsView(View):
    buttons: list[HabitButton]
    streaks: list[HabitStreak]


def habits_view(marks: Any, streaks: list[Any], categories: Any) -> HabitsView:
    """Three directories of the backend as one answer, streaks named by category."""
    names = {row["id"]: row["name"] for row in categories}
    return read(
        HabitsView,
        {
            "buttons": [{**row, "quick_mark_id": row["id"]} for row in marks],
            "streaks": [
                {**row, "category": names[row["category_id"]]}
                for row in streaks
                if row["category_id"] in names
            ],
        },
    )


# --- health ------------------------------------------------------------------


class MetricDay(View):
    date: date
    value: float


class MetricBaseline(View):
    mean: float
    deviation: float | None
    outside_typical: bool | None


class Metric(View):
    display_name: str
    canonical_unit: str
    days: list[MetricDay]
    baseline: MetricBaseline | None


class Night(View):
    date: date
    bedtime: datetime | None
    wake_time: datetime | None
    asleep_min: float | None
    awake_min: float | None
    core_min: float | None
    deep_min: float | None
    rem_min: float | None


class DoneWorkout(View):
    activity_label: str
    date: date
    start: datetime
    duration_min: float
    energy_kcal: float | None
    distance_m: float | None
    avg_heart_rate: float | None
    max_heart_rate: float | None


class HealthView(View):
    metrics: list[Metric]
    nights: list[Night]
    workouts: list[DoneWorkout]


def health_view(metrics: Any, sleep: Any, workouts: Any) -> HealthView:
    """The listed metrics that have at least one value, the nights and the workouts."""
    listed = [
        row
        for row in metrics["metrics"]
        if row["identifier"] in HEALTH_METRICS and row["days"]
    ]
    return read(HealthView, {"metrics": listed, **sleep, **workouts})


# --- the summary -------------------------------------------------------------


class HealthScore(View):
    value: int | None
    label: str | None


class HabitScore(View):
    value: int | None
    done: int | None
    total: int | None


class ChallengeScore(View):
    done: int | None
    total: int | None


class Scores(View):
    health: HealthScore | None
    habits: HabitScore | None
    challenges: ChallengeScore | None


class SummaryStreak(View):
    name: OwnerText
    kind: str
    current: int
    best: int


class SummaryFigure(View):
    label: str
    value: float | None
    unit: str | None
    baseline_delta: float | None


class SummaryBest(View):
    label: str
    value: float
    unit: str | None
    date: date
    is_record: bool


class WorkoutWeek(View):
    week_start: date
    count: int
    minutes: float


class WorkoutWeeks(View):
    weeks: list[WorkoutWeek]
    total: int | None
    delta_vs_previous: int | None


class SummaryView(View):
    period: str
    date_from: date
    date_to: date
    scores: Scores
    streaks: list[SummaryStreak]
    health: list[SummaryFigure]
    bests: list[SummaryBest]
    workouts: WorkoutWeeks | None
    insight: OwnerText | None


def summary_view(raw: Any) -> SummaryView:
    def listed(rows: Any) -> list[Any]:
        return [row for row in rows if row["identifier"] in HEALTH_METRICS]

    return read(
        SummaryView,
        {
            **raw,
            "date_from": raw["from"],
            "date_to": raw["to"],
            "health": listed(raw["health"]),
            "bests": listed(raw["bests"]),
            "insight": (raw.get("insight") or {}).get("text"),
        },
    )


# --- the workout plan --------------------------------------------------------


def _known_gate(code: Any) -> Any:
    return code if code in GATE_MEANING else OTHER_GATE


GateCode = Annotated[str, BeforeValidator(_known_gate)]


class Gate(View):
    code: GateCode
    meaning: str = ""

    @model_validator(mode="after")
    def _explained(self) -> Gate:
        self.meaning = GATE_MEANING.get(self.code, OTHER_GATE_MEANING)
        return self


class Exercise(View):
    name: OwnerText
    pattern: str
    sets: int
    reps: OwnerText
    weight_kg: float | None
    done_sets: int


class Excluded(View):
    exercise: OwnerText
    gate: GateCode


class WorkoutPlan(View):
    date: date
    status: str
    source: str
    title: OwnerText
    minutes: int
    why: OwnerText
    rir: OwnerText
    volume_factor: float
    exercises: list[Exercise]
    excluded: list[Excluded]
    gates: list[Gate]


class AllowedExercise(View):
    name: OwnerText
    pattern: str


class WorkoutView(View):
    date: date
    plan: WorkoutPlan | None
    allowed_exercises: list[AllowedExercise]


# --- answers of the writes ---------------------------------------------------


class MarkView(View):
    event_id: int = Field(description="Нужен, чтобы отменить отметку")
    quick_mark_id: int
    entry_date: date
    done: bool
    replayed: bool = Field(description="Ключ уже был: новой записи не появилось")


class UndoView(View):
    event_id: int
    quick_mark_id: int
    entry_date: date
    done: bool


class PlanMarkView(View):
    date: date
    item_id: UUID
    state: str
