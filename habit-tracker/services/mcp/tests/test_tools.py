# [review:need-review] PHASE-03/326
# summary: the contract of every tool over the real endpoint — the exact set and its hints, what each asks of the backend, what each answers, and what never comes out: the notebook, notes, complaints, doses and the backend's own words
from __future__ import annotations

import json
from collections.abc import AsyncIterator, Callable
from dataclasses import dataclass
from typing import Any
from uuid import uuid4

import httpx2
import pytest

from app.config import Settings
from app.text import HIDDEN_DOSE
from app.tools import MAX_HEALTH_DAYS
from tests import payloads
from tests.fake_backend import FakeBackend
from tests.flow import rpc, sign_in

DAY = payloads.TODAY


@dataclass
class Etch:
    """A signed-in client: call a tool, get its data or its refusal."""

    http: httpx2.AsyncClient
    token: str

    async def raw(self, tool: str, **arguments: Any) -> dict[str, Any]:
        params = {"name": tool, "arguments": arguments}
        return await rpc(self.http, self.token, "tools/call", params)

    async def ok(self, tool: str, **arguments: Any) -> dict[str, Any]:
        result = await self.raw(tool, **arguments)
        assert not result.get("isError"), result
        # Clients that ignore structured output read the text: both must agree.
        assert json.loads(result["content"][0]["text"]) == result["structuredContent"]
        data: dict[str, Any] = result["structuredContent"]
        return data

    async def refused(self, tool: str, **arguments: Any) -> str:
        result = await self.raw(tool, **arguments)
        assert result["isError"], result
        return str(result["content"][0]["text"])


@pytest.fixture
async def etch(client: httpx2.AsyncClient) -> AsyncIterator[Etch]:
    yield Etch(client, (await sign_in(client)).access)


READS: dict[str, dict[str, Any]] = {
    "etch_today": {},
    "etch_day": {"date": DAY},
    "etch_week": {},
    "etch_habits": {},
    "etch_health": {"date_from": "2026-12-21", "date_to": DAY},
    "etch_summary": {"period": "week"},
    "etch_workout_get": {"date": DAY},
}
EXERCISE = {"name": "присед", "pattern": "legs", "sets": 3, "reps": "6-8"}
WRITES: dict[str, dict[str, Any]] = {
    "etch_mark_habit": {"quick_mark_id": 1, "idempotency_key": str(uuid4())},
    "etch_undo_mark": {"event_id": 100},
    "etch_mark_plan_item": {
        "date": DAY,
        "item_id": payloads.TASK_ID,
        "state": "failed",
    },
    "etch_workout_propose": {"date": DAY, "wish": "без бега", "minutes": 40},
    "etch_workout_set": {
        "date": DAY,
        "title": "Ноги",
        "minutes": 30,
        "exercises": [EXERCISE],
    },
    "etch_workout_status": {"date": DAY, "status": "done", "done_sets": [3]},
}
# What #325 answers when an open complaint closes a movement: it names the area.
CLOSED_BY_COMPLAINT = (
    "открытая жалоба на область «плечо»: подтягивания нагружает её, "
    "вернётся после закрытия жалобы"
)


async def test_the_tools_and_their_hints(etch: Etch) -> None:
    tools = {
        tool["name"]: tool
        for tool in (await rpc(etch.http, etch.token, "tools/list", {}))["tools"]
    }

    assert set(tools) == {*READS, *WRITES}
    hints = {
        name: (
            tool["annotations"]["readOnlyHint"],
            tool["annotations"].get("destructiveHint"),
            tool["annotations"].get("idempotentHint"),
        )
        for name, tool in tools.items()
    }
    assert {hints[name] for name in READS} == {(True, False, True)}
    assert {name: hints[name] for name in WRITES} == {
        # Every one of them can replace or take back something that was there: a
        # `set_value` button overwrites the value of the day.
        "etch_mark_habit": (False, True, True),
        "etch_undo_mark": (False, True, True),
        "etch_mark_plan_item": (False, True, True),
        "etch_workout_propose": (False, True, False),
        "etch_workout_set": (False, True, True),
        "etch_workout_status": (False, True, True),
    }
    for tool in tools.values():
        assert tool["annotations"]["openWorldHint"] is False
        assert tool["title"] and tool["description"] and tool["outputSchema"]


