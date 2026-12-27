# [review:need-review] PHASE-03/325
# summary: the workout of a day — the model sees numbers and allowed names but never a complaint, an answer with fewer than two allowed movements is a 502 that stores nothing, a person's plan is refused only for a movement a complaint closed, `done` writes the training of the day once however often it is sent, and neither the SQL count nor parallel writes grow or lose rows
"""
The workout of the day (`#325`): proposed by the model, decided by the person.

The model is a fake in every test. What it is asked is asserted as closely as
what it answers: the prompt is the only place where a symptom could leave the
database, and the list of allowed movements is the only gate it is told about.
"""

from __future__ import annotations

import asyncio
import json
import logging
from collections.abc import AsyncGenerator
from datetime import date, datetime, timedelta, timezone
from typing import Any
from uuid import uuid4

import pytest
from httpx import AsyncClient
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_llm_client
from app.core import daytime
from app.crud import day as day_crud
from app.crud import health as health_crud
from app.crud import training as training_crud
from app.crud import workout_plan as workout_crud
from app.health.aggregate import HourBucket
from app.llm.client import LLMClient, LLMError
from app.main import app
from app.models.day import Day
from app.models.health import HealthSleepNight, HealthWorkout
from app.models.training import TrainingDay, TrainingState, WorkoutPlan
from tests.conftest import SqlCounter, TestSessionLocal
from tests.test_quick_mark_concurrency import session_per_request

# Tuesday 27 October 2026, 11:00 in Berlin.
NOON = datetime(2026, 10, 27, 10, 0, tzinfo=timezone.utc)
TODAY = date(2026, 10, 27)
URL = f"/api/v1/training/plan/{TODAY.isoformat()}"
STATE_URL = "/api/v1/training/state"
COMPLAINTS_URL = "/api/v1/body-complaints"

RESTING = "HKQuantityTypeIdentifierRestingHeartRate"

PULLUPS = "подтягивания"
AUSTRALIAN = "австралийские тяги"
PUSHUPS = "отжимания"
PLANK = "планка"

COMPLAINT_AREA = "левое плечо"
COMPLAINT_CONTEXT = "кольнуло на третьем подходе"


class FakeLLM(LLMClient):
    """Answers with a prepared text and remembers every prompt."""

    model = "fake-model"

    def __init__(self, answer: str = "", error: LLMError | None = None) -> None:
        self.answer = answer
        self.error = error
        self.prompts: list[str] = []

    async def generate(self, prompt: str) -> str:
        self.prompts.append(prompt)
        if self.error is not None:
            raise self.error
        return self.answer


def line(name: str, **patch: Any) -> dict[str, Any]:
    """One movement as the model writes it."""
    return {
        "name": name,
        "sets": 3,
        "reps": "6-8",
        "weight_kg": None,
        "note": None,
        **patch,
    }


def answer(*exercises: dict[str, Any], **patch: Any) -> str:
    return json.dumps(
        {
            "title": "Верх и кор",
            "minutes": 40,
            "why": "Сон 7 ч 30 мин, пульс покоя обычный.",
            "exercises": list(exercises),
            **patch,
        },
        ensure_ascii=False,
    )


GOOD = answer(line(AUSTRALIAN), line(PUSHUPS), line(PLANK, sets=2, reps="30 сек"))


def use_model(llm: LLMClient | None) -> None:
    app.dependency_overrides[get_llm_client] = lambda: llm


@pytest.fixture(autouse=True)
async def seeded(
    db_session: AsyncSession, client: AsyncClient, monkeypatch: pytest.MonkeyPatch
) -> AsyncGenerator[None, None]:
    """The canon and the health catalogue as a migrated database has them."""
    monkeypatch.setattr(daytime, "now_utc", lambda: NOON)
    await day_crud.seed_rules(db_session)
    await health_crud.seed_catalog(db_session)
    await db_session.commit()
    use_model(None)
    yield


def item(name: str, pattern: str, **patch: Any) -> dict[str, Any]:
    """One movement as a person writes it."""
    return {"name": name, "pattern": pattern, "sets": 3, "reps": "8", **patch}


