# [review:need-review] PHASE-03/326
# summary: the journal of writes — one JSON line per call that changes something: when, which tool, which day, which id and how it ended; never a value, a text or a token
"""
What was written through this service.

A file beside the database rather than the container's log: the log dies with
the container on every release, and this is what the owner opens to see what was
changed in his name.
"""

from __future__ import annotations

import json
import os
import time
from collections.abc import AsyncIterator, Callable
from contextlib import asynccontextmanager
from dataclasses import dataclass
from datetime import UTC, date, datetime
from pathlib import Path

from anyio import CancelScope, to_thread

from app.store import PRIVATE_FILE

FILE_NAME = "journal.jsonl"
OK = "ok"
# Also an answer that never came: the backend may have written all the same.
FAILED = "failed"


@dataclass
class Entry:
    """What a line says besides the time; a tool fills in what it learns late."""

    tool: str
    on: date | None = None
    item: str | None = None


class Journal:
    def __init__(self, path: Path, clock: Callable[[], float] = time.time) -> None:
        self._path = path
        self._clock = clock

    @asynccontextmanager
    async def writing(
        self, tool: str, *, on: date | None = None, item: str | None = None
    ) -> AsyncIterator[Entry]:
        """Wrap one write; its line is kept whatever happens inside."""
        entry, outcome = Entry(tool, on, item), FAILED
        try:
            yield entry
            outcome = OK
        finally:
            # A client that hangs up cancels the call, not the record of it.
            with CancelScope(shield=True):
                await to_thread.run_sync(self._append, entry, outcome)

    def _append(self, entry: Entry, outcome: str) -> None:
        at = datetime.fromtimestamp(self._clock(), UTC)
        line = {
            "at": at.isoformat(timespec="seconds"),
            "tool": entry.tool,
            "date": None if entry.on is None else entry.on.isoformat(),
            "id": entry.item,
            "outcome": outcome,
        }
        descriptor = os.open(
            self._path, os.O_CREAT | os.O_APPEND | os.O_WRONLY, PRIVATE_FILE
        )
        with os.fdopen(descriptor, "a", encoding="utf-8") as file:
            file.write(json.dumps(line) + "\n")