async def test_no_tool_deletes(etch: Etch, backend: FakeBackend) -> None:
    await etch.ok("etch_mark_habit", **WRITES["etch_mark_habit"])
    for name, arguments in {**READS, **WRITES}.items():
        if name != "etch_mark_habit":
            await etch.ok(name, **arguments)

    assert {seen.method for seen in backend.seen} == {"GET", "POST", "PUT"}


@pytest.mark.parametrize("tool", [*READS, *WRITES])
async def test_nothing_private_comes_out(etch: Etch, tool: str) -> None:
    """The fake fills every private field; one search covers them all."""
    await etch.ok("etch_mark_habit", **WRITES["etch_mark_habit"])

    result = await etch.raw(tool, **{**READS, **WRITES}[tool])

    assert not result.get("isError"), result
    answer = json.dumps(result, ensure_ascii=False)
    for forbidden in (*payloads.FORBIDDEN_TEXTS, "notebook"):
        assert forbidden not in answer


@pytest.mark.parametrize(
    ("tool", "path"),
    [("etch_today", "/day"), ("etch_day", f"/day/{DAY}")],
)
async def test_the_day_is_its_plan_with_marks_and_the_verdict(
    etch: Etch, backend: FakeBackend, tool: str, path: str
) -> None:
    day = await etch.ok(tool, **READS[tool])

    assert [(seen.method, seen.path) for seen in backend.seen] == [("GET", path)]
    assert set(day) == {
        "day",
        "plan",
        "task_counts",
        "anchors",
        "training",
        "summary",
        "work",
    }
    assert day["day"] == {"date": DAY, "kind": "work"}
    (section,) = day["plan"]["sections"]
    task, pill = section["items"]
    assert set(task) == {
        "id",
        "code",
        "kind",
        "rigidity",
        "text_plain",
        "starts_at",
        "ends_at",
        "state",
        "children",
    }
    assert (task["text_plain"], task["state"]) == ("Собрать MCP-сервис", "done")
    assert task["children"][0]["text_plain"] == "Написать тест"
    assert pill["text_plain"] == f"Магний {HIDDEN_DOSE} перед сном"
    assert pill["state"] is None
    assert day["summary"]["verdict"] == "won"
    assert day["work"] == {"work_minutes": 120, "running": True}


async def test_a_day_without_a_plan_is_a_day(etch: Etch, backend: FakeBackend) -> None:
    empty = {
        **payloads.day(),
        "plan": None,
        "marks": [],
        "summary": None,
        "training": None,
        "anchors": None,
    }
    backend.answers["GET /day"] = (200, empty)

    day = await etch.ok("etch_today")

    assert day["plan"] is None
    assert day["summary"] is None


async def test_numbers_nobody_measured_are_null_not_an_error(
    etch: Etch, backend: FakeBackend
) -> None:
    """Every place where the schemas of the backend allow a null."""
    day, week, summary = payloads.day(), payloads.week(), payloads.summary()
    day["training"]["outdoor_done"] = None
    day["work"]["work_minutes"] = None
    week["totals"]["work_minutes"] = None
    summary["scores"]["habits"] = {"value": None, "done": None, "total": None}
    summary["scores"]["challenges"] = {"done": None, "total": None}
    summary["workouts"]["total"] = None
    backend.answers["GET /day"] = (200, day)
    backend.answers["GET /week-review"] = (200, week)
    backend.answers["GET /dashboard/summary"] = (200, summary)

    assert (await etch.ok("etch_today"))["work"]["work_minutes"] is None
    assert (await etch.ok("etch_week"))["totals"]["work_minutes"] is None
    scores = (await etch.ok("etch_summary", period="week"))["scores"]
    assert scores["habits"]["done"] is None