async def put_plan(
    client: AsyncClient, *exercises: dict[str, Any], **patch: Any
) -> dict[str, Any]:
    body = {
        "title": "Моя тренировка",
        "minutes": 45,
        "exercises": list(exercises)
        or [item(AUSTRALIAN, "pull"), item(PLANK, "core", sets=2, reps="30 сек")],
        **patch,
    }
    response = await client.put(URL, json=body)
    assert response.status_code == 200, response.text
    return dict(response.json())


async def set_status(client: AsyncClient, status: str) -> dict[str, Any]:
    response = await client.post(f"{URL}/status", json={"status": status})
    assert response.status_code == 200, response.text
    return dict(response.json())


async def set_progress(client: AsyncClient, *done_sets: int) -> dict[str, Any]:
    response = await client.put(f"{URL}/progress", json={"done_sets": list(done_sets)})
    assert response.status_code == 200, response.text
    return dict(response.json())


async def training_of_today(db: AsyncSession) -> TrainingDay:
    row = await training_crud.get_training_day(db, TODAY)
    assert row is not None
    return row


async def rows(db: AsyncSession, model: type[Any]) -> int:
    return int((await db.execute(select(func.count()).select_from(model))).scalar_one())


async def complain(client: AsyncClient) -> str:
    opened = await client.post(
        COMPLAINTS_URL, json={"area": COMPLAINT_AREA, "context": COMPLAINT_CONTEXT}
    )
    assert opened.status_code == 201, opened.text
    return str(opened.json()["id"])


async def add_night(db: AsyncSession, on: date, asleep_min: float) -> None:
    woke = datetime.combine(on, datetime.min.time(), tzinfo=timezone.utc)
    db.add(
        HealthSleepNight(
            wake_date=on,
            bedtime=woke - timedelta(minutes=asleep_min),
            wake_time=woke,
            utc_offset_minutes=60,
            in_bed_min=asleep_min,
            asleep_min=asleep_min,
            awake_min=0,
            core_min=asleep_min,
            deep_min=0,
            rem_min=0,
            unspecified_min=0,
        )
    )
    await db.commit()


async def add_resting(db: AsyncSession, on: date, value: float) -> None:
    metrics = {m.identifier: m for m in await health_crud.get_catalog(db)}
    await health_crud.upsert_buckets(
        db,
        metrics[RESTING].id,
        [
            HourBucket(
                local_date=on,
                hour=8,
                value=value,
                sample_count=1,
                min_value=value,
                max_value=value,
                utc_offset_minutes=60,
            )
        ],
    )
    await db.commit()


async def add_workout(db: AsyncSession, on: date, activity: str, **patch: Any) -> None:
    started = datetime.combine(on, datetime.min.time(), tzinfo=timezone.utc)
    values: dict[str, Any] = {
        "workout_uuid": uuid4(),
        "activity_type": activity,
        "started_at": started,
        "ended_at": started + timedelta(minutes=32),
        "utc_offset_minutes": 60,
        "local_date": on,
        "duration_min": 32,
        **patch,
    }
    db.add(HealthWorkout(**values))
    await db.commit()


# --- reading -----------------------------------------------------------------


