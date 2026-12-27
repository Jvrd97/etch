# [review:need-review] PHASE-03/92, PHASE-03/325
# summary: the five gates of `/train` over the state snapshot — an open complaint takes out what loads that area, 48 hours guard a heavy pattern, two near-failure days cap the week's intensity, sixteen sets close a pattern and two skipped days cut the volume of the return — all decided without a database so the skill and the page answer the same thing
# summary: PHASE-03/325 — the catalogue is 29 movements over all six patterns, a complaint's reason names the area of the catalogue instead of the words of the complaint, and complaint_reason() answers the same question for one name a person wrote
# summary: PHASE-03/325, round 2 — a complaint is matched by the stems of an area («колени», «в плече»), every movement named in a line is asked, and an unknown name is closed when complaints close its whole pattern
# summary: PHASE-03/325, round 3 — areas are recognised by the words people use (`AREA_WORDS`), an open complaint whose area nobody recognised fires a gate of its own, and pattern_of() takes the pattern of a known name from the catalogue
"""
Гейты подбора тренировки, посчитанные над состоянием тела.

До `#92` эти пять правил жили прозой в `~/.claude/skills/train/SKILL.md`, и это
значило ровно одно: их выполнял тот, кто их прочитал. Страница дня не знала о
них ничего, а скилл проверял их по памяти — «плечо open, значит подтягиваний
нет» держалось на внимательности агента. Здесь они функция от снимка
состояния, и скилл со страницей отвечают одинаково по построению.

**Порядок жёсткий, и первый сработавший не отменяет остальные.** Жалоба
убирает движения, сорок восемь часов убирают паттерн, отказ и пропуски меняют
интенсивность и объём. Каждый сработавший гейт называет себя и причину: список
упражнений без объяснения — это ровно тот ответ, из-за которого предложение
тренировки читается как «нелогично».

**Жалоба сопоставляется областью, а не названием упражнения.** В `body_complaint`
человек пишет «левое плечо», в каталоге у упражнения стоит область «плечо».
Совпадение — целое слово жалобы из слов области (`AREA_WORDS`); так «правое
плечо», «боль в плече» и «плечи» попадают в тот же гейт, а «предплечье» и
«поколение» — нет. Закрытие жалобы возвращает движения тем же путём: снимок
перестаёт называть область.

**Нераспознанная область — тоже ответ** (`#325`). Словарь конечен, и жалоба
словом, которого в нём нет, не снимает ничего. Молчание читалось бы как
«нагрузка проверена», поэтому срабатывает отдельный гейт: область не
распознана, план проверяет человек.

**Причина называет область каталога, а не слова жалобы** (`#325`). Причина
хранится вместе с планом дня и уходит наружу через MCP, то есть в модель, а
текст жалобы модели не отдаётся.

**Красный флаг сюда не помещается и не должен.** Ночная боль, слабость, потеря
амплитуды, щелчок — это «к врачу», а не «замени упражнение», и решение о том,
что это, принимает человек. Гейт умеет только снять нагрузку с области.
"""

from __future__ import annotations

import re
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import timedelta

from app.models.training import (
    PATTERN_CARDIO,
    PATTERN_CORE,
    PATTERN_LEGS,
    PATTERN_PULL,
    PATTERN_PUSH,
    PATTERN_RUN,
)
from app.training.state import TrainingSnapshot

__all__ = [
    "AREA_WORDS",
    "CATALOGUE",
    "GATE_COMPLAINT",
    "GATE_COMPLAINT_UNKNOWN",
    "GATE_HEAVY_48H",
    "GATE_NEAR_FAILURE",
    "GATE_RETURN",
    "GATE_WEEK_VOLUME",
    "HEAVY_GAP_DAYS",
    "NEAR_FAILURE_WEEK_LIMIT",
    "RETURN_VOLUME_FACTOR",
    "RIR_HARD",
    "RIR_RETURN",
    "RIR_SOFT",
    "SKIPPED_DAYS_LIMIT",
    "WEEK_SETS_LIMIT",
    "Exercise",
    "Excluded",
    "FiredGate",
    "Suggestion",
    "complaint_reason",
    "normal_name",
    "pattern_of",
    "suggest",
]