async def test_the_week(etch: Etch, backend: FakeBackend) -> None:
    week = await etch.ok("etch_week", iso_week="2026-W52")

    assert backend.seen[-1].path == "/week-review/2026-W52"
    assert week["window"]["iso_code"] == "2026-W52"
    assert week["totals"]["won_days"] == 4
    assert "supplements" not in week

    await etch.ok("etch_week")
    assert backend.seen[-1].path == "/week-review"
    assert "iso_week" in await etch.refused("etch_week", iso_week="../day")


async def test_habits_hide_the_numbers_of_a_dose(etch: Etch) -> None:
    habits = await etch.ok("etch_habits")

    buttons = {one["quick_mark_id"]: one for one in habits["buttons"]}
    assert buttons[1]["label"] == "Отжимания"
    assert (buttons[1]["step"], buttons[1]["unit_label"]) == (10, "раз")
    assert buttons[1]["today_total"] == 60
    # A dose unit, and a number nobody says the unit of.
    for number in (2, 3):
        assert buttons[number]["done"] is True
        for key in ("step", "unit_label", "today_total"):
            assert buttons[number][key] is None
    streaks = {one["category"]: one for one in habits["streaks"]}
    assert streaks["Сладкое"]["streak_mode"] == "avoid"
    assert streaks["Сладкое"]["last_relapse_date"] == "2026-12-20"


@pytest.mark.parametrize(
    ("label", "unit", "shown"),
    [
        ("Бег", "км", True),
        ("Стакан воды", "л", True),
        ("Омега", "шт", False),
        ("Омега", "капс.", False),
        ("Омега", "м\u200bг", False),
        ("Омега", "по 400 мг", False),
        ("Омега", "незнакомая единица", False),
        # The label already says how much one press is.
        ("Омега 400 мг", "раз", False),
    ],
)
async def test_a_button_number_leaves_only_with_a_unit_known_to_be_harmless(
    etch: Etch, backend: FakeBackend, label: str, unit: str, shown: bool
) -> None:
    row = {**payloads.quick_marks()[0], "label": label, "unit_label": unit}
    backend.answers["GET /quick-marks"] = (200, [row])

    (button,) = (await etch.ok("etch_habits"))["buttons"]

    assert (button["unit_label"] == unit) is shown
    assert (button["step"] is not None) is shown
    assert (button["today_total"] is not None) is shown
    assert "400" not in json.dumps(button)


async def test_the_code_of_a_plan_item_is_a_text_of_the_owner(
    etch: Etch, backend: FakeBackend
) -> None:
    day = payloads.day()
    day["plan"]["sections"][0]["items"][0]["code"] = "Магний 400\u200b мг"
    backend.answers["GET /day"] = (200, day)

    answer = await etch.ok("etch_today")

    task = answer["plan"]["sections"][0]["items"][0]
    assert task["code"] == f"Магний {HIDDEN_DOSE}"


async def test_habits_cost_the_same_calls_with_many_buttons(
    etch: Etch, backend: FakeBackend
) -> None:
    await etch.ok("etch_habits")
    few = len(backend.seen)
    backend.seen.clear()
    row = payloads.quick_marks()[0]
    many = [{**row, "id": number} for number in range(1, 200)]
    backend.answers["GET /quick-marks"] = (200, many)

    assert len((await etch.ok("etch_habits"))["buttons"]) == len(many)
    assert len(backend.seen) == few == 4


