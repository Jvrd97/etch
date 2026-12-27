# [review:need-review] PHASE-03/326
# summary: what happens to a piece of the owner's text before a model reads it — doses masked by the patterns of the backend's dose guard, invisible characters dropped, one line, capped length
"""
Free text on its way out.

Two things must not ride along inside an ordinary title. A dose: the owner keeps
supplements private, yet «Магний 400 мг» is a natural plan line. And characters a
person does not see: a model reads them, so they are where a planted instruction
would hide.

The dose patterns are those of `backend/app/llm/dose_guard.py`, which this
service cannot import: it ships as its own image. A number without a unit
(«Магний 400») is not recognised, there or here.
"""

from __future__ import annotations

import re
import unicodedata

HIDDEN_DOSE = "[доза скрыта]"
MAX_TEXT = 500
ELLIPSIS = "…"

# Control, invisible, unassigned, private-use: nothing a title is written with.
_DROPPED = frozenset({"Cc", "Cf", "Cn", "Co", "Cs"})
_COMBINING = "Mn"
_BREVE = "\u0306"
_I_LETTERS = "иИ"

_NUMBER = r"(?<!\d)(?<!\d[.,])\d+(?: \d{3}){0,4}(?:[.,/⁄]\d+)?"
_THOUSANDS = r"(?:\s*(?:тыс(?:\.|(?!\w))|тысяч\w*))?"
_GRAM_ENDING = r"(?:а|ов|ам|ами|ах|у|ом|е|ы)?"
_UNIT = (
    r"(?:"
    r"[мm][гg]|[мm][кk][гg]|[мm][сc][гg]|[uμ][гg]|[мm][еe]|iu|[мm][лl]|"
    rf"милл?играмм?{_GRAM_ENDING}|микро?грамм?{_GRAM_ENDING}|грамм?{_GRAM_ENDING}|"
    r"гр(?!\w)|"
    r"ед(?:иниц(?:а|ы|у|е|ей|ею|ам|ами|ах)?)?|"
    r"таблет(?:ка|ки|ку|ке|ок|кам|ками|ках|кой|кою)|табл(?!\w)|таб(?!\w)|"
    r"капсул(?:а|ы|у|е|ой|ою|ам|ами|ах)?|капс(?!\w)|"
    r"капл(?:я|и|ю|е|ей|ею|ям|ями|ях)|капель|"
    r"ампул(?:а|ы|у|е|ой|ою|ам|ами|ах)?|пилюл(?:я|и|ю|е|ей|ею|ям|ями|ях|ь)"
    r")"
)
# «в 2026 г.» is a year, not two kilograms.
_YEAR_BEFORE_G = r"(?:\d{1,2}[./])?(?:19|20)\d{2}\s*[гg](?!\w)"
_NUMBER_WORDS = (
    r"(?:одн(?:а|у|о|ой|ого|ому|им|ою)|один|"
    r"дв(?:а|е|ух|ум|умя)|тр(?:и|ех|ем|емя)|четыр(?:е|ех|ем|ьмя)|"
    r"пят(?:ь|и|ью)|шест(?:ь|и|ью)|сем(?:ь|и|ью)|восем(?:ь|ью)|восьми|"
    r"девят(?:ь|и|ью)|десят(?:ь|и|ью)|"
    r"(?:одиннадцат|двенадцат|тринадцат|четырнадцат|пятнадцат|шестнадцат|"
    r"семнадцат|восемнадцат|девятнадцат|двадцат|тридцат)(?:ь|и|ью)|"
    r"сорок|сорока|(?:пят|шест|сем|восем)ьдесят|(?:пят|шест|сем|восьм)идесяти|"
    r"девяност[оа]|сто|ста|двест[иь]|двухсот|триста|трехсот|четыреста|четырехсот|"
    r"пятьсот|пятисот|шестьсот|шестисот|семьсот|семисот|восемьсот|восьмисот|"
    r"девятьсот|девятисот|тысяч\w*|полтора|полторы|полутора)"
)
_PACK = r"(?:таблет|капсул|ампул|пилюл)\w*"
_FRACTION_OF_PACK = (
    rf"(?:пол-?{_PACK}"
    rf"|(?:половин\w*|четверть|четверти|четвертин\w*|треть\w*)\s+{_PACK})"
)
_DOSE = re.compile(
    rf"{_NUMBER}{_THOUSANDS}\s*{_UNIT}(?!\w)"
    rf"|(?!{_YEAR_BEFORE_G}){_NUMBER}\s*[гg](?!\w)"
    rf"|(?<!\w){_NUMBER_WORDS}\s+{_UNIT}(?!\w)"
    rf"|(?<!\w){_FRACTION_OF_PACK}(?!\w)",
    re.IGNORECASE,
)


def _fold(text: str) -> str:
    """Compatibility forms and accents undone, so one pattern covers every spelling."""
    kept: list[str] = []
    for ch in unicodedata.normalize("NFKD", text):
        # «й» decomposes too; without its breve «одной» would lose its ending.
        is_short_i = ch == _BREVE and kept and kept[-1] in _I_LETTERS
        if is_short_i or unicodedata.category(ch) != _COMBINING:
            kept.append(ch)
    return unicodedata.normalize("NFC", "".join(kept))


def is_dose_unit(unit: str) -> bool:
    return _DOSE.search(_fold(f"1 {unit}")) is not None


def clean_text(text: str, *, limit: int = MAX_TEXT) -> str:
    spaced = re.sub(r"\s+", " ", text)
    seen = "".join(ch for ch in spaced if unicodedata.category(ch) not in _DROPPED)
    folded = _fold(seen)
    # The folded copy loses «ё» and accents, so it is used only when it has to be.
    if _DOSE.search(folded):
        seen = _DOSE.sub(HIDDEN_DOSE, folded)
    seen = seen.strip()
    if len(seen) > limit:
        return seen[: limit - len(ELLIPSIS)].rstrip() + ELLIPSIS
    return seen
