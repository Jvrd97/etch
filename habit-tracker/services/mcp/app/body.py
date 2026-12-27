# [review:need-review] PHASE-03/326
# summary: a request body must arrive whole within ten seconds — 408 and a closed connection otherwise, silence when the client has hung up, and no traceback in either case
"""
How long a body may take.

The size of a body is limited elsewhere, but the memory for it is held for as
long as it keeps coming: a client that declares 200 KB and sends half of it holds
that half and a place among the connections until somebody hangs up. uvicorn has
no limit of its own here, and Caddy passes a body on as it comes.
"""

from __future__ import annotations

from anyio import current_time, fail_after
from starlette.datastructures import MutableHeaders
from starlette.responses import PlainTextResponse
from starlette.types import ASGIApp, Message, Receive, Scope, Send


class _TooSlow(Exception):
    """The time for the body is over and the body is not."""


class _HungUp(Exception):
    """The client went away before the body was whole."""


class BodyDeadlineMiddleware:
    def __init__(self, app: ASGIApp, seconds: float) -> None:
        self._app = app
        self._seconds = seconds

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self._app(scope, receive, send)
            return
        deadline = current_time() + self._seconds
        is_whole = False

        async def receive_in_time() -> Message:
            nonlocal is_whole
            if is_whole:
                return await receive()
            left = deadline - current_time()
            # Bytes that trickle in without a pause never reach a point where a
            # timeout could stop them, so the clock is looked at as well.
            if left <= 0:
                raise _TooSlow
            try:
                with fail_after(left):
                    message = await receive()
            except TimeoutError:
                raise _TooSlow from None
            if message["type"] == "http.disconnect":
                raise _HungUp
            is_whole = not message.get("more_body", False)
            return message

        async def send_and_close(message: Message) -> None:
            # Answered before the body was read: the rest of it would keep the
            # connection, so the connection ends with the answer.
            if message["type"] == "http.response.start" and not is_whole:
                MutableHeaders(scope=message)["connection"] = "close"
            await send(message)

        try:
            await self._app(scope, receive_in_time, send_and_close)
        except _TooSlow:
            late = PlainTextResponse("Request body is too slow", 408)
            await late(scope, receive, send_and_close)
        except _HungUp:
            # Nobody is left to answer, and a person closing a tab is no error.
            return