async def test_health_gives_the_listed_metrics_only(
    etch: Etch, backend: FakeBackend
) -> None:
    health = await etch.ok("etch_health", **READS["etch_health"])

    assert [one["display_name"] for one in health["metrics"]] == ["Шаги"]
    assert health["nights"][0]["asleep_min"] == 420
    assert health["workouts"][0]["activity_label"] == "Бег"
    for seen in backend.seen:
        assert seen.query == {"date_from": "2026-12-21", "date_to": DAY}


async def test_health_refuses_a_period_that_makes_no_sense(
    etch: Etch, backend: FakeBackend
) -> None:
    long = await etch.refused(
        "etch_health", date_from="2026-01-01", date_to="2026-12-27"
    )
    assert str(MAX_HEALTH_DAYS) in long
    await etch.refused("etch_health", date_from=DAY, date_to="2026-12-01")
    assert backend.seen == []


async def test_the_summary(etch: Etch, backend: FakeBackend) -> None:
    summary = await etch.ok("etch_summary", period="month")

    assert backend.seen[-1].query == {"period": "month"}
    assert (summary["date_from"], summary["date_to"]) == ("2026-12-21", DAY)
    assert summary["scores"]["health"]["value"] == 82
    assert HIDDEN_DOSE in summary["insight"]


async def test_a_gate_is_told_by_its_code_not_by_the_complaint(etch: Etch) -> None:
    workout = await etch.ok("etch_workout_get", date=DAY)

    plan = workout["plan"]
    assert plan["exercises"][0]["name"] == "присед"
    assert plan["gates"][0]["code"] == "complaint"
    assert plan["gates"][0]["meaning"]
    assert plan["excluded"][0]["exercise"] == "подтягивания"
    assert workout["allowed_exercises"] == [{"name": "присед", "pattern": "legs"}]


async def test_a_complaint_nobody_recognised_asks_the_person_to_look(
    etch: Etch, backend: FakeBackend
) -> None:
    """Nothing was taken out of the plan because of it, and that must be said."""
    unknown = {"code": "complaint_unknown", "reason": payloads.LEAK}
    backend.plan = payloads.workout_plan(gates=[unknown])

    (gate,) = (await etch.ok("etch_workout_get", date=DAY))["plan"]["gates"]

    assert gate["code"] == "complaint_unknown"
    assert "проверить план" in gate["meaning"]


async def test_a_day_without_a_workout(etch: Etch, backend: FakeBackend) -> None:
    backend.plan = None

    assert (await etch.ok("etch_workout_get", date=DAY))["plan"] is None


async def test_a_habit_is_marked_once_per_key(etch: Etch, backend: FakeBackend) -> None:
    key = str(uuid4())
    call = {"quick_mark_id": 1, "idempotency_key": key, "value": 12}

    first = await etch.ok("etch_mark_habit", **call)
    again = await etch.ok("etch_mark_habit", **call)

    assert first["event_id"] == again["event_id"]
    assert (first["replayed"], again["replayed"]) == (False, True)
    sent = backend.writes[0]
    assert sent.path == "/quick-marks/1/events"
    assert sent.headers["idempotency-key"] == f"mcp-{key}"
    assert sent.body == {"value": 12, "source": "agent"}


@pytest.mark.parametrize(
    "broken",
    [
        {"idempotency_key": None},
        {"idempotency_key": "again"},
        # Zero takes a tick off: that is not a mark.
        {"value": 0},
        {"value": -5},
        {"occurred_at": "2026-12-27T08:00:00"},
    ],
)
async def test_a_careless_mark_never_reaches_the_backend(
    etch: Etch, backend: FakeBackend, broken: dict[str, Any]
) -> None:
    call = {"quick_mark_id": 1, "idempotency_key": str(uuid4()), **broken}

    await etch.refused(
        "etch_mark_habit", **{k: v for k, v in call.items() if v is not None}
    )

    assert backend.seen == []