# Which gate fired, machine-readable. The Russian a person reads is the
# `reason` beside it, the same split `mark.state` and `verdict_reason` use.
GATE_COMPLAINT = "complaint"
GATE_COMPLAINT_UNKNOWN = "complaint_unknown"
GATE_HEAVY_48H = "heavy_48h"
GATE_NEAR_FAILURE = "near_failure"
GATE_WEEK_VOLUME = "week_volume"
GATE_RETURN = "return_after_skips"

# Сорок восемь часов между тяжёлыми повторами паттерна. В днях, потому что
# `training_day` — строка на дату, а не отметка времени: «вчера» это разница в
# один день, и она меньше двух.
HEAVY_GAP_DAYS = 2

# Не больше двух near-failure дней за неделю суммарно. Выбрано — вся оставшаяся
# неделя в RIR 2-3, без исключений.
NEAR_FAILURE_WEEK_LIMIT = 2

# Потолок недельного объёма на паттерн. Рабочий ориентир канона — 12-20
# подходов на группу в неделю; шестнадцать это точка, после которой добавленный
# подход почти ничего не даёт, и паттерн уступает место другому.
WEEK_SETS_LIMIT = 16

# Два пропуска подряд — неделя не догоняется. Первый день после возврата идёт
# на RIR 3 и минус тридцать процентов объёма.
SKIPPED_DAYS_LIMIT = 2
RETURN_VOLUME_FACTOR = 0.7
FULL_VOLUME_FACTOR = 1.0

# Целевой запас до отказа. Три значения, а не число, потому что канон говорит
# диапазонами и человек читает именно их.
RIR_HARD = "RIR 1-2"
RIR_SOFT = "RIR 2-3"
RIR_RETURN = "RIR 3"


@dataclass(frozen=True)
class Exercise:
    """
    One movement of the catalogue: what it trains and what it loads.

    `areas` are area codes — «плечо», «поясница», — deliberately coarser than
    what a person writes into a complaint. Matching a coarse code against free
    text is what lets «левое плечо» and «плечо ноет» hit the same gate without a
    dictionary of synonyms nobody would maintain.

    `aliases` are everyday names of the same movement: «бег», «брусья»,
    «становая тяга». Without them a closed movement passes under the name people
    actually use, or an open one is read as another: «австралийские подтягивания»
    contains «подтягивания» and does not load the shoulder the way they do.
    """

    name: str
    pattern: str
    areas: tuple[str, ...] = ()
    aliases: tuple[str, ...] = ()


# The words each area is recognised by in a complaint, matched against a whole
# word of it. A stem with `\w*` where every ending is the same part of the body;
# the endings spelled out where a stem would catch another word: «кисть» and not
# «кисточка» or «киста», «спина» and not «спинальный» or «спиннинг».
AREA_WORDS: dict[str, re.Pattern[str]] = {
    "плечо": re.compile(r"плеч\w*"),
    "локоть": re.compile(r"(локот|локт)\w*"),
    "запястье": re.compile(r"(луче)?запяст\w*|кистев\w*|кист(ь|и|ью|ей|ям|ями|ях)"),
    "поясница": re.compile(r"(поясниц|поясничн|крестц)\w*|крестец|спин(а|ы|е|у|ой|ою)"),
    "колено": re.compile(r"((под|над)?колен|мениск)\w*"),
    "голеностоп": re.compile(r"(голеностоп|лодыж|щиколот)\w*"),
    "шея": re.compile(r"ше(я|и|е|ю|ей|ею)|шейн\w*"),
}

# «Спина» closes the movements of the lower back, and these phrases name the
# upper one. Only the phrase itself counts: with a word about the lower back
# anywhere in the complaint, or with the words apart, the movements are closed,
# because a needless refusal costs less than a load on what hurts.
_UPPER_BACK = re.compile(
    r"\b(верх|верха|верху|вверху|верхн\w+|грудн\w+)\s+((част|отдел)\w*\s+)?спин\w+"
)
_LOWER = re.compile(r"\b([вс]?низ|ниж)")


