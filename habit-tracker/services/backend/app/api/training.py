# [review:need-review] PHASE-03/334
# summary: PHASE-03/334 — refused credentials answer 503 through llm_failure, any other failure of the model stays 502
# [review:need-review] PHASE-03/92, PHASE-03/325
# summary: GET/PUT /training/state (the snapshot recomputed on every read, plus the gated suggestion), GET/POST/PATCH /body-complaints (a symptom opens a gate, closing it reopens the movements) and GET/POST /personal-records
# summary: PHASE-03/325 — /training/plan/{date}: the read with the movements allowed that day, the proposal by the model (409 taken, 503 no backend, 502 unusable answer), the write of a person's plan and the acceptance of a proposed one (422 on a movement a complaint closed), its status and its progress; no wish, complaint or answer reaches a log line
# summary: PHASE-03/325, round 3 — a finished training is not replaced by PUT (409, back to `accepted` first), a known movement is stored under the pattern of the catalogue, and a body whose refusal cannot be printed back is a 422 without the echo
"""
Ручки тренировки.

**Состояние пересчитывается на чтении.** `GET /training/state` не отдаёт строку
как есть: он сворачивает `training_day` и `body_complaint` заново и записывает
снимок. Иначе снимок расходился бы с источником ровно на то время, что прошло с
последней записи, и снова стал бы тем, чем был `training/state.md`, — файлом,
которому надо верить на слово.

**Жалоба закрывается `PATCH`-ем, а не удалением.** Восемь дней, на которые
переезжала проверка плеча, — часть истории, и строка, которая просто исчезла бы,
унесла бы их с собой.

**План дня предлагает модель, решает человек** (`#325`). Удаления у плана нет:
день без тренировки — это `skipped`, и он двигает счётчик пропусков; ненужное
предложение заменяется следующим `propose` или своим `PUT`.
"""

import logging
from collections.abc import Callable, Coroutine, Iterable, Sequence
from datetime import date
from typing import Any
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, status
from fastapi.exception_handlers import request_validation_exception_handler
from fastapi.exceptions import RequestValidationError
from fastapi.routing import APIRoute
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_llm_client
from app.api.llm_failure import llm_failure
from app.core.database import get_db
from app.core.daytime import today_local
from app.crud import day as day_crud
from app.crud import training as training_crud
from app.crud import workout_plan as workout_crud
from app.day.rules import NoRuleForDate
from app.llm.client import LLMClient, LLMError
from app.llm.workout_plan import WorkoutPlanError, propose_workout, still_allowed
from app.models.training import (
    COMPLAINT_CLOSED,
    COMPLAINT_STATUSES,
    WORKOUT_ACCEPTED,
    WORKOUT_DONE,
    WORKOUT_PROPOSED,
    WORKOUT_SKIPPED,
    WORKOUT_SOURCE_AI,
    BodyComplaint,
    WorkoutPlan,
)
from app.schemas.training import (
    BodyComplaintIn,
    BodyComplaintPatch,
    BodyComplaintResponse,
    ExcludedResponse,
    FiredGateResponse,
    PersonalRecordIn,
    PersonalRecordResponse,
    SuggestionResponse,
    TrainingStateIn,
    TrainingStateResponse,
)
from app.schemas.workout_plan import (
    AllowedExerciseResponse,
    WorkoutPlanDayResponse,
    WorkoutPlanIn,
    WorkoutPlanResponse,
    WorkoutProgressIn,
    WorkoutProposeIn,
    WorkoutStatusIn,
)
from app.training.gates import Suggestion, complaint_reason, pattern_of, suggest

logger = logging.getLogger(__name__)


class PrintableRefusalRoute(APIRoute):
    """
    A 422 that survives the value it refuses.

    FastAPI echoes the refused `input` in the answer, and half of a surrogate
    pair or a NaN, both of which JSON text can carry in, cannot be written back
    out: the refusal itself failed and the client got a 500. Such an echo is
    dropped; every other refusal is answered exactly as before.
    """

    def get_route_handler(
        self,
    ) -> Callable[[Request], Coroutine[Any, Any, Response]]:
        handle = super().get_route_handler()

        async def answer(request: Request) -> Response:
            try:
                return await handle(request)
            except RequestValidationError as error:
                try:
                    return await request_validation_exception_handler(request, error)
                except ValueError:  # UnicodeEncodeError is one as well
                    silent = [
                        {key: value for key, value in one.items() if key != "input"}
                        for one in error.errors()
                    ]
                    return await request_validation_exception_handler(
                        request, RequestValidationError(silent)
                    )

        return answer


