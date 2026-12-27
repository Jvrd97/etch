# [review:need-review] PHASE-03/326
# summary: the service does not start half-configured — no password hash, no backend key or a public address over plain http stops it with the variable named and no value printed
from __future__ import annotations

import pytest

from app.config import Settings, load_settings
from tests.conftest import PASSWORD_HASH

GOOD = {
    "MCP_OWNER_PASSWORD_HASH": PASSWORD_HASH,
    "MCP_BACKEND_API_KEY": "key",
    "MCP_PUBLIC_URL": "https://etch-mcp.example.com/",
}


def load(monkeypatch: pytest.MonkeyPatch, **over: str | None) -> Settings:
    for name, value in {**GOOD, **over}.items():
        if value is None:
            monkeypatch.delenv(name, raising=False)
        else:
            monkeypatch.setenv(name, value)
    return load_settings()


def test_a_full_environment_loads(monkeypatch: pytest.MonkeyPatch) -> None:
    loaded = load(monkeypatch)

    assert loaded.public_url == "https://etch-mcp.example.com"
    assert loaded.resource_url == "https://etch-mcp.example.com/mcp"
    assert PASSWORD_HASH not in repr(loaded)


@pytest.mark.parametrize(
    ("name", "value"),
    [
        ("MCP_OWNER_PASSWORD_HASH", None),
        ("MCP_OWNER_PASSWORD_HASH", ""),
        ("MCP_OWNER_PASSWORD_HASH", "my-plain-password"),
        ("MCP_BACKEND_API_KEY", None),
        ("MCP_BACKEND_API_KEY", ""),
        ("MCP_PUBLIC_URL", "http://etch-mcp.example.com"),
        ("MCP_PUBLIC_URL", "https://etch-mcp.example.com/path"),
        ("MCP_PUBLIC_URL", "https://user:pw@etch-mcp.example.com"),
        ("MCP_PUBLIC_URL", "etch-mcp.example.com"),
    ],
)
def test_a_hole_in_the_environment_stops_the_start(
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
    name: str,
    value: str | None,
) -> None:
    with pytest.raises(SystemExit) as stopped:
        load(monkeypatch, **{name: value})

    assert stopped.value.code == 1
    message = capsys.readouterr().err
    assert name in message
    assert PASSWORD_HASH not in message
    if value and "password" in value:
        assert value not in message


def test_plain_http_is_fine_on_this_machine(monkeypatch: pytest.MonkeyPatch) -> None:
    loaded = load(monkeypatch, MCP_PUBLIC_URL="http://localhost:8826")

    assert loaded.resource_url == "http://localhost:8826/mcp"
