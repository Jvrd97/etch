# [review:need-review] PHASE-03/326
# summary: the OAuth steps a client and a browser take, one function each, so a test can break exactly one of them
from __future__ import annotations

import base64
import hashlib
import re
from dataclasses import dataclass
from typing import Any
from urllib.parse import parse_qs, urlsplit

import httpx2

from tests.conftest import PASSWORD, PUBLIC_URL

HOSTED = "https://claude.ai/api/mcp/auth_callback"
LOOPBACK = "http://localhost:3118/callback"
VERIFIER = "v" * 64
CHALLENGE = (
    base64.urlsafe_b64encode(hashlib.sha256(VERIFIER.encode()).digest())
    .decode()
    .rstrip("=")
)
RESOURCE = f"{PUBLIC_URL}/mcp"
STATE = "state-of-the-client"


@dataclass(frozen=True)
class Tokens:
    client_id: str
    access: str
    refresh: str


def _from(address: str | None) -> dict[str, str]:
    return {} if address is None else {"x-forwarded-for": address}


async def register(
    client: httpx2.AsyncClient,
    *redirect_uris: str,
    address: str | None = None,
    **over: Any,
) -> httpx2.Response:
    body = {
        "client_name": "Claude",
        "redirect_uris": list(redirect_uris) or [HOSTED],
        "grant_types": ["authorization_code", "refresh_token"],
        "response_types": ["code"],
        "token_endpoint_auth_method": "none",
        **over,
    }
    return await client.post("/register", json=body, headers=_from(address))


async def client_id_for(
    client: httpx2.AsyncClient, *redirect_uris: str, address: str | None = None
) -> str:
    answer = await register(client, *redirect_uris, address=address)
    assert answer.status_code == 201, answer.text
    return str(answer.json()["client_id"])


async def authorize(
    client: httpx2.AsyncClient,
    client_id: str,
    *,
    address: str | None = None,
    **over: str | None,
) -> httpx2.Response:
    params = {
        "response_type": "code",
        "client_id": client_id,
        "redirect_uri": HOSTED,
        "code_challenge": CHALLENGE,
        "code_challenge_method": "S256",
        "state": STATE,
        "resource": RESOURCE,
        **over,
    }
    return await client.get(
        "/authorize",
        params={k: v for k, v in params.items() if v is not None},
        headers=_from(address),
    )


@dataclass(frozen=True)
class LoginForm:
    url: str
    request: str
    csrf: str
    html: str
    headers: httpx2.Headers


async def open_login(
    client: httpx2.AsyncClient, client_id: str, redirect_uri: str = HOSTED
) -> LoginForm:
    answer = await authorize(client, client_id, redirect_uri=redirect_uri)
    assert answer.status_code == 302, answer.text
    return await open_login_at(client, answer.headers["location"])


async def open_login_at(client: httpx2.AsyncClient, address: str) -> LoginForm:
    page = await client.get(address)
    assert page.status_code == 200, page.text
    fields = dict(re.findall(r'name="(request|csrf)" value="([^"]+)"', page.text))
    return LoginForm(
        str(page.url), fields["request"], fields["csrf"], page.text, page.headers
    )


async def submit(
    client: httpx2.AsyncClient,
    form: LoginForm,
    password: str = PASSWORD,
    *,
    decision: str = "allow",
    csrf: str | None = None,
    address: str = "203.0.113.5",
    origin: str | None = PUBLIC_URL,
) -> httpx2.Response:
    headers = {"x-forwarded-for": address}
    if origin is not None:
        headers["origin"] = origin
    return await client.post(
        "/login",
        data={
            "request": form.request,
            "csrf": form.csrf if csrf is None else csrf,
            "password": password,
            "decision": decision,
        },
        headers=headers,
    )


def callback_params(answer: httpx2.Response) -> dict[str, str]:
    query = urlsplit(answer.headers["location"]).query
    return {name: values[0] for name, values in parse_qs(query).items()}


async def exchange(
    client: httpx2.AsyncClient, client_id: str, code: str, **over: str
) -> httpx2.Response:
    return await client.post(
        "/token",
        data={
            "grant_type": "authorization_code",
            "client_id": client_id,
            "code": code,
            "redirect_uri": HOSTED,
            "code_verifier": VERIFIER,
            "resource": RESOURCE,
            **over,
        },
    )


async def refresh(
    client: httpx2.AsyncClient, client_id: str, token: str, **over: str
) -> httpx2.Response:
    return await client.post(
        "/token",
        data={
            "grant_type": "refresh_token",
            "client_id": client_id,
            "refresh_token": token,
            **over,
        },
    )


async def code_for(client: httpx2.AsyncClient, client_id: str) -> str:
    answer = await submit(client, await open_login(client, client_id))
    assert answer.status_code == 303, answer.text
    return callback_params(answer)["code"]


async def sign_in(client: httpx2.AsyncClient) -> Tokens:
    """The whole way from an unknown client to a pair of tokens."""
    client_id = await client_id_for(client)
    answer = await exchange(client, client_id, await code_for(client, client_id))
    assert answer.status_code == 200, answer.text
    body = answer.json()
    return Tokens(client_id, body["access_token"], body["refresh_token"])


async def ping(client: httpx2.AsyncClient, token: str | None) -> httpx2.Response:
    """The cheapest MCP request: does this bearer open the endpoint?"""
    headers = {
        "accept": "application/json, text/event-stream",
        "content-type": "application/json",
        "mcp-protocol-version": "2025-11-25",
    }
    if token is not None:
        headers["authorization"] = f"Bearer {token}"
    return await client.post(
        "/mcp", json={"jsonrpc": "2.0", "id": 1, "method": "ping"}, headers=headers
    )


async def rpc(
    client: httpx2.AsyncClient, token: str, method: str, params: dict[str, Any]
) -> dict[str, Any]:
    answer = await client.post(
        "/mcp",
        json={"jsonrpc": "2.0", "id": 1, "method": method, "params": params},
        headers={
            "accept": "application/json, text/event-stream",
            "authorization": f"Bearer {token}",
            "mcp-protocol-version": "2025-11-25",
        },
    )
    assert answer.status_code == 200, answer.text
    result: dict[str, Any] = answer.json()["result"]
    return result