router = APIRouter(tags=["training"], route_class=PrintableRefusalRoute)


def _suggestion(offer: Suggestion) -> SuggestionResponse:
    """The gated offer as the wire carries it."""
    return SuggestionResponse(
        exercises=list(offer.exercises),
        excluded=[
            ExcludedResponse(exercise=one.exercise, gate=one.gate, reason=one.reason)
            for one in offer.excluded
        ],
        gates=[
            FiredGateResponse(code=gate.code, reason=gate.reason)
            for gate in offer.gates
        ],
        rir=offer.rir,
        volume_factor=offer.volume_factor,
    )


async def _state(db: AsyncSession) -> TrainingStateResponse:
    """
    Recompute the state, store it, and answer with it and its suggestion.

    One answer rather than three requests: the page draws the state, the offer
    and the open complaints together, and a suggestion fetched apart from the
    state it was computed from is one round trip away from contradicting it.
    """
    as_of = today_local()
    row, snapshot = await training_crud.recompute_state(db, as_of)
    complaints = await training_crud.list_complaints(db, open_only=True)
    return TrainingStateResponse(
        as_of=snapshot.as_of,
        last_heavy_pull=snapshot.last_heavy_pull,
        last_heavy_push=snapshot.last_heavy_push,
        last_legs=snapshot.last_legs,
        last_run=snapshot.last_run,
        last_outdoor=snapshot.last_outdoor,
        last_cardio=snapshot.last_cardio,
        near_failure_days=list(snapshot.near_failure_days),
        week_sets=dict(snapshot.week_sets),
        progression_stage={
            key: str(value) for key, value in (row.progression_stage or {}).items()
        },
        skipped_days=snapshot.skipped_days,
        recomputed_at=row.recomputed_at,
        open_complaints=[
            BodyComplaintResponse.model_validate(one) for one in complaints
        ],
        records=[
            PersonalRecordResponse.model_validate(one)
            for one in await training_crud.list_records(db)
        ],
        suggestion=_suggestion(suggest(snapshot)),
    )


@router.get("/training/state", response_model=TrainingStateResponse)
async def get_training_state(
    db: AsyncSession = Depends(get_db),
) -> TrainingStateResponse:
    """
    Состояние тренировок: даты последних паттернов, объём недели, пропуски.

    Снимок пересчитывается на каждом чтении из `training_day` и `body_complaint`
    и тут же записывается — строка `training_state` производная и источником
    истины не является. `recomputed_at` в ответе говорит, когда это случилось.

    Вместе со снимком приезжают личные рекорды — каждый с датой достижения и
    целью за ним — и предложение тренировки со сработавшими гейтами:
    открытая жалоба, 48 часов между тяжёлыми повторами паттерна, два
    near-failure дня, недельный потолок подходов, возврат после пропусков.
    """
    return await _state(db)


@router.put("/training/state", response_model=TrainingStateResponse)
async def put_training_state(
    body: TrainingStateIn, db: AsyncSession = Depends(get_db)
) -> TrainingStateResponse:
    """
    Записать авторскую часть состояния — где стоит прогрессия.

    Больше в состоянии человеком не пишется ничего: даты последних паттернов,
    объём недели и пропуски выводятся из строк и присланными значениями
    перезаписаны быть не могут. Иначе состояние стало бы вторым источником
    истины и первым, который разойдётся с фактами.
    """
    await training_crud.set_progression(db, body.progression_stage)
    return await _state(db)


@router.get("/body-complaints", response_model=list[BodyComplaintResponse])
async def list_body_complaints(
    open_only: bool = Query(False, description="Только незакрытые жалобы"),
    db: AsyncSession = Depends(get_db),
) -> list[BodyComplaintResponse]:
    """
    Жалобы на тело, новые сверху.

    Жалоба — симптом для гейта, а не медицинская запись: область, обстоятельство
    и тяжесть словами человека. Диагнозов, назначений и анализов здесь нет.
    """
    rows = await training_crud.list_complaints(db, open_only=open_only)
    return [BodyComplaintResponse.model_validate(one) for one in rows]


