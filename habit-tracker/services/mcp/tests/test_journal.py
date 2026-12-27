# [review:need-review] PHASE-03/326
# summary: the journal keeps its line when the call it describes is cut off, and says that nobody confirmed the write
from __future__ import annotations

import json
from pathlib import Path

import anyio

from app.journal import FAILED, FILE_NAME, Journal


async def test_a_write_cut_off_in_the_middle_leaves_its_line(tmp_path: Path) -> None:
    """The backend may have written before the client hung up."""
    path = tmp_path / FILE_NAME
    journal = Journal(path)
    sent = anyio.Event()

    async def write() -> None:
        async with journal.writing("etch_mark_habit", item="quick_mark:1"):
            sent.set()
            await anyio.sleep_forever()

    async with anyio.create_task_group() as call:
        call.start_soon(write)
        await sent.wait()
        call.cancel_scope.cancel()

    (line,) = [json.loads(one) for one in path.read_text().splitlines()]
    assert (line["tool"], line["id"]) == ("etch_mark_habit", "quick_mark:1")
    assert line["outcome"] == FAILED
