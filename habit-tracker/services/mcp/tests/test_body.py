# [review:need-review] PHASE-03/326
# summary: a body that does not come whole — 408 after the deadline whether the client is silent or trickles, silence without a traceback when it hangs up, and the connection closed after any answer given early
from __future__ import annotations

import asyncio
import logging
import time
from collections.abc import Awaitable, Callable
from typing import Any

import pytest
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import PlainTextResponse, Response
from starlette.types import Message

from app.body import BodyDeadlineMiddleware
from tests.conftest import PUBLIC_URL

DEADLINE_S = 0.05
CHUNK: Message = {"type": "http.request", "body": b"x", "more_body": True}
LAST: Message = {"type": "http.request", "body": b"x", "more_body": False}
GONE: Message = {"type": "http.disconnect"}


async def call(
    app: Callable[..., Awaitable[None]], receive: Callable[[], Awaitable[Message]]
) -> tuple[int | None, dict[str, str]]:
    """The status and headers of the answer, or None if there was no answer."""
    sent: list[Message] = []

    async def send(message: Message) -> None:
        sent.append(message)

    host = PUBLIC_URL.removeprefix("https://").encode()
    scope: dict[str, Any] = {
        "type": "http",
        "asgi": {"version": "3.0"},
        "http_version": "1.1",
        "method": "POST",
        "scheme": "https",
        "path": "/register",
        "raw_path": b"/register",
        "query_string": b"",
        "root_path": "",
        "headers": [(b"host", host), (b"content-type", b"application/json")],
        "client": ("203.0.113.5", 1),
        "server": ("127.0.0.1", 8826),
    }
    await app(scope, receive, send)
    if not sent:
        return None, {}
    headers = {name.decode(): value.decode() for name, value in sent[0]["headers"]}
    return sent[0]["status"], headers


def then(*messages: Message) -> Callable[[], Awaitable[Message]]:
    """These messages, and after them nothing for ever."""
    left = list(messages)

    async def receive() -> Message:
        if left:
            return left.pop(0)
        await asyncio.Event().wait()
        raise AssertionError

    return receive


def trickle() -> Callable[[], Awaitable[Message]]:
    """A chunk whenever asked, so that no timeout gets a chance to fire."""
    ends_at = time.monotonic() + DEADLINE_S * 20

    async def receive() -> Message:
        return CHUNK if time.monotonic() < ends_at else LAST

    return receive


async def echo(scope: Any, receive: Any, send: Any) -> None:
    response: Response = PlainTextResponse(await Request(scope, receive).body())
    await response(scope, receive, send)


@pytest.mark.parametrize("sending", [lambda: then(CHUNK), then, trickle])
async def test_a_body_that_never_ends_is_answered_with_408(
    sending: Callable[[], Callable[[], Awaitable[Message]]],
) -> None:
    limited = BodyDeadlineMiddleware(echo, seconds=DEADLINE_S)

    async with asyncio.timeout(DEADLINE_S * 40):
        status, headers = await call(limited, sending())

    assert status == 408
    assert headers["connection"] == "close"


async def test_a_whole_body_is_answered_however_long_the_answer_takes() -> None:
    async def slow(scope: Any, receive: Any, send: Any) -> None:
        await Request(scope, receive).body()
        await asyncio.sleep(DEADLINE_S * 2)
        await PlainTextResponse("ok")(scope, receive, send)

    limited = BodyDeadlineMiddleware(slow, seconds=DEADLINE_S)

    status, headers = await call(limited, then(CHUNK, LAST))

    assert status == 200
    assert "connection" not in headers


async def test_an_answer_before_the_body_ends_the_connection() -> None:
    """The unread rest of the body would keep the connection open."""

    async def hasty(scope: Any, receive: Any, send: Any) -> None:
        await PlainTextResponse("no", 400)(scope, receive, send)

    limited = BodyDeadlineMiddleware(hasty, seconds=DEADLINE_S)

    assert await call(limited, then(CHUNK)) == (
        400,
        {
            "content-length": "2",
            "content-type": "text/plain; charset=utf-8",
            "connection": "close",
        },
    )


async def test_the_app_has_the_deadline(
    app: Starlette, monkeypatch: pytest.MonkeyPatch
) -> None:
    # The outermost one: an answer given by any other must pass through it.
    deadline = app.user_middleware[0]
    assert repr(deadline.cls) == repr(BodyDeadlineMiddleware)
    monkeypatch.setitem(deadline.kwargs, "seconds", DEADLINE_S)

    async with asyncio.timeout(DEADLINE_S * 40):
        status, _ = await call(app, then(CHUNK))

    assert status == 408


async def test_a_client_that_hangs_up_leaves_no_traceback(
    app: Starlette, caplog: pytest.LogCaptureFixture
) -> None:
    caplog.set_level(logging.DEBUG)

    # It used to end in a ClientDisconnect that uvicorn prints as a crash.
    assert await call(app, then(CHUNK, GONE)) == (None, {})

    assert not [one for one in caplog.records if one.levelno >= logging.WARNING]
