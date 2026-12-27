# [review:need-review] PHASE-03/326
# summary: the owner's password hash — verifies the right password only, survives a .env file, refuses a weakened or broken string, treats composed and decomposed letters alike, does not work through a text of any length
from __future__ import annotations

import time
import unicodedata

import pytest

from app.password import (
    MAX_PASSWORD_LENGTH,
    MIN_PASSWORD_LENGTH,
    PasswordHash,
    hash_password,
)


def test_only_the_right_password_verifies() -> None:
    stored = PasswordHash.parse(hash_password("correct horse battery"))

    assert stored.verify("correct horse battery")
    assert not stored.verify("correct horse batterY")
    assert not stored.verify("")


def test_two_hashes_of_one_password_differ() -> None:
    assert hash_password("correct horse battery") != hash_password(
        "correct horse battery"
    )


def test_hash_survives_a_compose_env_file() -> None:
    """Compose interpolates `$` in `.env`; a hash carrying one arrives damaged."""
    assert "$" not in hash_password("correct horse battery")


def test_letters_typed_on_another_keyboard_still_match() -> None:
    composed = unicodedata.normalize("NFC", "крепкий ёжик")
    decomposed = unicodedata.normalize("NFD", composed)
    assert composed != decomposed

    assert PasswordHash.parse(hash_password(composed)).verify(decomposed)


@pytest.mark.parametrize(
    "broken",
    [
        "",
        "plain password",
        "scrypt:32768:8:3:zz:zz",
        "bcrypt:32768:8:3:00:00",
        # Parameters low enough to make guessing cheap.
        "scrypt:2:8:1:" + "00" * 16 + ":" + "00" * 32,
        "scrypt:32768:8:3::" + "00" * 32,
        "scrypt:32768:8:3:" + "00" * 16 + ":",
    ],
)
def test_a_broken_hash_is_refused_without_repeating_it(broken: str) -> None:
    with pytest.raises(ValueError) as refused:
        PasswordHash.parse(broken)
    if broken:
        assert broken not in str(refused.value)


def test_a_short_password_is_refused() -> None:
    with pytest.raises(ValueError):
        hash_password("x" * (MIN_PASSWORD_LENGTH - 1))


def test_a_text_instead_of_a_password_is_not_worked_through() -> None:
    """Normalizing this one takes seconds and holds the whole process meanwhile."""
    text = "\u0315\u0316" * 60_000
    stored = PasswordHash.parse(hash_password("correct horse battery"))

    started = time.perf_counter()
    assert not stored.verify(text)
    with pytest.raises(ValueError):
        hash_password(text)
    assert time.perf_counter() - started < 0.5

    longest = "x" * MAX_PASSWORD_LENGTH
    assert PasswordHash.parse(hash_password(longest)).verify(longest)
