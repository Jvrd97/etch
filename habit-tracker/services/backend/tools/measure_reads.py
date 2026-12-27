# [review:need-review] PHASE-03/337
# summary: measures the reads of the phone screens on a throwaway database at two sizes — SQL statements, rows, bytes and CPU time per request; the statement count must not grow with the data
"""
Measure the reads behind the screens on two amounts of data.

    MEASURE_DATABASE_URL=postgresql+asyncpg://…/measure uv run python tools/measure_reads.py

The database is dropped and rebuilt: never point it at one that holds anything.
CPU time of this process is printed rather than wall time, so a busy machine
does not change the picture; the database's own time is not in it.
"""

import asyncio
import json
import os
import sys
import time
from datetime import date, timedelta
from pathlib import Path
from statistics import median
from typing import Any, cast

from httpx import ASGITransport, AsyncClient
from sqlalchemy import event, insert, text
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.core.config import settings  # noqa: E402
from app.core.database import Base, get_db  # noqa: E402
from app.main import app  # noqa: E402
from app.models.category import Category  # noqa: E402
from app.models.entry import Entry  # noqa: E402
from app.models.entry_value import EntryValue  # noqa: E402
from app.models.field import Field  # noqa: E402
from app.models.quick_mark import QuickMark  # noqa: E402

DATABASE_URL = os.environ["MEASURE_DATABASE_URL"]
API_KEY = "measure-only"
FIELDS = ("NUMBER", "TEXT", "BOOLEAN")
AVOID_EVERY = 4
REPEATS = 7
SIZES = {"small": (10, 30), "large": (40, 365)}


async def seed(session: Any, categories: int, days: int, today: date) -> None:
    """`categories` habits with three fields each, one record a day."""
    ids = range(1, categories + 1)
    await session.execute(
        insert(Category),
        [
            {
                "id": i,
                "name": f"habit {i}",
                "display_mode": "form",
                "streak_mode": "avoid" if i % AVOID_EVERY == 0 else "build",
                "is_active": True,
            }
            for i in ids
        ],
    )
    await session.execute(
        insert(Field),
        [
            {
                "id": i * 10 + k,
                "category_id": i,
                "name": kind.lower(),
                "field_type": kind,
                "is_required": False,
                "order": k,
            }
            for i in ids
            for k, kind in enumerate(FIELDS)
        ],
    )
    entries: list[dict[str, Any]] = [
        {"id": n * categories + i, "category_id": i, "entry_date": today - timedelta(n)}
        for n in range(days)
        for i in ids
    ]
    samples = {"NUMBER": "5", "TEXT": "coffee with milk", "BOOLEAN": "true"}
    values = [
        {
            "entry_id": entry["id"],
            "field_id": entry["category_id"] * 10 + k,
            "value": samples[kind],
        }
        for entry in entries
        for k, kind in enumerate(FIELDS)
    ]
    chunk = 5000
    for model, rows in ((Entry, entries), (EntryValue, values)):
        for start in range(0, len(rows), chunk):
            await session.execute(insert(model), rows[start : start + chunk])
    await session.execute(
        insert(QuickMark),
        [
            {
                "label": f"mark {i}",
                "category_id": i,
                "field_id": i * 10,
                "kind": "increment",
                "step": 1,
            }
            for i in ids
        ],
    )
    for table in ("categories", "fields", "entries"):
        await session.execute(
            text(f"SELECT setval('{table}_id_seq', (SELECT max(id) FROM {table}))")
        )
    await session.commit()
    await session.execute(text("ANALYZE"))
    await session.commit()


