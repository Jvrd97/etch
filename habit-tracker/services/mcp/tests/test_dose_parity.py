# [review:need-review] PHASE-03/326
# summary: whatever the backend's dose guard calls a dose is one here too — its own phrases read from its test file, and every number, unit and ending of its patterns put together
"""
The patterns of `app.text` are a wider copy of `backend/app/llm/dose_guard.py`.

The copy is needed because the two services ship as separate images. These tests
read the original from the repository, so a form added there fails here until the
copy has it too.
"""

from __future__ import annotations

import ast
import importlib.util
from collections.abc import Callable
from itertools import product
from pathlib import Path

import pytest

from app.text import HIDDEN_DOSE, clean_text, names_a_dose

BACKEND = Path(__file__).parents[2] / "backend"
GUARD = BACKEND / "app/llm/dose_guard.py"
GUARD_TESTS = BACKEND / "tests/test_dose_guard.py"

NUMBERS = ("400", "5 000", "1,5", "1/2", "½", "утром,400", "5 тыс.", "5 тыс", "5 тысяч")
NUMBER_WORDS = ("ноль", "одну", "двумя", "по трём", "сорок", "двести", "тысячного")
GRAM_ENDINGS = ("", "а", "ов", "ам", "ами", "ах", "у", "ом", "е", "ы")
GRAMS = tuple(
    f"{prefix}{root}{ending}"
    for prefix, root, ending in product(
        ("", "мили", "милли", "микро", "микр"), ("грам", "грамм"), GRAM_ENDINGS
    )
)
UNITS = (
    *GRAMS,
    *("мг", "mg", "мg", "мкг", "mcg", "мсg", "ug", "µg", "МЕ", "ME", "IU", "мл"),
    *("г", "g", "гр", "ед", "единиц", "единицами", "табл", "таб", "капс"),
    *("таблетка", "таблетками", "таблеткою", "капсул", "капсулою", "капель"),
    *("каплями", "ампула", "ампулах", "пилюль", "пилюлями"),
)
PARTS = tuple(
    f"{part} {pack}"
    for part, pack in product(
        ("половину", "половинкой", "четверть", "четвертинками", "треть"),
        ("таблетки", "капсулы", "ампулы", "пилюли", "таблеточки"),
    )
)


@pytest.fixture(scope="module")
def guarded() -> Callable[[str], bool]:
    spec = importlib.util.spec_from_file_location("dose_guard", GUARD)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    found: Callable[[str], bool] = module.names_a_dose
    return found


def test_the_phrases_of_the_guard_are_doses_here(
    guarded: Callable[[str], bool],
) -> None:
    tree = ast.parse(GUARD_TESTS.read_text(encoding="utf-8"))
    phrases = [
        node.value
        for node in ast.walk(tree)
        if isinstance(node, ast.Constant) and isinstance(node.value, str)
    ]
    doses = [phrase for phrase in phrases if guarded(phrase)]
    assert len(doses) > 100

    assert [one for one in doses if not names_a_dose(one)] == []
    assert [one for one in doses if HIDDEN_DOSE not in clean_text(one)] == []


@pytest.mark.parametrize("space", ["", " ", "\u00a0", "\u200b"])
def test_every_number_with_every_unit_of_the_guard_is_a_dose_here(
    guarded: Callable[[str], bool], space: str
) -> None:
    said = [
        *(f"{number}{space}{unit}" for number, unit in product(NUMBERS, UNITS)),
        *(f"{word} {unit}" for word, unit in product(NUMBER_WORDS, UNITS)),
        *PARTS,
        *("полтаблетки", "пол-капсулы", "полпилюли"),
        # A comma or three digits in front make it a number and not a year.
        *("5,2000 г", "100.2000 г", "1⁄2000 г"),
    ]
    doses = [f"Магний {one} утром" for one in said if guarded(f"Магний {one} утром")]
    assert len(doses) > len(UNITS) * len(NUMBER_WORDS)

    assert [one for one in doses if not names_a_dose(one)] == []
    left = [one for one in doses if any(ch.isdigit() for ch in clean_text(one))]
    assert left == []
