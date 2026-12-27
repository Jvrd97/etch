# [review:need-review] PHASE-03/92, PHASE-03/325
# summary: the gates of `/train` — an open shoulder complaint takes pull-ups out of the offer and closing it puts them back, a heavy pattern trained yesterday is not offered today, sixteen sets close a pattern, two near-failure days soften the week and two skipped days cut the volume of the return
# summary: PHASE-03/325 — the widened catalogue keeps the twelve old names, a reason names the area of the catalogue and never the words of the complaint, and a written name is matched through case, «ё» and an added detail
"""Гейты подбора: что убирается из предложения и по какой причине."""

from datetime import date

import pytest

from app.models.training import PATTERNS
from app.training.gates import (
    AREA_STEMS,
    CATALOGUE,
    GATE_COMPLAINT,
    GATE_HEAVY_48H,
    GATE_NEAR_FAILURE,
    GATE_RETURN,
    GATE_WEEK_VOLUME,
    RETURN_VOLUME_FACTOR,
    RIR_HARD,
    RIR_RETURN,
    RIR_SOFT,
    WEEK_SETS_LIMIT,
    complaint_reason,
    suggest,
)
from app.training.state import TrainingSnapshot, week_start

TODAY = date(2026, 8, 30)
YESTERDAY = date(2026, 8, 29)
PULLUPS = "подтягивания"
AUSTRALIAN = "австралийские тяги"


def snapshot(**patch: object) -> TrainingSnapshot:
    """A body with nothing wrong with it, patched one fact at a time."""
    base: dict[str, object] = {
        "as_of": TODAY,
        "week_starts_on": week_start(TODAY),
    }
    base.update(patch)
    return TrainingSnapshot(**base)  # type: ignore[arg-type]


def fired(codes: object) -> set[str]:
    """Gate codes of a suggestion, as a set for order-free comparison."""
    return {gate.code for gate in codes}  # type: ignore[attr-defined]


def test_open_shoulder_complaint_removes_pullups() -> None:
    # Приёмка тикета: жалоба «левое плечо» убирает подтягивания. Совпадение по
    # области, а не по названию упражнения — «левое плечо» содержит «плечо».
    offer = suggest(snapshot(open_complaints=("левое плечо",)))

    assert PULLUPS not in offer.exercises
    assert GATE_COMPLAINT in fired(offer.gates)
    assert any(one.exercise == PULLUPS for one in offer.excluded)


def test_horizontal_pull_survives_a_shoulder_complaint() -> None:
    # Канон снимает вертикальную тягу и жимы над головой, а не тягу вообще:
    # горизонтальная тяга в безболезненной амплитуде остаётся.
    offer = suggest(snapshot(open_complaints=("левое плечо",)))

    assert AUSTRALIAN in offer.exercises


def test_closing_the_complaint_brings_pullups_back() -> None:
    # Вторая половина той же приёмки: закрытие жалобы — это снимок без области,
    # и предложение возвращается само, без второго правила.
    offer = suggest(snapshot(open_complaints=()))

    assert PULLUPS in offer.exercises
    assert offer.excluded == ()


def test_heavy_pattern_trained_yesterday_is_not_offered_today() -> None:
    # Приёмка тикета: сорок восемь часов между тяжёлыми повторами паттерна.
    offer = suggest(snapshot(last_heavy_pull=YESTERDAY))

    assert PULLUPS not in offer.exercises
    assert AUSTRALIAN not in offer.exercises
    assert GATE_HEAVY_48H in fired(offer.gates)


def test_heavy_pattern_two_days_ago_is_offered_again() -> None:
    offer = suggest(snapshot(last_heavy_pull=date(2026, 8, 28)))

    assert PULLUPS in offer.exercises
    assert GATE_HEAVY_48H not in fired(offer.gates)


def test_a_pattern_at_the_weekly_ceiling_gives_way() -> None:
    offer = suggest(snapshot(week_sets={"push": WEEK_SETS_LIMIT}))

    assert "отжимания" not in offer.exercises
    assert GATE_WEEK_VOLUME in fired(offer.gates)
    assert PULLUPS in offer.exercises


def test_two_near_failure_days_soften_the_rest_of_the_week() -> None:
    offer = suggest(snapshot(near_failure_days=(date(2026, 8, 24), date(2026, 8, 25))))

    assert offer.rir == RIR_SOFT
    assert GATE_NEAR_FAILURE in fired(offer.gates)


def test_two_skipped_days_cut_the_volume_of_the_return() -> None:
    offer = suggest(snapshot(skipped_days=2))

    assert offer.rir == RIR_RETURN
    assert offer.volume_factor == RETURN_VOLUME_FACTOR
    assert GATE_RETURN in fired(offer.gates)


def test_a_clean_body_gets_the_whole_catalogue_at_full_intensity() -> None:
    offer = suggest(snapshot())

    assert offer.rir == RIR_HARD
    assert offer.volume_factor == 1.0
    assert offer.gates == ()
    assert PULLUPS in offer.exercises


def test_every_exclusion_carries_the_gate_that_made_it() -> None:
    # Список без объяснения — ровно тот ответ, из-за которого предложение
    # читается как «нелогично»; проверяем, что причина есть у каждой строки.
    offer = suggest(snapshot(open_complaints=("плечо",), last_heavy_pull=YESTERDAY))

    assert offer.excluded
    for one in offer.excluded:
        assert one.gate
        assert one.reason