@router.post(
    "/body-complaints",
    response_model=BodyComplaintResponse,
    status_code=status.HTTP_201_CREATED,
)
async def post_body_complaint(
    body: BodyComplaintIn, db: AsyncSession = Depends(get_db)
) -> BodyComplaintResponse:
    """
    Открыть жалобу. Она сразу гейтит предложение тренировки по своей области.

    Дата по умолчанию — сегодня по границе суток, а не по календарю браузера:
    жалоба, записанная в 00:30, относится к дню, который ещё идёт.
    """
    row = await training_crud.create_complaint(
        db,
        opened_on=body.opened_on or today_local(),
        area=body.area,
        context=body.context,
        severity=body.severity,
    )
    return BodyComplaintResponse.model_validate(row)


@router.patch("/body-complaints/{complaint_id}", response_model=BodyComplaintResponse)
async def patch_body_complaint(
    complaint_id: UUID, body: BodyComplaintPatch, db: AsyncSession = Depends(get_db)
) -> BodyComplaintResponse:
    """
    Закрыть жалобу — и вернуть в предложение движения, которые она снимала.

    Канон закрытия: день с нагрузкой на эту область и без симптомов. Причина
    записывается, потому что «прошло само» и «проверено под нагрузкой» — разные
    основания, и через месяц их не отличить по одной дате.
    """
    if body.status not in COMPLAINT_STATUSES:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=f"Статус жалобы — одно из {list(COMPLAINT_STATUSES)}.",
        )
    if body.status != COMPLAINT_CLOSED:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=(
                "Жалобу можно только закрыть: заново открытая жалоба — это новая "
                "жалоба с собственной датой, иначе история переездов проверки "
                "теряется."
            ),
        )
    row: BodyComplaint | None = await training_crud.close_complaint(
        db,
        complaint_id,
        closed_on=body.closed_on or today_local(),
        reason=body.closed_reason,
    )
    if row is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Жалобы {complaint_id} нет.",
        )
    return BodyComplaintResponse.model_validate(row)


@router.get("/personal-records", response_model=list[PersonalRecordResponse])
async def list_personal_records(
    db: AsyncSession = Depends(get_db),
) -> list[PersonalRecordResponse]:
    """
    Личные рекорды, свежие сверху — каждый с датой достижения и целью за ним.

    Подходы едут строкой: «9/10/5/3» это и рекорд, и диагноз — первый подход до
    отказа съел остальные три, и одно число вместо строки выкинуло бы ровно ту
    часть, ради которой запись делается.
    """
    rows = await training_crud.list_records(db)
    return [PersonalRecordResponse.model_validate(one) for one in rows]


@router.post(
    "/personal-records",
    response_model=PersonalRecordResponse,
    status_code=status.HTTP_201_CREATED,
)
async def post_personal_record(
    body: PersonalRecordIn, db: AsyncSession = Depends(get_db)
) -> PersonalRecordResponse:
    """Записать личный рекорд. Дата по умолчанию — сегодня по границе суток."""
    row = await training_crud.create_record(
        db,
        exercise=body.exercise,
        variant=body.variant,
        sets=body.sets,
        best_plain=body.best_plain,
        achieved_on=body.achieved_on or today_local(),
        target=body.target,
    )
    return PersonalRecordResponse.model_validate(row)


def _plan(row: WorkoutPlan) -> WorkoutPlanResponse:
    """The stored workout as the wire carries it."""
    return WorkoutPlanResponse.model_validate(
        {
            "date": row.day_date,
            "status": row.status,
            "source": row.source,
            "title": row.title,
            "minutes": row.minutes,
            "why": row.why,
            "rir": row.rir,
            "volume_factor": row.volume_factor,
            "exercises": row.exercises,
            "excluded": row.excluded,
            "gates": row.gates,
            "updated_at": row.updated_at,
        }
    )


