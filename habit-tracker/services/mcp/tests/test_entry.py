# [review:need-review] PHASE-03/326
# summary: `python -m app` — how uvicorn is started and which libraries are kept from logging addresses and arguments
from __future__ import annotations

import logging
from collections.abc import Iterator
from typing import Any

import pytest

from app import __main__ as entry
from app.config import Settings

LIBRARIES = ("mcp", "httpx2", "httpcore2")


@pytest.fixture
def started(
    settings: Settings,
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
) -> Iterator[dict[str, Any]]:
    """What `main` passes to uvicorn; the levels it sets are put back."""
    # Under pytest the root logger has handlers already, so `basicConfig` leaves
    # its level alone; in the container it is INFO.
    caplog.set_level(logging.INFO)
    before = {name: logging.getLogger(name).level for name in LIBRARIES}
    for name in LIBRARIES:
        logging.getLogger(name).setLevel(logging.NOTSET)
    seen: dict[str, Any] = {}
    monkeypatch.setattr(entry, "load_settings", lambda: settings)
    monkeypatch.setattr("uvicorn.run", lambda _, **kwargs: seen.update(kwargs))
    entry.main()
    yield seen
    for name, level in before.items():
        logging.getLogger(name).setLevel(level)


def test_uvicorn_neither_trusts_the_header_nor_logs_requests(
    started: dict[str, Any], settings: Settings
) -> None:
    assert started["port"] == settings.port
    # The address of a client is decided in one place, app.throttle.
    assert started["proxy_headers"] is False
    # A request line carries the code of a sign-in.
    assert started["access_log"] is False
    assert started["server_header"] is False
    # The limits of attempts live in the memory of the one process.
    assert started.get("workers", 1) == 1


def test_connections_have_a_ceiling(started: dict[str, Any]) -> None:
    assert 0 < started["limit_concurrency"] <= 1000


@pytest.mark.parametrize(
    "name", ["httpx2", "httpcore2.http11", "mcp.server.lowlevel.server"]
)
def test_libraries_do_not_log_addresses_and_arguments(
    started: dict[str, Any], name: str
) -> None:
    library = logging.getLogger(name)

    assert not library.isEnabledFor(logging.INFO)
    assert library.isEnabledFor(logging.WARNING)
