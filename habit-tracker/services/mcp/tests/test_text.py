# [review:need-review] PHASE-03/326
# summary: text of the database on its way to a model — doses masked however they are written, invisible and control characters gone, length capped, ordinary numbers left alone
from __future__ import annotations

import pytest

from app.text import HIDDEN_DOSE, clean_text, is_dose_unit


@pytest.mark.parametrize(
    "dose",
    [
        "400 мг",
        "400мг",
        "1,5 г",
        "5 000 МЕ",
        "5 тыс. МЕ",
        "2 капсулы",
        "две таблетки",
        "по одной таблетке",
        "полтаблетки",
        "10 капель",
        "4\u200b00 mg",
        "４００ мг",
        "400 mcg",
    ],
)
def test_a_dose_is_masked_and_the_rest_stays(dose: str) -> None:
    masked = clean_text(f"Магний {dose} перед сном")

    assert HIDDEN_DOSE in masked
    assert masked.startswith("Магний")
    assert masked.endswith("перед сном")
    assert not any(ch.isdigit() for ch in masked)


@pytest.mark.parametrize(
    "text",
    [
        "Пройти 10 000 шагов",
        "Подъём в 6:00, ёлка",
        "Отчёт за 2026 г.",
        "Бег 5 км, пульс 150",
        "3 подхода по 12",
    ],
)
def test_an_ordinary_number_is_left_alone(text: str) -> None:
    assert clean_text(text) == text


def test_hidden_characters_do_not_reach_the_model() -> None:
    hidden = "План\u202e\u2066\u200b\U000e0041\x1b[31m\x00 дня\r\n\tвторая\nстрока"

    assert clean_text(hidden) == "План[31m дня вторая строка"


def test_a_long_text_is_cut() -> None:
    cut = clean_text("слово " * 1000, limit=50)

    assert len(cut) <= 50
    assert cut.endswith("…")
    assert clean_text(cut, limit=50) == cut


@pytest.mark.parametrize(
    ("unit", "dose"),
    [("мг", True), ("МЕ", True), ("капс.", True), ("раз", False), ("км", False)],
)
def test_units_of_a_dose_are_known(unit: str, dose: bool) -> None:
    assert is_dose_unit(unit) is dose