async def test_a_date_without_a_plan_answers_null_and_writes_nothing(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    response = await client.get(URL)

    assert response.status_code == 200, response.text
    payload = response.json()
    assert payload["date"] == TODAY.isoformat()
    assert payload["plan"] is None
    assert {"name": PULLUPS, "pattern": "pull"} in payload["allowed_exercises"]
    for model in (WorkoutPlan, Day, TrainingDay, TrainingState):
        assert await rows(db_session, model) == 0


async def test_a_closed_movement_is_not_among_the_allowed(client: AsyncClient) -> None:
    await complain(client)

    allowed = {
        one["name"] for one in (await client.get(URL)).json()["allowed_exercises"]
    }

    assert PULLUPS not in allowed
    assert AUSTRALIAN in allowed


async def test_the_stored_plan_is_what_a_later_read_answers(
    client: AsyncClient,
) -> None:
    stored = await put_plan(client)

    assert (await client.get(URL)).json()["plan"] == stored


# --- the proposal ------------------------------------------------------------


async def test_a_proposal_is_stored_as_proposed_by_the_model(
    client: AsyncClient,
) -> None:
    use_model(FakeLLM(GOOD))

    response = await client.post(f"{URL}/propose", json={})

    assert response.status_code == 200, response.text
    plan = response.json()
    assert set(plan) == {
        "date",
        "status",
        "source",
        "title",
        "minutes",
        "why",
        "rir",
        "volume_factor",
        "exercises",
        "excluded",
        "gates",
        "updated_at",
    }
    assert plan["date"] == TODAY.isoformat()
    assert (plan["status"], plan["source"]) == ("proposed", "ai")
    assert (plan["title"], plan["minutes"]) == ("Верх и кор", 40)
    assert (plan["rir"], plan["volume_factor"]) == ("RIR 1-2", 1.0)
    # The pattern is the catalogue's: the model is not asked for it.
    assert plan["exercises"][0] == {
        "name": AUSTRALIAN,
        "pattern": "pull",
        "sets": 3,
        "reps": "6-8",
        "weight_kg": None,
        "note": None,
        "done_sets": 0,
    }
    assert [one["pattern"] for one in plan["exercises"]] == ["pull", "push", "core"]
    assert (await client.get(URL)).json()["plan"] == plan


async def test_the_prompt_carries_the_figures(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    llm = FakeLLM(GOOD)
    use_model(llm)
    await add_night(db_session, TODAY, 450)
    for back in (1, 2):
        await add_night(db_session, TODAY - timedelta(days=back), 400)
        await add_resting(db_session, TODAY - timedelta(days=back), 50 + back)
    await add_resting(db_session, TODAY, 61)
    await add_workout(
        db_session,
        TODAY - timedelta(days=1),
        "running",
        distance_m=5100,
        avg_heart_rate=142,
    )
    monday = TODAY - timedelta(days=1)
    await day_crud.ensure_day(db_session, monday)
    await training_crud.upsert_training_day(
        db_session, monday, patterns=["pull"], sets={"pull": 5}
    )
    await db_session.commit()

    response = await client.post(
        f"{URL}/propose", json={"wish": "без прыжков", "minutes": 35}
    )

    assert response.status_code == 200, response.text
    (prompt,) = llm.prompts
    assert "7 ч 30 мин" in prompt  # last night
    assert "6 ч 40 мин" in prompt  # the average of the nights before it
    assert "61 уд/мин" in prompt
    assert "51.5 уд/мин" in prompt
    assert "Бег" in prompt and "32 мин" in prompt
    assert "5.1 км" in prompt and "142 уд/мин" in prompt
    assert "pull: 5" in prompt
    assert "RIR 1-2" in prompt
    assert "без прыжков" in prompt
    assert "35 мин" in prompt
    assert f"{PULLUPS} (pull)" in prompt


async def test_the_prompt_says_when_there_is_no_data(client: AsyncClient) -> None:
    llm = FakeLLM(GOOD)
    use_model(llm)

    await client.post(f"{URL}/propose", json={})

    (prompt,) = llm.prompts
    for name in ("Сон прошлой ночи", "Пульс покоя", "Тренировки", "Подходы за неделю"):
        (figure,) = [row for row in prompt.splitlines() if row.startswith(name)]
        assert "данных нет" in figure


async def test_a_complaint_reaches_neither_the_model_nor_the_log(
    client: AsyncClient, caplog: pytest.LogCaptureFixture
) -> None:
    llm = FakeLLM(GOOD)
    use_model(llm)
    await complain(client)

    with caplog.at_level(logging.DEBUG):
        response = await client.post(f"{URL}/propose", json={})
        llm.answer = "не JSON"
        await client.post(f"{URL}/propose", json={"wish": "полегче"})

    assert response.status_code == 200, response.text
    for prompt in llm.prompts:
        for secret in ("плечо", "жалоб", COMPLAINT_AREA, COMPLAINT_CONTEXT, PULLUPS):
            assert secret not in prompt.casefold()
    # The answer says what was taken out, by the area of the catalogue.
    plan = response.json()
    assert PULLUPS in {one["exercise"] for one in plan["excluded"]}
    assert "complaint" in {one["code"] for one in plan["gates"]}
    assert COMPLAINT_AREA not in response.text
    messages = " ".join(record.getMessage() for record in caplog.records)
    assert COMPLAINT_AREA not in messages
    assert "полегче" not in messages


async def test_a_forbidden_and_an_unknown_movement_are_dropped(
    client: AsyncClient,
) -> None:
    await complain(client)
    use_model(
        FakeLLM(
            answer(
                line(PULLUPS),
                line("жим ногами на луне"),
                line(AUSTRALIAN.capitalize()),
                line(AUSTRALIAN),
                line(PLANK),
            )
        )
    )

    plan = (await client.post(f"{URL}/propose", json={})).json()

    # The catalogue's spelling, and the same movement only once.
    assert [one["name"] for one in plan["exercises"]] == [AUSTRALIAN, PLANK]


@pytest.mark.parametrize(
    "text",
    [
        answer(line(PULLUPS), line(AUSTRALIAN)),
        answer(line(AUSTRALIAN), line(AUSTRALIAN)),
        answer(),
        "Сегодня лучше отдохнуть.",
        '{"title": "обрыв',
        '{"title": "без упражнений"}',
        answer(line(AUSTRALIAN, sets=0), line(PLANK)),
        answer(line(AUSTRALIAN, weight_kg=float("nan")), line(PLANK)),
    ],
    ids=[
        "one-allowed",
        "one-twice",
        "empty",
        "prose",
        "cut",
        "shape",
        "bounds",
        "nan",
    ],
)
async def test_an_unusable_answer_is_a_502_and_stores_nothing(
    client: AsyncClient, db_session: AsyncSession, text: str
) -> None:
    await complain(client)
    use_model(FakeLLM(text))

    response = await client.post(f"{URL}/propose", json={})

    assert response.status_code == 502, response.text
    for model in (WorkoutPlan, Day, TrainingDay):
        assert await rows(db_session, model) == 0


async def test_a_failed_model_keeps_the_previous_proposal(client: AsyncClient) -> None:
    use_model(FakeLLM(GOOD))
    before = (await client.post(f"{URL}/propose", json={})).json()
    use_model(FakeLLM(error=LLMError("timeout")))

    response = await client.post(f"{URL}/propose", json={})

    assert response.status_code == 502
    assert (await client.get(URL)).json()["plan"] == before


async def test_without_a_backend_the_proposal_is_a_503(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    response = await client.post(f"{URL}/propose", json={})

    assert response.status_code == 503
    assert await rows(db_session, WorkoutPlan) == 0


@pytest.mark.parametrize("status", ["accepted", "done"])
async def test_a_plan_already_taken_is_not_proposed_over(
    client: AsyncClient, status: str
) -> None:
    llm = FakeLLM(GOOD)
    use_model(llm)
    await put_plan(client)
    await set_status(client, status)

    response = await client.post(f"{URL}/propose", json={})

    assert response.status_code == 409
    assert llm.prompts == []


async def test_a_plan_accepted_while_the_model_was_thinking_survives(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    class SlowLLM(FakeLLM):
        async def generate(self, prompt: str) -> str:
            await put_plan(client)
            return await super().generate(prompt)

    await db_session.commit()
    async with session_per_request():
        use_model(FakeLLM(GOOD))
        assert (await client.post(f"{URL}/propose", json={})).status_code == 200
        use_model(SlowLLM(GOOD))

        response = await client.post(f"{URL}/propose", json={})
        plan = (await client.get(URL)).json()["plan"]

    assert response.status_code == 409
    assert (plan["status"], plan["title"]) == ("accepted", "Моя тренировка")


async def test_a_held_plan_is_the_committed_one_and_not_the_copy_read_before(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    use_model(FakeLLM(GOOD))
    await db_session.commit()
    async with session_per_request(), TestSessionLocal() as slow:
        await client.post(f"{URL}/propose", json={})
        before = await workout_crud.get_plan(slow, TODAY)
        assert before is not None and before.status == "proposed"
        await set_status(client, "accepted")

        held = await workout_crud.hold_plan(slow, TODAY)

        assert held is not None and held.status == "accepted"


async def test_a_skipped_day_can_be_proposed_again(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    use_model(FakeLLM(GOOD))
    await put_plan(client)
    await set_progress(client, 1, 0)
    await set_status(client, "skipped")

    response = await client.post(f"{URL}/propose", json={})

    assert response.status_code == 200, response.text
    assert response.json()["status"] == "proposed"
    # A new proposal is a new training: the ticks of the old one are not in it.
    assert {one["done_sets"] for one in response.json()["exercises"]} == {0}
    assert (await training_of_today(db_session)).skipped is False


@pytest.mark.parametrize(
    "body", [{"wish": "х" * 301}, {"minutes": 9}, {"minutes": 181}]
)
async def test_a_request_out_of_bounds_never_reaches_the_model(
    client: AsyncClient, body: dict[str, Any]
) -> None:
    llm = FakeLLM(GOOD)
    use_model(llm)

    assert (await client.post(f"{URL}/propose", json=body)).status_code == 422
    assert llm.prompts == []


async def test_a_date_before_the_canon_is_a_404_before_the_model(
    client: AsyncClient,
) -> None:
    llm = FakeLLM(GOOD)
    use_model(llm)
    ancient = URL.replace(TODAY.isoformat(), "1999-01-01")

    proposed = await client.post(f"{ancient}/propose", json={})
    written = await client.put(
        ancient,
        json={"title": "т", "minutes": 30, "exercises": [item(PLANK, "core")]},
    )

    assert (proposed.status_code, written.status_code) == (404, 404)
    assert llm.prompts == []


# --- the person's plan -------------------------------------------------------


async def test_a_plan_a_person_wrote_is_accepted(client: AsyncClient) -> None:
    plan = await put_plan(
        client, item(AUSTRALIAN, "pull", weight_kg=7.5, note="медленно")
    )

    assert (plan["status"], plan["source"], plan["why"]) == ("accepted", "manual", "")
    assert plan["exercises"] == [
        {
            "name": AUSTRALIAN,
            "pattern": "pull",
            "sets": 3,
            "reps": "8",
            "weight_kg": 7.5,
            "note": "медленно",
            "done_sets": 0,
        }
    ]


async def test_a_write_touches_the_day_without_opening_it(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    await put_plan(client)

    day = await day_crud.get_day(db_session, TODAY)
    assert day is not None
    assert day.last_touched_at is not None
    assert day.opened_at is None


async def test_the_source_of_a_write_is_manual_or_mcp(client: AsyncClient) -> None:
    assert (await put_plan(client, source="mcp"))["source"] == "mcp"

    body = {"title": "т", "minutes": 30, "exercises": [item(PLANK, "core")]}
    response = await client.put(URL, json={**body, "source": "ai"})
    assert response.status_code == 422


async def test_a_movement_closed_by_a_complaint_is_refused(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    complaint = await complain(client)
    body = {
        "title": "т",
        "minutes": 30,
        "exercises": [item(PLANK, "core"), item("Подтягивания с весом", "pull")],
    }

    response = await client.put(URL, json=body)

    assert response.status_code == 422
    assert PULLUPS in response.json()["detail"]
    assert "жалоб" in response.json()["detail"]
    assert await rows(db_session, WorkoutPlan) == 0

    await client.patch(f"{COMPLAINTS_URL}/{complaint}", json={"status": "closed"})
    assert (await client.put(URL, json=body)).status_code == 200


async def test_a_person_may_overrule_the_48_hours_and_add_a_movement_of_their_own(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    yesterday = TODAY - timedelta(days=1)
    await day_crud.ensure_day(db_session, yesterday)
    await training_crud.upsert_training_day(
        db_session, yesterday, patterns=["pull"], heavy_patterns=["pull"]
    )
    await db_session.commit()

    plan = await put_plan(client, item(PULLUPS, "pull"), item("бильярд", "cardio"))

    assert [one["name"] for one in plan["exercises"]] == [PULLUPS, "бильярд"]
    assert "heavy_48h" in {one["code"] for one in plan["gates"]}


@pytest.mark.parametrize(
    "patch",
    [{"sets": 0}, {"sets": 11}, {"pattern": "arms"}, {"weight_kg": -1}, {"reps": ""}],
)
async def test_a_movement_out_of_bounds_is_a_422(
    client: AsyncClient, patch: dict[str, Any]
) -> None:
    body = {
        "title": "т",
        "minutes": 30,
        "exercises": [{**item(PLANK, "core"), **patch}],
    }

    assert (await client.put(URL, json=body)).status_code == 422


async def test_an_edit_keeps_the_sets_already_done(client: AsyncClient) -> None:
    # The person swaps the second movement in the middle of the training: the
    # ticks of the first one are not lost, and a shortened one is capped.
    await put_plan(client, item(AUSTRALIAN, "pull"), item(PLANK, "core"))
    await set_progress(client, 3, 1)

    plan = await put_plan(
        client, item(PUSHUPS, "push"), item(AUSTRALIAN, "pull", sets=2)
    )

    assert [one["done_sets"] for one in plan["exercises"]] == [0, 2]


# --- progress ----------------------------------------------------------------


async def test_progress_is_kept_per_movement(client: AsyncClient) -> None:
    await put_plan(client)

    plan = await set_progress(client, 2, 0)

    assert [one["done_sets"] for one in plan["exercises"]] == [2, 0]
    assert plan["status"] == "accepted"


@pytest.mark.parametrize("done_sets", [[1], [1, 1, 1], [4, 0], [-1, 0]])
async def test_progress_that_does_not_fit_the_plan_is_a_422(
    client: AsyncClient, done_sets: list[int]
) -> None:
    before = await put_plan(client)

    response = await client.put(f"{URL}/progress", json={"done_sets": done_sets})

    assert response.status_code == 422
    assert (await client.get(URL)).json()["plan"] == before


async def test_progress_and_status_without_a_plan_are_404(client: AsyncClient) -> None:
    progress = await client.put(f"{URL}/progress", json={"done_sets": []})
    status = await client.post(f"{URL}/status", json={"status": "done"})

    assert (progress.status_code, status.status_code) == (404, 404)


# --- done and skipped --------------------------------------------------------


async def test_done_writes_the_training_of_the_day_once(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    await put_plan(
        client,
        item(AUSTRALIAN, "pull", weight_kg=7.5),
        item(PULLUPS, "pull"),
        item(PLANK, "core", sets=2, reps="30 сек"),
        item(PUSHUPS, "push"),
    )
    await set_progress(client, 3, 1, 2, 0)

    first = await set_status(client, "done")
    again = await set_status(client, "done")

    assert first["status"] == again["status"] == "done"
    day = await training_of_today(db_session)
    # A movement with no set done was not trained.
    assert day.patterns == ["pull", "core"]
    assert day.sets == {"pull": 4, "core": 2}
    assert day.skipped is False
    assert day.done_md == (
        "Моя тренировка: австралийские тяги 3x8, 7.5 кг; подтягивания 1x8; "
        "планка 2x30 сек"
    )
    state = await training_crud.get_state(db_session)
    assert state is not None
    assert state.week_sets == {"pull": 4, "core": 2}


async def test_done_leaves_the_rest_of_the_day_alone(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    written = await client.put(
        f"/api/v1/day/{TODAY.isoformat()}/training",
        json={"minimum_md": "улица", "outdoor_done": True, "near_failure": True},
    )
    assert written.status_code == 200, written.text
    await put_plan(client)
    await set_progress(client, 1, 0)

    await set_status(client, "done")

    day = await training_of_today(db_session)
    assert (day.minimum_md, day.outdoor_done, day.near_failure) == ("улица", True, True)


async def test_progress_corrected_after_done_corrects_the_day(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    await put_plan(client)
    await set_progress(client, 3, 2)
    await set_status(client, "done")

    await set_progress(client, 2, 0)

    day = await training_of_today(db_session)
    assert (day.patterns, day.sets) == (["pull"], {"pull": 2})


async def test_skipped_marks_the_day_and_raises_the_counter(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    await put_plan(client)

    assert (await set_status(client, "skipped"))["status"] == "skipped"

    assert (await training_of_today(db_session)).skipped is True
    state = await training_crud.get_state(db_session)
    assert state is not None
    assert state.skipped_days == 1


async def test_a_done_pressed_by_mistake_is_taken_back(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    await put_plan(client)
    await set_progress(client, 3, 2)
    await set_status(client, "done")

    await set_status(client, "skipped")

    day = await training_of_today(db_session)
    assert (day.patterns, day.sets, day.done_md) == ([], {}, None)
    assert day.skipped is True

    await set_status(client, "accepted")
    assert (await training_of_today(db_session)).skipped is False
    await set_status(client, "done")
    assert (await training_of_today(db_session)).sets == {"pull": 3, "core": 2}


async def test_skipping_keeps_a_training_the_plan_did_not_write(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    await client.put(
        f"/api/v1/day/{TODAY.isoformat()}/training",
        json={"patterns": ["run"], "sets": {"run": 1}, "done_md": "утренний бег"},
    )
    await put_plan(client)

    await set_status(client, "skipped")

    day = await training_of_today(db_session)
    assert (day.patterns, day.done_md) == (["run"], "утренний бег")


async def test_proposed_is_not_a_status_a_person_sets(client: AsyncClient) -> None:
    await put_plan(client)

    response = await client.post(f"{URL}/status", json={"status": "proposed"})

    assert response.status_code == 422


# --- what must not grow ------------------------------------------------------


async def test_the_number_of_queries_does_not_grow_with_the_history(
    client: AsyncClient, db_session: AsyncSession, sql_counter: SqlCounter
) -> None:
    use_model(FakeLLM(GOOD))

    async def queries() -> tuple[int, int]:
        with sql_counter() as read:
            assert (await client.get(URL)).status_code == 200
        with sql_counter() as proposed:
            assert (await client.post(f"{URL}/propose", json={})).status_code == 200
        return read.queries, proposed.queries

    await queries()  # creates the day and the plan, which the next two reuse
    before = await queries()
    for back in range(1, 8):
        on = TODAY - timedelta(days=back)
        await add_night(db_session, on, 420)
        await add_resting(db_session, on, 55)
        await add_workout(db_session, on, "running")
        await day_crud.ensure_day(db_session, on)
        await training_crud.upsert_training_day(db_session, on, sets={"core": 1})
    await db_session.commit()

    assert await queries() == before


async def test_parallel_writes_of_a_new_date_leave_one_plan(
    client: AsyncClient, db_session: AsyncSession
) -> None:
    await db_session.commit()
    async with session_per_request():
        plans = await asyncio.gather(
            *(put_plan(client, title=f"план {number}") for number in range(6))
        )

    assert len(plans) == 6
    async with TestSessionLocal() as check:
        assert await rows(check, WorkoutPlan) == 1
        stored = await workout_crud.get_plan(check, TODAY)
        assert stored is not None
        assert stored.title in {plan["title"] for plan in plans}


async def test_the_endpoints_are_inside_the_perimeter(client: AsyncClient) -> None:
    client.headers.pop("X-API-Key")

    assert (await client.get(URL)).status_code == 401
    assert (await client.post(f"{URL}/propose", json={})).status_code == 401
    assert (await client.put(URL, json={})).status_code == 401