def reads(today: date) -> list[tuple[str, str]]:
    """Screen → the request it makes."""
    ago = {n: (today - timedelta(n)).isoformat() for n in (6, 29, 89, 364)}
    day = today.isoformat()
    return [
        ("Today: categories", "/categories"),
        ("Today: records", f"/entries?start_date={day}&end_date={day}"),
        ("Today: streaks", "/streaks?streak_mode=avoid"),
        ("Today: bars and order", f"/table?date_from={ago[29]}&date_to={day}"),
        ("Today: buttons", "/quick-marks"),
        ("Today: button presses", "/quick-marks/events?category_id=1"),
        ("Habit: records", "/entries?category_id=1&limit=1000"),
        (
            "Habit: chart, year",
            f"/table?date_from={ago[364]}&date_to={day}&category_id=1",
        ),
        ("Habit: streak", "/categories/4/streak"),
        ("Relapses: history", "/categories/4/relapses"),
        ("Relapses: records", "/entries?category_id=4&limit=1000"),
        ("Charts: 90 days", f"/table?date_from={ago[89]}&date_to={day}"),
        ("More: dashboard", "/dashboard/summary?period=week"),
        ("Day", f"/day/{day}"),
        ("Life", f"/days?from={ago[364]}&to={day}"),
        ("Week review", "/week-review"),
        ("Training plan", f"/training/plan/{day}"),
        ("Goals", "/goals"),
        ("Roles", f"/roles/summary?date_from={ago[6]}&date_to={day}"),
        ("Supplements", "/supplements"),
        ("Health", f"/health/metrics?date_from={ago[29]}&date_to={day}"),
        ("Journal", "/journal"),
        ("Insights", "/insights"),
        ("Chats", "/chat/conversations"),
    ]


async def measure(size: str) -> dict[str, dict[str, Any]]:
    """Rebuild the database at one size and read every screen."""
    engine = create_async_engine(DATABASE_URL)
    sessions = async_sessionmaker(engine, expire_on_commit=False)
    statements: list[int] = []

    async def session_for_request() -> Any:
        async with sessions() as session:
            yield session

    async with engine.begin() as connection:
        await connection.run_sync(Base.metadata.drop_all)
        await connection.run_sync(Base.metadata.create_all)
    today = date.today()
    async with sessions() as session:
        await seed(session, *SIZES[size], today)
    event.listen(
        engine.sync_engine,
        "after_cursor_execute",
        lambda *args: statements.append(max(args[1].rowcount, 0)),
    )
    app.dependency_overrides[get_db] = session_for_request
    settings.API_KEY = API_KEY
    result: dict[str, dict[str, Any]] = {}
    async with AsyncClient(
        # The app is ASGI; httpx names the same callable with narrower types.
        transport=ASGITransport(app=cast(Any, app)),
        base_url="http://measure/api/v1",
        headers={"X-API-Key": API_KEY, "Accept-Encoding": "identity"},
    ) as client:
        for name, path in reads(today):
            costs = []
            for _ in range(REPEATS):
                statements.clear()
                started = time.process_time()
                answer = await client.get(path)
                costs.append((time.process_time() - started) * 1000)
            result[name] = {
                "status": answer.status_code,
                "sql": len(statements),
                "rows": sum(statements),
                "kb": round(len(answer.content) / 1024, 1),
                "cpu_ms": round(median(costs), 1),
            }
    await engine.dispose()
    return result


async def main() -> None:
    small, large = await measure("small"), await measure("large")
    if len(sys.argv) > 1:
        Path(sys.argv[1]).write_text(
            json.dumps({"small": small, "large": large}, indent=2)
        )
    print(f"{'screen':24}{'code':>5}{'sql':>10}{'rows':>14}{'KB':>14}{'cpu ms':>14}")
    for name, after in large.items():
        before = small[name]
        pairs = [f"{before[k]}→{after[k]}" for k in ("sql", "rows", "kb", "cpu_ms")]
        mark = "  SQL GROWS" if after["sql"] > before["sql"] else ""
        print(
            f"{name:24}{after['status']:>5}{pairs[0]:>10}{pairs[1]:>14}{pairs[2]:>14}{pairs[3]:>14}{mark}"
        )


if __name__ == "__main__":
    asyncio.run(main())
