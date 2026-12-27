# [review:need-review] PHASE-03/326
# summary: the owner's password hash — verifies the right password only, survives a .env file, refuses a weakened or broken string, treats composed and decomposed letters alike
from __future__ import annotations

import unicodedata

import pytest

from app.password import MIN_PASSWORD_LENGTH, PasswordHash, hash_password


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
