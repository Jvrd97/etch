# [review:need-review] PHASE-03/326
# summary: fixtures of the MCP service tests — settings with a cheap known password, the assembled app over an in-process HTTP client, the fake backend behind it and a clock the store reads
from __future__ import annotations

import asyncio
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from dataclasses import dataclass
from pathlib import Path

import httpx2
import pytest
from pydantic import SecretStr
from starlette.applications import Starlette

from app.config import Settings
from app.main import create_app
from app.password import hash_password
from tests.fake_backend import API_KEY, FakeBackend

PUBLIC_URL = "https://etch-mcp.example.com"
PASSWORD = "correct horse battery staple"
PASSWORD_HASH = hash_password(PASSWORD)


@dataclass
class Clock:
    """
    A clock a test moves by hand; the service reads it wherever time matters.

    It starts far in the future: the SDK compares expiry with the real time as
    well, and a start near today would make these tests fail one day.
    """

    now: float = 4_000_000_000.0

    def __call__(self) -> float:
        return self.now

    def advance(self, seconds: float) -> None:
        self.now += seconds


@pytest.fixture
def settings(tmp_path: Path) -> Settings:
    return Settings(
        public_url=PUBLIC_URL,
        owner_password_hash=SecretStr(PASSWORD_HASH),
        backend_url="http://backend.test",
        backend_api_key=SecretStr(API_KEY),
        db_path=tmp_path / "mcp.db",
        trust_proxy=True,
    )


@pytest.fixture
def backend() -> FakeBackend:
    return FakeBackend()


@pytest.fixture
def clock() -> Clock:
    return Clock()


@asynccontextmanager
async def running(app: Starlette) -> AsyncIterator[httpx2.AsyncClient]:
    """The app with its lifespan entered and a client that keeps no redirects."""
    started, stop = asyncio.Event(), asyncio.Event()

    async def serve() -> None:
        async with app.router.lifespan_context(app):
            started.set()
            await stop.wait()

    # A task of its own: pytest may tear a fixture down in another task than it
    # was set up in, and the SDK's task group refuses to be left from there.
    server = asyncio.create_task(serve())
    await started.wait()
    transport = httpx2.ASGITransport(app=app)
    async with httpx2.AsyncClient(transport=transport, base_url=PUBLIC_URL) as client:
        yield client
    stop.set()
    await server


@pytest.fixture
def app(settings: Settings, backend: FakeBackend, clock: Clock) -> Starlette:
    return create_app(
        settings, backend_transport=httpx2.ASGITransport(app=backend.app), clock=clock
    )


@pytest.fixture
async def client(app: Starlette) -> AsyncIterator[httpx2.AsyncClient]:
    async with running(app) as http:
        yield http