async def test_only_the_last_own_mark_can_be_taken_back(
    etch: Etch, backend: FakeBackend
) -> None:
    first, last = [
        (
            await etch.ok(
                "etch_mark_habit", quick_mark_id=1, idempotency_key=str(uuid4())
            )
        )["event_id"]
        for _ in range(2)
    ]
    backend.seen.clear()

    # Somebody else's press, and an own one that is not the last.
    for event_id in (999, first):
        await etch.refused("etch_undo_mark", event_id=event_id)
    assert backend.seen == []

    undone = await etch.ok("etch_undo_mark", event_id=last)
    assert undone["event_id"] == last
    assert backend.writes[-1].path == f"/quick-marks/events/{last}/undo"
    await etch.refused("etch_undo_mark", event_id=last)


async def test_a_repeated_key_does_not_revive_a_mark_taken_back(etch: Etch) -> None:
    """The backend answers a known key with the old event, undone or not."""
    earlier, taken_back = str(uuid4()), str(uuid4())
    marks = {
        key: (await etch.ok("etch_mark_habit", quick_mark_id=1, idempotency_key=key))[
            "event_id"
        ]
        for key in (earlier, taken_back)
    }
    await etch.ok("etch_undo_mark", event_id=marks[taken_back])

    again = await etch.ok(
        "etch_mark_habit", quick_mark_id=1, idempotency_key=taken_back
    )

    assert (again["event_id"], again["replayed"]) == (marks[taken_back], True)
    await etch.refused("etch_undo_mark", event_id=marks[taken_back])
    await etch.ok("etch_undo_mark", event_id=marks[earlier])


async def test_marking_a_plan_item_keeps_the_note_of_the_owner(
    etch: Etch, backend: FakeBackend
) -> None:
    """The backend replaces the note with whatever the request carries."""
    marked = await etch.ok("etch_mark_plan_item", **WRITES["etch_mark_plan_item"])

    assert marked == {"date": DAY, "item_id": payloads.TASK_ID, "state": "failed"}
    (sent,) = backend.writes
    assert (sent.method, sent.path) == ("PUT", f"/day/{DAY}/marks/{payloads.TASK_ID}")
    assert sent.body == {
        "state": "failed",
        "note": payloads.day()["marks"][0]["note"],
        "source": "agent",
    }


async def test_a_plan_item_state_is_one_of_three(
    etch: Etch, backend: FakeBackend
) -> None:
    for state in (None, "", "deleted"):
        await etch.refused(
            "etch_mark_plan_item", date=DAY, item_id=payloads.TASK_ID, state=state
        )
    assert backend.seen == []


async def test_a_workout_is_proposed_set_and_closed(
    etch: Etch, backend: FakeBackend
) -> None:
    await etch.ok("etch_workout_propose", **WRITES["etch_workout_propose"])
    await etch.ok("etch_workout_set", **WRITES["etch_workout_set"])
    closed = await etch.ok("etch_workout_status", **WRITES["etch_workout_status"])

    assert closed["status"] == "done"
    propose, put, progress, status = backend.writes
    assert propose.path == f"/training/plan/{DAY}/propose"
    assert propose.body == {"wish": "без бега", "minutes": 40}
    assert (put.method, put.path) == ("PUT", f"/training/plan/{DAY}")
    assert put.body == {
        "title": "Ноги",
        "minutes": 30,
        "why": "",
        "source": "mcp",
        "exercises": [{**EXERCISE, "weight_kg": None, "note": None}],
    }
    assert progress.body == {"done_sets": [3]}
    assert status.path == f"/training/plan/{DAY}/status"
    assert status.body == {"status": "done"}


@pytest.fixture
def two_exercises(backend: FakeBackend) -> FakeBackend:
    (squat,) = payloads.workout_plan()["exercises"]
    plank = {**squat, "name": "планка", "pattern": "core", "sets": 2, "reps": "30 сек"}
    backend.plan = payloads.workout_plan(status="accepted", exercises=[squat, plank])
    return backend