async def _require_rule(db: AsyncSession, on: date) -> None:
    """404 for a date no canon covers: its `day` row cannot be created."""
    try:
        await day_crud.rule_for_date(db, on)
    except NoRuleForDate as error:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"На {on.isoformat()} нет правила дня.",
        ) from error


async def _held_or_404(db: AsyncSession, on: date) -> WorkoutPlan:
    """The workout of `on`, held for a write."""
    row = await workout_crud.hold_plan(db, on)
    if row is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Плана тренировки на {on.isoformat()} нет.",
        )
    return row


def _refuse_if_taken(row: WorkoutPlan | None) -> None:
    """409 for a plan the person already accepted or finished."""
    if row is not None and row.status in (WORKOUT_ACCEPTED, WORKOUT_DONE):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=(
                "План на этот день уже принят или выполнен: новое предложение "
                "его не заменяет."
            ),
        )


def _refuse_if_done(row: WorkoutPlan | None) -> None:
    """409 for a write over a finished training: it would take the fact away."""
    if row is not None and row.status == WORKOUT_DONE:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=(
                "Тренировка этого дня уже отмечена сделанной. Чтобы изменить "
                "план, сначала верни его в работу: статус accepted."
            ),
        )


def _refuse_if_closed(
    movements: Iterable[tuple[str, str]], complaints: Sequence[str]
) -> None:
    """422 for a plan with a movement an open complaint closed: `(name, pattern)`."""
    closed = [
        reason
        for name, pattern in movements
        if (reason := complaint_reason(name, pattern, complaints))
    ]
    if closed:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail="; ".join(closed),
        )


@router.get("/training/plan/{on}", response_model=WorkoutPlanDayResponse)
async def get_workout_plan(
    on: date, db: AsyncSession = Depends(get_db)
) -> WorkoutPlanDayResponse:
    """
    План тренировки на дату и движения, которые гейты на неё разрешают.

    `plan: null` — плана нет. Ничего не пишет: ни дня, ни снимка состояния.
    """
    row = await workout_crud.get_plan(db, on)
    offer = suggest(await training_crud.read_snapshot(db, on))
    return WorkoutPlanDayResponse(
        date=on,
        plan=None if row is None else _plan(row),
        allowed_exercises=[
            AllowedExerciseResponse.model_validate(
                {"name": one.name, "pattern": one.pattern}
            )
            for one in workout_crud.allowed_exercises(offer)
        ],
    )


@router.post("/training/plan/{on}/propose", response_model=WorkoutPlanResponse)
async def propose_workout_plan(
    on: date,
    body: WorkoutProposeIn,
    db: AsyncSession = Depends(get_db),
    llm: LLMClient | None = Depends(get_llm_client),
) -> WorkoutPlanResponse:
    """
    Предложить тренировку моделью: по сну, пульсу покоя, прошлым тренировкам и
    объёму недели.

    Жалобу учитывает код: модель получает только разрешённые названия, и ответ
    проверяется по ним же. Прежнее предложение заменяется, принятый план — нет.

    - **404** — дата вне правил дня
    - **409** — план уже принят или выполнен
    - **502** — модель не ответила, ответ не разобран или разрешённых движений
      в нём меньше двух; ничего не сохранено
    - **503** — бэкенд модели не настроен
    """
    await _require_rule(db, on)
    _refuse_if_taken(await workout_crud.get_plan(db, on))
    if llm is None:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=(
                "Предложение от ИИ выключено: нет бэкенда модели "
                "(задай ANTHROPIC_API_KEY или поставь claude CLI)."
            ),
        )
    snapshot = await training_crud.read_snapshot(db, on)
    offer = suggest(snapshot)
    facts = await workout_crud.gather_facts(
        db, on, snapshot, offer, wish=body.wish, minutes=body.minutes
    )
    try:
        content = await propose_workout(llm, facts)
        held = await workout_crud.hold_plan(db, on)
        _refuse_if_taken(held)
        # Read again: a complaint may have opened while the model was thinking.
        offer = suggest(await training_crud.read_snapshot(db, on))
        content = still_allowed(content, workout_crud.allowed_exercises(offer))
    except WorkoutPlanError as error:
        # The error can quote the answer; the log line says only what happened.
        logger.warning("workout plan answer rejected")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="Ответ модели не подошёл. Попробуй ещё раз.",
        ) from error
    except LLMError as error:
        raise llm_failure(
            error, logger=logger, what="workout plan", detail="Модель не ответила."
        ) from error

    return _plan(
        await workout_crud.save_plan(
            db,
            on,
            held,
            content,
            offer,
            status=WORKOUT_PROPOSED,
            source=WORKOUT_SOURCE_AI,
        )
    )


