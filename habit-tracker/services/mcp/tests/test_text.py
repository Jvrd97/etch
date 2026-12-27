# [review:need-review] PHASE-03/326
# summary: text of the database on its way to a model — a dose hides every number of its line however it is written, invisible characters do not shield it, ordinary numbers stay, only listed units carry a button's number, and no input makes the patterns slow
from __future__ import annotations

import time

import pytest

from app.text import HIDDEN_DOSE, clean_text, is_shown_unit, names_a_dose

# More than a request can carry. Linear work on it takes a fraction of a second.
LONG = 256_000
BUDGET_S = 2.0


@pytest.mark.parametrize(
    "dose",
    [
        "400 мг",
        "400мг",
        "1,5 г",
        "5 000 МЕ",
        "5 тыс. МЕ",
        "5к МЕ",
        "2 капсулы",
        "две таблетки",
        "по одной таблетке",
        "полтаблетки",
        "10 капель",
        "４００ мг",
        "400 mcg",
        # Letters of the other alphabet that look the same.
        "400 мсg",
        "400 mг",
        "400–600 мг",
        "400-600 мг",
        "400/200 мг",
        "2х400 мг",
        "2 x 400 мг",
        "400 мг x 2",
        "400 мг, потом ещё 200",
        "две по 400 мг",
        "двести пятьдесят мг",
        "400 (мг)",
        "мг: 400",
        "400-мг",
        "400_мг",
        "400 м.г.",
        "2 caps",
        "2 tablets",
        "2 саше",
        "1 мерная ложка",
        # Characters nobody sees between the digits, the space and the unit.
        "4\u200b00 mg",
        "400\u2060 \u200bм\u00adг",
        "400\u3164мг",
        "400\u2800мг",
        "400 м\u034fг",
        "400 м\ufe0fг",
        "400 м\U000e0101г",
        "400 м г",
        "5000 I.E.",
        "2 Kapseln",
        "½ таблетки",
        "2 шт.",
        "5кМЕ",
        "400 миллиграм",
        "400 милиграм",
        "5 грам",
        "50 микрограм",
        "5 тыс.ед",
        "5 тыс.мл",
        "5 тыс.капель",
        "5 тысячмг",
        "2 кап.",
        "5000 М.Е.",
        "5000 I.U.",
        "400 мгр",
    ],
)
def test_a_dose_hides_every_number_of_the_line(dose: str) -> None:
    masked = clean_text(f"Магний {dose} перед сном")

    assert HIDDEN_DOSE in masked
    assert masked.startswith("Магний")
    assert masked.endswith("перед сном")
    assert not any(ch.isdigit() for ch in masked)
    for word in ("две", "двести", "пятьдесят", "одной"):
        assert word not in masked


@pytest.mark.parametrize(
    "text",
    [
        "Пройти 10 000 шагов",
        "Подъём в 6:00, ёлка",
        "Отчёт за 2026 г.",
        "Бег 5 км, пульс 150",
        "3 подхода по 12",
        "Две встречи и один звонок",
        "Прочитать 400–600 страниц",
        "Повесить 3 грамоты",
        "Две программы и 5 капитанов",
        "Купить 5 кед",
        "Одна таблетница на неделю",
        "Выпить 2 л воды",
    ],
)
def test_an_ordinary_number_is_left_alone(text: str) -> None:
    assert clean_text(text) == text


def test_hidden_characters_do_not_reach_the_model() -> None:
    hidden = "План\u202e\u2066\u200b\U000e0041\x1b[31m\x00\u3164\u2800 дня\r\n\tвторая\nстрока"

    assert clean_text(hidden) == "План[31m дня вторая строка"
    # Variation selectors: 256 of them, enough to spell any bytes unseen.
    assert clean_text("План\ufe00\U000e0141\U000e0152 дня") == "План дня"


def test_a_long_text_is_cut() -> None:
    cut = clean_text("слово " * 1000, limit=50)

    assert len(cut) <= 50
    assert cut.endswith("…")
    assert clean_text(cut, limit=50) == cut


def test_a_cut_does_not_split_a_dose_from_its_unit() -> None:
    for before in range(30, 60):
        cut = clean_text("а" * before + " 400 мг магния", limit=50)
        assert "4" not in cut


@pytest.mark.parametrize(
    "seed",
    [
        "1тысяч",
        "1тыс",
        "1 тысячами ",
        "1",
        "1 ",
        "1 000 ",
        "1,1",
        "1/1",
        "1-",
        "тысяч",
        "тысяч ",
        "полтаблет",
        "пол-",
        "половин",
        "половин ",
        "четвертин ",
        "четверть ",
        "треть",
        "треть ",
        "таблет",
        "1таблет",
        "капсул ",
        "1миллиграмм",
        "1 мерная ",
        "одна ",
        "двести ",
        "мг ",
        "1м.",
        "\u200b",
        "\u0306",
        " ",
        "а",
        # Normalizing a run of marks as a whole sorts them by insertion.
        "\u0315\u0316",
        "\U0001d16d\U0001d165",
        "и\u0306",
        "[доза скрыта]",
        "[доза скрыта] ",
        "1 x ",
        "5 тыс.",
        "5тысячмг",
        "грам",
        "1грам",
        "1 миллиграм ",
        "2 кап.",
        "1 М.",
        "1 I.",
        "1мгр",
        "четвертиночками ",
        "1,2000 ",
    ],
)
def test_no_input_makes_the_patterns_slow(seed: str) -> None:
    """
    One registration with a long name once held the event loop for seconds.

    The length doubles up to LONG. Quadratic work takes four times longer at each
    step, so this fails within seconds of crossing the budget and never hangs.
    """
    length = LONG
    while length > 2_000:
        length //= 2
    while length <= LONG:
        text = seed * (length // len(seed))
        started = time.perf_counter()
        names_a_dose(text)
        clean_text(text, limit=60)
        assert time.perf_counter() - started < BUDGET_S, f"{length} characters"
        length *= 2


@pytest.mark.parametrize(
    ("unit", "shown"),
    [
        ("раз", True),
        ("Мин.", True),
        ("км", True),
        ("шагов", True),
        ("h", True),
        ("л", True),
        ("литра", True),
        ("р\u200bаз", True),
        # Not on the list, whatever they are: a pill is counted in pieces too.
        ("мг", False),
        ("м\u200bг", False),
        ("МЕ", False),
        ("капс.", False),
        ("шт", False),
        ("scoop", False),
        ("мл", False),
        ("", False),
    ],
)
def test_only_listed_units_let_a_number_out(unit: str, shown: bool) -> None:
    assert is_shown_unit(unit) is shown