# Движения, которыми канон закрывает паттерны, — и весь словарь, из которого
# модель собирает план дня (`#325`): названия, которого здесь нет, в плане от
# модели не будет. Движения подобраны так, чтобы жалоба на одну область не
# закрывала целиком ни один паттерн, кроме бега.
CATALOGUE: tuple[Exercise, ...] = (
    Exercise(
        "подтягивания",
        PATTERN_PULL,
        ("плечо", "локоть"),
        aliases=("подтягивание",),
    ),
    Exercise("подтягивания обратным хватом", PATTERN_PULL, ("плечо", "локоть")),
    Exercise(
        "австралийские тяги",
        PATTERN_PULL,
        aliases=(
            "австралийские подтягивания",
            "австралийское подтягивание",
            "горизонтальные подтягивания",
        ),
    ),
    Exercise("тяга гантели в наклоне", PATTERN_PULL, ()),
    Exercise("тяга резинки к поясу", PATTERN_PULL, ()),
    Exercise("сгибания рук с гантелями", PATTERN_PULL, ("локоть", "запястье")),
    Exercise("отжимания", PATTERN_PUSH, ("запястье",), aliases=("отжимание",)),
    Exercise("отжимания с колен", PATTERN_PUSH, ("запястье",)),
    Exercise(
        "жим гантелей лёжа",
        PATTERN_PUSH,
        ("плечо",),
        aliases=("жим гантелей", "жим лёжа"),
    ),
    Exercise("жим гантелей стоя", PATTERN_PUSH, ("плечо",), aliases=("жим стоя",)),
    Exercise(
        "отжимания на брусьях",
        PATTERN_PUSH,
        ("плечо", "локоть"),
        aliases=("брусья", "отжимание на брусьях"),
    ),
    Exercise("разгибания рук с резинкой", PATTERN_PUSH, ("локоть",)),
    Exercise("присед", PATTERN_LEGS, ("колено",)),
    Exercise("румынская тяга", PATTERN_LEGS, ("поясница",), aliases=("становая тяга",)),
    Exercise("болгарский сплит", PATTERN_LEGS, ("колено",)),
    Exercise("выпады назад", PATTERN_LEGS, ("колено",), aliases=("выпады",)),
    Exercise("ягодичный мост", PATTERN_LEGS, ()),
    Exercise("подъёмы на носки", PATTERN_LEGS, ("голеностоп",)),
    Exercise("планка", PATTERN_CORE, ()),
    Exercise("боковая планка", PATTERN_CORE, ("плечо",)),
    Exercise(
        "скручивания", PATTERN_CORE, ("поясница", "шея"), aliases=("скручивание",)
    ),
    Exercise("мёртвый жук", PATTERN_CORE, ()),
    Exercise("подъёмы ног в висе", PATTERN_CORE, ("плечо", "поясница")),
    Exercise(
        "лёгкий бег",
        PATTERN_RUN,
        ("колено", "голеностоп"),
        aliases=("бег", "пробежка"),
    ),
    Exercise("интервальный бег", PATTERN_RUN, ("колено", "голеностоп")),
    Exercise("ходьба или велосипед", PATTERN_CARDIO, ()),
    Exercise("быстрая ходьба в горку", PATTERN_CARDIO, ("голеностоп",)),
    Exercise("скакалка", PATTERN_CARDIO, ("колено", "голеностоп")),
    Exercise("гребной тренажёр", PATTERN_CARDIO, ("поясница",), aliases=("гребля",)),
)


@dataclass(frozen=True)
class FiredGate:
    """One gate that fired, and the sentence explaining what it did."""

    code: str
    reason: str


@dataclass(frozen=True)
class Excluded:
    """One movement that will not be suggested today, and by which gate."""

    exercise: str
    gate: str
    reason: str


@dataclass(frozen=True)
class Suggestion:
    """
    What may be trained today, what may not, and why — the whole answer.

    The exclusions travel beside the offer rather than being subtracted
    silently: «сегодня без подтягиваний, плечо open с 10.08» is a sentence a
    person can disagree with, and a shorter list with no explanation is the one
    that gets ignored.
    """

    exercises: tuple[str, ...]
    excluded: tuple[Excluded, ...]
    gates: tuple[FiredGate, ...]
    rir: str
    volume_factor: float