@pytest.mark.parametrize(
    ("said", "sent"),
    [({"done_sets": [2, 0]}, [2, 0]), ({"all_as_planned": True}, [3, 2])],
)
async def test_a_workout_is_closed_after_its_sets_are_written(
    etch: Etch, two_exercises: FakeBackend, said: dict[str, Any], sent: list[int]
) -> None:
    """`done` counts the sets marked by then: before them it records nothing."""
    closed = await etch.ok("etch_workout_status", date=DAY, status="done", **said)

    path = f"/training/plan/{DAY}"
    assert [(one.method, one.path, one.body) for one in two_exercises.writes] == [
        ("PUT", f"{path}/progress", {"done_sets": sent}),
        ("POST", f"{path}/status", {"status": "done"}),
    ]
    assert closed["status"] == "done"
    assert [one["done_sets"] for one in closed["exercises"]] == sent


@pytest.mark.parametrize(
    "said",
    [
        {},
        {"all_as_planned": False},
        {"done_sets": []},
        {"done_sets": [0, 0]},
        {"done_sets": [3, 2], "all_as_planned": True},
        {"done_sets": [0, 0], "all_as_planned": True},
        {"done_sets": [-1, 2]},
    ],
)
async def test_a_workout_is_not_closed_without_the_sets(
    etch: Etch,
    two_exercises: FakeBackend,
    journal: Callable[[], list[dict[str, Any]]],
    said: dict[str, Any],
) -> None:
    answer = await etch.refused("etch_workout_status", date=DAY, status="done", **said)

    assert "done_sets" in answer
    assert two_exercises.seen == []
    assert journal() == []


@pytest.mark.parametrize("status", [404, 422, 500])
async def test_done_is_not_sent_when_the_sets_were_refused(
    etch: Etch, two_exercises: FakeBackend, status: int
) -> None:
    progress = f"/training/plan/{DAY}/progress"
    two_exercises.answers[f"PUT {progress}"] = (status, {"detail": payloads.LEAK})

    said = await etch.refused(
        "etch_workout_status", date=DAY, status="done", done_sets=[3, 2]
    )

    assert payloads.LEAK not in said
    assert [one.path for one in two_exercises.writes] == [progress]


async def test_nothing_is_closed_as_planned_without_a_plan(
    etch: Etch, backend: FakeBackend
) -> None:
    backend.plan = None

    await etch.refused(
        "etch_workout_status", date=DAY, status="done", all_as_planned=True
    )

    assert backend.writes == []


@pytest.mark.parametrize("status", ["accepted", "skipped"])
async def test_only_done_takes_sets(
    etch: Etch, backend: FakeBackend, status: str
) -> None:
    await etch.refused("etch_workout_status", date=DAY, status=status, done_sets=[3])
    assert backend.seen == []

    await etch.ok("etch_workout_status", date=DAY, status=status)
    assert [one.body for one in backend.writes] == [{"status": status}]


@pytest.mark.parametrize(
    ("call", "arguments"),
    [
        (f"PUT /training/plan/{DAY}", WRITES["etch_workout_set"]),
        (
            f"POST /training/plan/{DAY}/status",
            {"date": DAY, "status": "accepted"},
        ),
    ],
)
async def test_a_movement_closed_by_a_complaint_does_not_name_the_complaint(
    etch: Etch, backend: FakeBackend, call: str, arguments: dict[str, Any]
) -> None:
    tool = "etch_workout_set" if call.startswith("PUT") else "etch_workout_status"
    backend.answers[call] = (422, {"detail": CLOSED_BY_COMPLAINT})

    said = await etch.refused(tool, **arguments)

    assert "плечо" not in said
    assert "жалоб" not in said
    # What to do next is said in the words of this service.
    assert "allowed_exercises" in said


