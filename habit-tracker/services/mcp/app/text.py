# [review:need-review] PHASE-03/326
# summary: what happens to a piece of the owner's text before a model reads it — invisible characters dropped first, then a line that names a dose loses all its numbers, one line, capped length; every step is linear in the input; plus the list of units a button's number may leave with
"""
Free text on its way out.

Two things must not ride along inside an ordinary title. A dose: the owner keeps
supplements private, yet «Магний 400 мг» is a natural plan line. And characters a
person does not see: a model reads them, so they are where a planted instruction
would hide, and between «400» and «мг» they would shield the dose from a pattern.

A line that names a dose anywhere loses every number in it, digits and words
alike: «400–600 мг», «2х400 мг» and «400 мг x 2» are one dose each, and guessing
which number belongs to it is how the other one gets out.

The patterns grew out of `backend/app/llm/dose_guard.py`, which this service
cannot import because it ships as its own image, and are wider than those. A
number without any unit («Магний 400») is not recognised, there or here.

Anyone on the internet can send a client name through here. So no pattern has an
unbounded repeat that may fail after running, and the text is never normalized as
a whole: sorting a long run of combining marks takes quadratic time.
"""

from __future__ import annotations

import re
import unicodedata

HIDDEN_DOSE = "[доза скрыта]"
MAX_TEXT = 500
ELLIPSIS = "…"

# Control, format, unassigned, private-use: nothing a title is written with.
_DROPPED = frozenset({"Cc", "Cf", "Cn", "Co", "Cs"})
# Blank by design, though Unicode files them under letters, symbols and marks.
_BLANKS = frozenset(
    "\u034f\u115f\u1160\u17b4\u17b5\u180b\u180c\u180d\u180f\u2800\u3164\uffa0"
)
# They pick the look of the character before them, and can spell a hidden text.
_VARIATION_SELECTORS = (range(0xFE00, 0xFE10), range(0xE0100, 0xE01F0))
_COMBINING = "Mn"
_BREVE = "\u0306"
_SHORT_I = {"и": "й", "И": "Й"}

_LETTER = r"[^\W\d_]"
_NOT_IN_WORD = rf"(?<!{_LETTER})"
_WORD_ENDS = rf"(?!{_LETTER})"
_ENDING = r"[а-я]{0,6}"
_GAP = r"[\s_(\-–—]{0,3}"
_NUMBER_WORD = (
    rf"{_NOT_IN_WORD}"
    r"(?:одн(?:а|у|о|ой|ого|ому|им|ою)|один|"
    r"дв(?:а|е|ух|ум|умя)|тр(?:и|ех|ем|емя)|четыр(?:е|ех|ем|ьмя)|"
    r"пят(?:ь|и|ью)|шест(?:ь|и|ью)|сем(?:ь|и|ью)|восем(?:ь|ью)|восьми|"
    r"девят(?:ь|и|ью)|десят(?:ь|и|ью)|"
    r"(?:одиннадцат|двенадцат|тринадцат|четырнадцат|пятнадцат|шестнадцат|"
    r"семнадцат|восемнадцат|девятнадцат|двадцат|тридцат)(?:ь|и|ью)|"
    r"сорок|сорока|(?:пят|шест|сем|восем)ьдесят|(?:пят|шест|сем|восьм)идесяти|"
    r"девяност[оа]|сто|ста|двест[иь]|двухсот|триста|трехсот|четыреста|четырехсот|"
    r"пятьсот|пятисот|шестьсот|шестисот|семьсот|семисот|восемьсот|восьмисот|"
    r"девятьсот|девятисот|тысяч[а-я]{0,3}|полтора|полторы|полутора)"
    rf"{_WORD_ENDS}"
)
_THOUSANDS = rf"(?:\s?(?:тыс(?:яч[а-я]{{0,3}})?\.?|[кk]){_WORD_ENDS})?"