def _names_area(complaint: str, area: str) -> bool:
    """Whether a word of the complaint is this area, in any of its forms."""
    said = normal_name(complaint)
    if not _LOWER.search(said):
        said = _UPPER_BACK.sub(" ", said)
    # Letters and digits only: «левое_плечо» is two words.
    words = re.findall(r"[^\W_]+", said)
    return any(AREA_WORDS[area].fullmatch(word) for word in words)


def _recognised(complaint: str) -> bool:
    """Whether the complaint names an area the catalogue knows."""
    return any(_names_area(complaint, area) for area in AREA_WORDS)


def _closed_area(exercise: Exercise, complaints: Sequence[str]) -> str | None:
    """The area this movement loads and an open complaint names, if there is one."""
    for complaint in complaints:
        for area in exercise.areas:
            if _names_area(complaint, area):
                return area
    return None


def _blocked_by_complaints(exercise: Exercise, complaints: Sequence[str]) -> str | None:
    """
    Why an open complaint takes this movement out today, or None if none does.

    The sentence is built from the area code of the catalogue. The complaint's
    own words stay in `body_complaint`: this reason is stored with the plan of
    the day and is read by clients that hand it to a model.
    """
    area = _closed_area(exercise, complaints)
    if area is None:
        return None
    return (
        f"открытая жалоба на область «{area}»: {exercise.name} нагружает её, "
        "вернётся после закрытия жалобы"
    )


# A letter and nothing else, so that «подтягивания3х8» still names a movement.
_LETTER = r"[^\W\d_]"


def normal_name(name: str) -> str:
    """A movement's name for comparison: case, «ё» and spacing do not count."""
    return " ".join(name.casefold().replace("ё", "е").split())


def _named_in(written: str) -> list[Exercise]:
    """
    Every movement of the catalogue a written line names.

    The longest names are taken first and cut out of the line, so «отжимания на
    брусьях» is one movement and not two, while «австралийские тяги +
    подтягивания» is two and not the longer one. A name of the catalogue counts
    inside a word too, so «100 приседаний» is «присед»; an alias counts only as
    whole words, or «беговая дорожка» would be «бег».
    """
    rest = normal_name(written)
    names = [(normal_name(one.name), "{}", one) for one in CATALOGUE] + [
        (normal_name(alias), rf"(?<!{_LETTER}){{}}(?!{_LETTER})", one)
        for one in CATALOGUE
        for alias in one.aliases
    ]
    found: list[Exercise] = []
    for name, bounds, exercise in sorted(
        names, key=lambda known: len(known[0]), reverse=True
    ):
        rest, times = re.subn(bounds.format(re.escape(name)), "|", rest)
        if times:
            found.append(exercise)
    return found


def pattern_of(name: str, asked: str) -> str:
    """
    The pattern a written movement is counted under.

    A name the catalogue knows has its pattern there, whatever the client sent:
    a run called cardio would stay out of the week of runs. `asked` stands for a
    name the catalogue does not know, and for a line of several movements when
    one of them has it.
    """
    known = [one.pattern for one in _named_in(name)]
    return asked if not known or asked in known else known[0]


def complaint_reason(name: str, pattern: str, complaints: Sequence[str]) -> str | None:
    """
    Why the movement a person wrote is closed by a complaint, or None if it is not.

    A person writes «Подтягивания с весом», and the catalogue has «подтягивания»:
    each movement the line names is asked, and one closed is enough. A name the
    catalogue does not know is judged by its pattern, and only when complaints
    close every movement of it: «кросс» is a run whatever it is called, while
    «жим ногами» may be the very thing a sore knee still allows, and that is the
    person's to decide.
    """
    known = _named_in(name)
    if known:
        reasons = (_blocked_by_complaints(one, complaints) for one in known)
        return next((reason for reason in reasons if reason is not None), None)

    same = [one for one in CATALOGUE if one.pattern == pattern]
    areas = [area for one in same if (area := _closed_area(one, complaints))]
    if not same or len(areas) < len(same):
        return None
    return (
        f"открытая жалоба на область «{'», «'.join(dict.fromkeys(areas))}» закрывает "
        f"все движения паттерна {pattern}: «{name}» вернётся после закрытия жалобы"
    )