# --- the catalogue and the names (`#325`) ------------------------------------

OLD_NAMES = {
    "подтягивания",
    "австралийские тяги",
    "тяга гантели в наклоне",
    "отжимания",
    "жим гантелей стоя",
    "отжимания на брусьях",
    "присед",
    "румынская тяга",
    "болгарский сплит",
    "планка",
    "скручивания",
    "ходьба или велосипед",
}


def test_the_catalogue_is_wide_and_keeps_the_old_names() -> None:
    names = [one.name for one in CATALOGUE]

    assert 25 <= len(names) <= 30
    assert len(set(names)) == len(names)
    assert OLD_NAMES <= set(names)
    assert {one.pattern for one in CATALOGUE} == set(PATTERNS)


def test_every_pattern_survives_any_single_complaint() -> None:
    # A complaint takes movements out, not the whole training: whatever one area
    # hurts, at least two movements are left to build a day from.
    for area in {area for one in CATALOGUE for area in one.areas}:
        offer = suggest(snapshot(open_complaints=(area,)))

        assert len(offer.exercises) >= 2, area
        assert offer.excluded, area


def test_a_reason_names_the_area_and_not_the_words_of_the_complaint() -> None:
    # The reason is stored with the plan and read by the MCP client, that is by
    # a model; the sentence the person wrote stays in `body_complaint`.
    offer = suggest(snapshot(open_complaints=("левое плечо, щёлкает после брусьев",)))

    reasons = [one.reason for one in offer.excluded] + [g.reason for g in offer.gates]
    assert reasons
    assert all("плечо" in reason for reason in reasons)
    assert not any("щёлкает" in reason or "левое" in reason for reason in reasons)


SHOULDER = ("левое плечо",)
KNEE = ("правое колено",)


@pytest.mark.parametrize(
    ("name", "pattern"),
    [
        ("Подтягивания ", "pull"),
        ("подтягивания с весом", "pull"),
        # A movement of its own, not a detail of «отжимания».
        ("отжимания на брусьях", "push"),
        # Every movement of the line is asked, in either order.
        ("австралийские тяги + подтягивания", "pull"),
        ("подтягивания, потом австралийские тяги", "pull"),
        ("австралийские подтягивания и подтягивания", "pull"),
    ],
)
def test_a_written_movement_is_closed(name: str, pattern: str) -> None:
    reason = complaint_reason(name, pattern, SHOULDER)

    assert reason is not None
    assert "плечо" in reason


@pytest.mark.parametrize(
    ("name", "pattern"),
    [
        ("отжимания", "push"),
        ("австралийские тяги", "pull"),
        # The same movement under its other name, not a detail of «подтягивания».
        ("Австралийские подтягивания", "pull"),
        ("бильярд", "cardio"),
    ],
)
def test_a_written_movement_stays_open(name: str, pattern: str) -> None:
    assert complaint_reason(name, pattern, SHOULDER) is None


def test_an_unknown_name_is_closed_when_its_whole_pattern_is() -> None:
    # Both runs of the catalogue load the knee, so «бег» under any name does.
    for name in ("бег", "пробежка", "кросс по парку"):
        reason = complaint_reason(name, "run", KNEE)
        assert reason is not None, name
        assert "колено" in reason
        assert "правое" not in reason

    # The knee closes some of the legs and none of the core.
    assert complaint_reason("жим ногами", "legs", KNEE) is None
    assert complaint_reason("пилатес", "core", KNEE) is None
    assert complaint_reason("бег", "run", SHOULDER) is None
    assert complaint_reason("бег", "run", ()) is None


@pytest.mark.parametrize(
    ("complaint", "name"),
    [
        ("колени", "присед"),
        ("болит под коленом", "присед"),
        ("коленный сустав", "присед"),
        ("боль в плече", PULLUPS),
        ("Плечи забиты", PULLUPS),
        ("левый локтевой сустав", PULLUPS),
        ("тянет в локте", PULLUPS),
        ("потянул запястья", "отжимания"),
        ("лучезапястный сустав", "отжимания"),
        ("прострел в пояснице", "румынская тяга"),
        ("поясничный отдел", "румынская тяга"),
        ("подвернул голеностопный", "скакалка"),
        ("защемило шею", "скручивания"),
        ("шейный отдел", "скручивания"),
    ],
)
def test_an_inflected_complaint_fires_the_gate(complaint: str, name: str) -> None:
    offer = suggest(snapshot(open_complaints=(complaint,)))

    assert name not in offer.exercises


@pytest.mark.parametrize(
    "complaint",
    [
        "бильярд",
        "поколение",
        "предплечье",
        "потерял наколенник",
        "нужно пояснение",
        "протеиновый шейк",
        "пояс",
        "локация",
        "",
    ],
)
def test_a_word_that_only_looks_like_an_area_closes_nothing(complaint: str) -> None:
    assert suggest(snapshot(open_complaints=(complaint,))).excluded == ()


def test_every_area_of_the_catalogue_has_its_stems() -> None:
    used = {area for one in CATALOGUE for area in one.areas}

    assert used == set(AREA_STEMS)
    for area in used:
        assert suggest(snapshot(open_complaints=(area,))).excluded, area