# Units of a dose and of nothing else: a number anywhere in the line is enough.
# «ме» only in Cyrillic, because «me» is an English word.
_DOSE_ONLY = (
    rf"{_NOT_IN_WORD}"
    r"(?:[мm]\.?[гg]|[мm]\.?[кk]\.?[гg]|[мm][сc][гg]|[uμ][гg]|[кk]?ме|[кk]?iu)"
    rf"{_WORD_ENDS}"
)
# Units with other uses: only right after their number.
_COUNTED = (
    r"(?:"
    r"[мm][\s.]{1,2}(?:[кk][\s.]{1,2})?[гg]|"
    rf"милл?играмм{_ENDING}|микро?грамм{_ENDING}|грамм{_ENDING}|гр|"
    rf"[мm][еe]|i\.?e|ед|единиц{_ENDING}|[мm][лl]|миллилитр{_ENDING}|"
    rf"таблет{_ENDING}|табл|таб|капсул{_ENDING}|капс|капл{_ENDING}|капель|"
    rf"ампул{_ENDING}|пилюл{_ENDING}|саше|шипуч{_ENDING}|порци{_ENDING}|"
    rf"шт|штук{_ENDING}|(?:(?:мерн|чайн|столов){_ENDING}\s)?ложк{_ENDING}|ложек|"
    rf"(?:ч|ст)\.\s?(?:л|ложк{_ENDING})|"
    r"capsules?|caps?|tablets?|tabs?|pills?|softgels?|drops?|scoops?|sachets?|"
    r"kapseln?|tabletten?|tropfen"
    rf"){_WORD_ENDS}"
)
# «в 2026 г.» is a year, not two kilograms: the digit must not end one.
_GRAMS = rf"(?<!(?<!\d)(?:19|20)\d)\d{_GAP}[гg]{_WORD_ENDS}"
_PACK = rf"(?:таблет|капсул|ампул|пилюл){_ENDING}"
_PART_OF_PACK = (
    rf"{_NOT_IN_WORD}(?:пол-?|(?:половин|четверт|трет){_ENDING}\s){_PACK}{_WORD_ENDS}"
)

_DOSE_UNIT = re.compile(_DOSE_ONLY, re.IGNORECASE)
_ANY_NUMBER = re.compile(rf"\d|{_NUMBER_WORD}", re.IGNORECASE)
_COUNTED_DOSE = re.compile(
    rf"(?:\d|{_NUMBER_WORD}){_THOUSANDS}{_GAP}{_COUNTED}|{_GRAMS}|{_PART_OF_PACK}",
    re.IGNORECASE,
)
_HIDEABLE = re.compile(
    rf"(?:\d+(?:[.,/⁄]\d+)*|{_NUMBER_WORD}){_THOUSANDS}|{_PART_OF_PACK}",
    re.IGNORECASE,
)
_ONE_HIDDEN = (
    rf"{re.escape(HIDDEN_DOSE)}(?:{_GAP}(?:{_COUNTED}|{_DOSE_ONLY}|[гg]{_WORD_ENDS}))?"
)
_HIDDEN_RUN = re.compile(
    rf"{_ONE_HIDDEN}(?:[\sxх×*/+,\-–—]{{0,3}}{_ONE_HIDDEN})*", re.IGNORECASE
)

# What a button counts that cannot be a dose. Pieces and millilitres are not here:
# pills are counted in pieces and drops are measured in millilitres.
_SHOWN_UNIT = re.compile(
    r"раза?|разы|минут[аы]?|мин|час(?:а|ов)?|ч|секунд[аы]?|сек|"
    r"км|метр(?:а|ов)?|м|кг|шаг(?:а|и|ов)?|страниц[аы]?|стр|"
    r"повтор(?:а|ы|ов|ени[еяй])?|подход(?:а|ы|ов)?|круг(?:а|и|ов)?|%|"
    r"min|h|sec|km|kg|steps|reps",
    re.IGNORECASE,
)


def _is_unseen(ch: str) -> bool:
    if ch.isspace():
        return False
    return (
        unicodedata.category(ch) in _DROPPED
        or ch in _BLANKS
        or any(ord(ch) in selectors for selectors in _VARIATION_SELECTORS)
    )


def _seen(text: str) -> str:
    """What a person sees of the text, in one line."""
    return " ".join("".join(ch for ch in text if not _is_unseen(ch)).split())


def _fold(text: str) -> str:
    """Compatibility forms and accents undone, so one pattern covers every spelling."""
    kept: list[str] = []
    for ch in text:
        for part in unicodedata.normalize("NFKD", ch):
            if unicodedata.category(part) != _COMBINING:
                kept.append(part)
            # Without its breve «одной» would lose its ending.
            elif part == _BREVE and kept and kept[-1] in _SHORT_I:
                kept[-1] = _SHORT_I[kept[-1]]
    return "".join(kept)


def names_a_dose(line: str) -> bool:
    """Whether a folded line says how much of something is taken."""
    if _COUNTED_DOSE.search(line):
        return True
    return bool(_DOSE_UNIT.search(line) and _ANY_NUMBER.search(line))


def is_shown_unit(unit: str) -> bool:
    """Whether a number in this unit may leave: only a unit known not to be a dose."""
    return _SHOWN_UNIT.fullmatch(_fold(_seen(unit)).removesuffix(".")) is not None


def clean_text(text: str, *, limit: int = MAX_TEXT) -> str:
    seen = _seen(text)
    folded = _fold(seen)
    # The folded copy loses «ё» and accents, so it is used only when it has to be.
    if names_a_dose(folded):
        seen = _HIDDEN_RUN.sub(HIDDEN_DOSE, _HIDEABLE.sub(HIDDEN_DOSE, folded))
    if len(seen) > limit:
        return seen[: limit - len(ELLIPSIS)].rstrip() + ELLIPSIS
    return seen