def _heavy_recently(snapshot: TrainingSnapshot, pattern: str) -> bool:
    """
    Whether `pattern` was trained heavy inside the 48-hour window.

    Only `pull` and `push` carry a «heavy» date of their own — those are the two
    the canon rotates by intensity. `legs` is guarded by its weekly volume
    instead, which is why it is not asked here.
    """
    last = {
        PATTERN_PULL: snapshot.last_heavy_pull,
        PATTERN_PUSH: snapshot.last_heavy_push,
    }.get(pattern)
    if last is None:
        return False
    return snapshot.as_of - last < timedelta(days=HEAVY_GAP_DAYS)


def suggest(
    snapshot: TrainingSnapshot,
    *,
    catalogue: Sequence[Exercise] = CATALOGUE,
) -> Suggestion:
    """
    What to train on `snapshot.as_of`, given everything that already happened.

    Takes the snapshot rather than a session: the same call answers the page and
    the skill, and neither can be «почти по канону». Returns the whole answer —
    offer, exclusions, gates, intensity and volume — because a caller that got
    only the list would have to re-derive the reasons and would derive them
    differently.
    """
    excluded: list[Excluded] = []
    gates: list[FiredGate] = []
    offered: list[str] = []
    fired: set[str] = set()

    for exercise in catalogue:
        closed = _blocked_by_complaints(exercise, snapshot.open_complaints)
        if closed is not None:
            excluded.append(Excluded(exercise.name, GATE_COMPLAINT, closed))
            if GATE_COMPLAINT not in fired:
                fired.add(GATE_COMPLAINT)
                gates.append(FiredGate(GATE_COMPLAINT, closed))
            continue

        if _heavy_recently(snapshot, exercise.pattern):
            reason = (
                f"тяжёлый {exercise.pattern} был меньше {HEAVY_GAP_DAYS} дней "
                "назад: 48 часов между тяжёлыми повторами паттерна не прошли"
            )
            excluded.append(Excluded(exercise.name, GATE_HEAVY_48H, reason))
            if GATE_HEAVY_48H not in fired:
                fired.add(GATE_HEAVY_48H)
                gates.append(FiredGate(GATE_HEAVY_48H, reason))
            continue

        if snapshot.week_sets.get(exercise.pattern, 0) >= WEEK_SETS_LIMIT:
            reason = (
                f"{exercise.pattern} за неделю набрал "
                f"{snapshot.week_sets.get(exercise.pattern, 0)} подходов при "
                f"потолке {WEEK_SETS_LIMIT}: паттерн уступает место другому"
            )
            excluded.append(Excluded(exercise.name, GATE_WEEK_VOLUME, reason))
            if GATE_WEEK_VOLUME not in fired:
                fired.add(GATE_WEEK_VOLUME)
                gates.append(FiredGate(GATE_WEEK_VOLUME, reason))
            continue

        offered.append(exercise.name)

    if not all(_recognised(complaint) for complaint in snapshot.open_complaints):
        gates.append(
            FiredGate(
                GATE_COMPLAINT_UNKNOWN,
                "область открытой жалобы не распознана, движения из-за неё не "
                "сняты: проверь план сам",
            )
        )

    rir = RIR_HARD
    volume = FULL_VOLUME_FACTOR

    if len(snapshot.near_failure_days) >= NEAR_FAILURE_WEEK_LIMIT:
        rir = RIR_SOFT
        gates.append(
            FiredGate(
                GATE_NEAR_FAILURE,
                f"near-failure дней за неделю: {len(snapshot.near_failure_days)} "
                f"при лимите {NEAR_FAILURE_WEEK_LIMIT} — остаток недели в "
                f"{RIR_SOFT}, без исключений",
            )
        )

    if snapshot.skipped_days >= SKIPPED_DAYS_LIMIT:
        rir = RIR_RETURN
        volume = RETURN_VOLUME_FACTOR
        gates.append(
            FiredGate(
                GATE_RETURN,
                f"пропусков подряд: {snapshot.skipped_days} — неделя не "
                f"догоняется, первый день возврата идёт в {RIR_RETURN} и на "
                f"{round((1 - RETURN_VOLUME_FACTOR) * 100)}% меньше объёма",
            )
        )

    return Suggestion(
        exercises=tuple(offered),
        excluded=tuple(excluded),
        gates=tuple(gates),
        rir=rir,
        volume_factor=volume,
    )