async def test_a_workout_that_is_done_is_not_replaced(
    etch: Etch, backend: FakeBackend, journal: Callable[[], list[dict[str, Any]]]
) -> None:
    """The backend would drop the sets of the closed workout with the old plan."""
    backend.plan = payloads.workout_plan(status="done")

    said = await etch.refused("etch_workout_set", **WRITES["etch_workout_set"])

    assert "уже закрыта" in said
    assert backend.writes == []
    assert [line["outcome"] for line in journal()] == []


@pytest.mark.parametrize(
    "said",
    [
        {"status": "accepted"},
        {"status": "skipped"},
        {"status": "done", "done_sets": [1, 2]},
        {"status": "done", "done_sets": [3, 1]},
        {"status": "done", "done_sets": [3]},
        {"status": "done", "all_as_planned": True},
    ],
)
async def test_the_status_of_a_done_workout_does_not_change(
    etch: Etch,
    two_exercises: FakeBackend,
    journal: Callable[[], list[dict[str, Any]]],
    said: dict[str, Any],
) -> None:
    """`accepted` would open it to a new plan, `skipped` take it out of the day."""
    assert two_exercises.plan is not None
    two_exercises.plan["status"] = "done"
    for exercise, count in zip(two_exercises.plan["exercises"], [3, 0], strict=True):
        exercise["done_sets"] = count

    answer = await etch.refused("etch_workout_status", date=DAY, **said)

    assert "уже закрыта" in answer
    assert two_exercises.writes == []
    assert journal() == []


@pytest.mark.parametrize("said", [{"done_sets": [3, 2]}, {"all_as_planned": True}])
async def test_closing_a_workout_twice_with_the_same_sets_is_one_closing(
    etch: Etch, two_exercises: FakeBackend, said: dict[str, Any]
) -> None:
    """The answer to the first call may have been lost on its way."""
    assert two_exercises.plan is not None
    two_exercises.plan["status"] = "done"
    for exercise in two_exercises.plan["exercises"]:
        exercise["done_sets"] = exercise["sets"]

    again = await etch.ok("etch_workout_status", date=DAY, status="done", **said)

    assert again["status"] == "done"
    assert [one["done_sets"] for one in again["exercises"]] == [3, 2]
    assert two_exercises.writes == []


async def test_a_workout_closed_in_between_is_refused_in_the_same_words(
    etch: Etch, backend: FakeBackend
) -> None:
    backend.answers[f"PUT /training/plan/{DAY}"] = (409, {"detail": payloads.LEAK})
    raced = await etch.refused("etch_workout_set", **WRITES["etch_workout_set"])
    backend.answers.clear()
    backend.plan = payloads.workout_plan(status="done")

    assert raced == await etch.refused("etch_workout_set", **WRITES["etch_workout_set"])


@pytest.mark.parametrize("status", [None, "proposed", "accepted", "skipped"])
async def test_any_other_plan_is_replaced(
    etch: Etch, backend: FakeBackend, status: str | None
) -> None:
    if status is None:
        backend.plan = None
    else:
        backend.plan = payloads.workout_plan(status=status)

    await etch.ok("etch_workout_set", **WRITES["etch_workout_set"])

    assert [one.method for one in backend.writes] == ["PUT"]


@pytest.mark.parametrize(
    "broken",
    [
        {"exercises": []},
        {"exercises": [{**EXERCISE, "sets": 0}]},
        {"exercises": [{**EXERCISE, "sets": 11}]},
        {"exercises": [{**EXERCISE, "pattern": "swim"}]},
        {"minutes": 0},
        {"title": ""},
    ],
)
async def test_a_workout_outside_the_contract_is_refused_here(
    etch: Etch, backend: FakeBackend, broken: dict[str, Any]
) -> None:
    await etch.refused("etch_workout_set", **{**WRITES["etch_workout_set"], **broken})

    assert backend.seen == []