@router.put("/training/plan/{on}", response_model=WorkoutPlanResponse)
async def put_workout_plan(
    on: date, body: WorkoutPlanIn, db: AsyncSession = Depends(get_db)
) -> WorkoutPlanResponse:
    """
    Записать план человека — свой или исправленное предложение. Он сразу принят.

    Движение, закрытое жалобой, — 422 с причиной. Остальные гейты человека не
    останавливают: 48 часов и потолок недели едут в `gates` как совет. Подходы,
    уже отмеченные у того же движения, правку переживают. Паттерн движения,
    которое есть в каталоге, берётся из каталога, а не из запроса.

    Сделанную тренировку запись не заменяет — **409**: сначала `accepted`.
    """
    await _require_rule(db, on)
    held = await workout_crud.hold_plan(db, on)
    _refuse_if_done(held)
    snapshot = await training_crud.read_snapshot(db, on)
    _refuse_if_closed(
        ((one.name, one.pattern) for one in body.exercises), snapshot.open_complaints
    )
    content = body.model_copy(
        update={
            "exercises": [
                one.model_copy(update={"pattern": pattern_of(one.name, one.pattern)})
                for one in body.exercises
            ]
        }
    )
    return _plan(
        await workout_crud.save_plan(
            db,
            on,
            held,
            content,
            suggest(snapshot),
            status=WORKOUT_ACCEPTED,
            source=body.source,
        )
    )


@router.post("/training/plan/{on}/status", response_model=WorkoutPlanResponse)
async def post_workout_status(
    on: date, body: WorkoutStatusIn, db: AsyncSession = Depends(get_db)
) -> WorkoutPlanResponse:
    """
    Принять план, отметить сделанным или пропустить.

    `done` добавляет в тренировку дня выполненные подходы, паттерны и текст и
    пересчитывает состояние; `skipped` ставит пропуск. Повтор того же статуса
    день не трогает. Уход со статуса возвращает день таким, каким он был, — если
    после плана его не правил человек.

    Принять предложенный или пропущенный план с движением, закрытым жалобой, —
    422 с причиной, как у `PUT`: жалоба могла открыться после предложения.
    `done` и возврат из `done` жалоба не останавливает: это факт и его отмена.
    """
    row = await _held_or_404(db, on)
    if body.status == WORKOUT_ACCEPTED and row.status in (
        WORKOUT_PROPOSED,
        WORKOUT_SKIPPED,
    ):
        complaints = await training_crud.list_complaints(db, open_only=True)
        _refuse_if_closed(
            ((one["name"], one["pattern"]) for one in row.exercises),
            [one.area for one in complaints],
        )
    return _plan(await workout_crud.set_status(db, row, body.status))


@router.put("/training/plan/{on}/progress", response_model=WorkoutPlanResponse)
async def put_workout_progress(
    on: date, body: WorkoutProgressIn, db: AsyncSession = Depends(get_db)
) -> WorkoutPlanResponse:
    """
    Записать выполненные подходы: по числу на движение, в порядке плана.

    422 — длина не совпала с числом движений или подходов больше, чем в плане.
    """
    row = await _held_or_404(db, on)
    if len(body.done_sets) != len(row.exercises):
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=(
                f"В плане движений: {len(row.exercises)}, "
                f"а чисел прислано: {len(body.done_sets)}."
            ),
        )
    for count, exercise in zip(body.done_sets, row.exercises):
        if not 0 <= count <= exercise["sets"]:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail=(
                    f"{exercise['name']}: выполненных подходов может быть от 0 "
                    f"до {exercise['sets']}."
                ),
            )
    return _plan(await workout_crud.set_progress(db, row, body.done_sets))