@pytest.mark.parametrize("status", [401, 404, 409, 422, 500, 502, 503])
async def test_a_refusal_of_the_backend_is_retold_not_quoted(
    etch: Etch, backend: FakeBackend, status: int
) -> None:
    detail = {"detail": f"отказ: {payloads.COMPLAINT}"}
    path = f"/training/plan/{DAY}"
    backend.answers[f"POST {path}/propose"] = (status, detail)
    backend.answers[f"GET {path}"] = (status, detail)

    for tool in ("etch_workout_propose", "etch_workout_get"):
        said = await etch.refused(tool, **{**READS, **WRITES}[tool])
        assert payloads.LEAK not in said
        assert "Etch" in said


async def test_an_answer_of_another_shape_is_not_passed_on(
    etch: Etch, backend: FakeBackend, caplog: pytest.LogCaptureFixture
) -> None:
    backend.answers["GET /day"] = (200, {"day": payloads.LEAK, "plan": payloads.LEAK})

    said = await etch.refused("etch_today")

    assert payloads.LEAK not in said
    assert payloads.LEAK not in caplog.text


@pytest.mark.parametrize(
    "failure", [httpx2.ConnectError("refused"), httpx2.ReadTimeout("slow")]
)
async def test_a_silent_backend_is_a_sentence_not_a_trace(
    etch: Etch, monkeypatch: pytest.MonkeyPatch, failure: Exception
) -> None:
    async def broken(*_: object, **__: object) -> None:
        raise failure

    monkeypatch.setattr("app.backend.httpx2.AsyncClient.request", broken)

    # The test's own client goes through `request` as well, so ask by `send`.
    answer = await _post_directly(etch, "etch_today")
    assert answer["isError"]
    assert "Etch" in answer["content"][0]["text"]


async def _post_directly(etch: Etch, tool: str) -> dict[str, Any]:
    request = etch.http.build_request(
        "POST",
        "/mcp",
        json={
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": {"name": tool, "arguments": {}},
        },
        headers={
            "accept": "application/json, text/event-stream",
            "authorization": f"Bearer {etch.token}",
            "mcp-protocol-version": "2025-11-25",
        },
    )
    result: dict[str, Any] = (await etch.http.send(request)).json()["result"]
    return result


@pytest.fixture
def journal(settings: Settings) -> Callable[[], list[dict[str, Any]]]:
    path = settings.db_path.with_name("journal.jsonl")

    def lines() -> list[dict[str, Any]]:
        if not path.exists():
            return []
        assert path.stat().st_mode & 0o077 == 0
        return [json.loads(line) for line in path.read_text().splitlines()]

    return lines


async def test_the_journal_says_what_was_written_and_no_more(
    etch: Etch, backend: FakeBackend, journal: Callable[[], list[dict[str, Any]]]
) -> None:
    for name, arguments in READS.items():
        await etch.ok(name, **arguments)
    assert journal() == []

    backend.answers["POST /quick-marks/7/events"] = (404, {"detail": "нет"})
    await etch.refused("etch_mark_habit", quick_mark_id=7, idempotency_key=str(uuid4()))
    for name, arguments in WRITES.items():
        await etch.ok(name, **arguments)

    written = journal()
    assert [set(line) for line in written] == [
        {"at", "tool", "date", "id", "outcome"}
    ] * len(written)
    assert [(line["tool"], line["id"], line["outcome"]) for line in written] == [
        ("etch_mark_habit", "quick_mark:7", "failed"),
        ("etch_mark_habit", "event:100", "ok"),
        ("etch_undo_mark", "event:100", "ok"),
        ("etch_mark_plan_item", f"item:{payloads.TASK_ID}", "ok"),
        ("etch_workout_propose", None, "ok"),
        ("etch_workout_set", None, "ok"),
        ("etch_workout_status", None, "ok"),
    ]
    assert written[-1]["date"] == DAY
    text = json.dumps(written, ensure_ascii=False)
    for private in ("без бега", "Ноги", "failed ", etch.token):
        assert private not in text
