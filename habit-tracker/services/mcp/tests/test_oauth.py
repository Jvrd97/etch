# [review:need-review] PHASE-03/326
# summary: the OAuth perimeter over HTTP — discovery, registration, PKCE, redirect allowlist, one-time codes, refresh rotation with reuse detection and an end to every chain, a foreign resource, revocation, limits on registering and asking to sign in, and a database without a single usable token
from __future__ import annotations

import sqlite3
from pathlib import Path

import httpx2
import pytest
from pydantic import SecretStr

from app.auth_routes import REQUESTS_PER_SOURCE, WINDOW_S
from app.config import Settings
from app.main import create_app
from app.oauth import MAX_REDIRECT_URIS, MAX_STATE
from app.password import hash_password
from app.store import (
    ACCESS_TTL_S,
    CHAIN_TTL_S,
    CODE_TTL_S,
    LOGIN_TTL_S,
    MAX_WAITING,
    REFRESH_TTL_S,
    WAITING_CLIENT_TTL_S,
)
from tests.conftest import PUBLIC_URL, Clock, running
from tests.fake_backend import FakeBackend
from tests.flow import (
    CHALLENGE,
    HOSTED,
    LOOPBACK,
    RESOURCE,
    STATE,
    authorize,
    callback_params,
    client_id_for,
    code_for,
    exchange,
    open_login,
    open_login_at,
    ping,
    refresh,
    register,
    sign_in,
    submit,
)

RESOURCE_METADATA = f"{PUBLIC_URL}/.well-known/oauth-protected-resource/mcp"


async def test_without_a_token_the_answer_names_the_metadata(
    client: httpx2.AsyncClient, backend: FakeBackend
) -> None:
    for token in (None, "made-up"):
        answer = await ping(client, token)

        assert answer.status_code == 401
        challenge = answer.headers["www-authenticate"]
        assert challenge.startswith("Bearer ")
        assert f'resource_metadata="{RESOURCE_METADATA}"' in challenge
    assert backend.seen == []


async def test_discovery_leads_from_the_resource_to_the_server(
    client: httpx2.AsyncClient,
) -> None:
    resource = (await client.get(RESOURCE_METADATA)).json()
    assert resource["resource"] == RESOURCE
    assert resource["authorization_servers"] == [PUBLIC_URL]
    assert resource["scopes_supported"] == ["etch"]

    server = (await client.get("/.well-known/oauth-authorization-server")).json()
    assert server["issuer"] == PUBLIC_URL
    assert server["code_challenge_methods_supported"] == ["S256"]
    assert server["token_endpoint_auth_methods_supported"] == ["none"]
    assert server["authorization_response_iss_parameter_supported"] is True
    for endpoint in ("authorization", "token", "registration", "revocation"):
        assert server[f"{endpoint}_endpoint"].startswith(f"{PUBLIC_URL}/")


async def test_the_whole_flow_opens_the_endpoint(client: httpx2.AsyncClient) -> None:
    tokens = await sign_in(client)

    assert (await ping(client, tokens.access)).status_code == 200


async def test_the_answer_to_the_client_carries_state_and_issuer(
    client: httpx2.AsyncClient,
) -> None:
    form = await open_login(client, await client_id_for(client))
    answer = await submit(client, form)

    assert answer.headers["location"].startswith(f"{HOSTED}?")
    params = callback_params(answer)
    assert params["state"] == STATE
    assert params["iss"] == PUBLIC_URL


@pytest.mark.parametrize(
    "uri",
    [
        "https://evil.example/api/mcp/auth_callback",
        "https://claude.ai.evil.example/api/mcp/auth_callback",
        "https://claude.ai@evil.example/api/mcp/auth_callback",
        "https://user@claude.ai/api/mcp/auth_callback",
        "https://claude.ai:8443/api/mcp/auth_callback",
        "http://claude.ai/api/mcp/auth_callback",
        "https://claude.ai/api/mcp/auth_callback/../../elsewhere",
        "https://claude.ai/api/mcp/auth_callback?next=https://evil.example",
        "https://claude.ai/api/mcp/auth_callback#fragment",
        "https://claude.ai\\@evil.example/api/mcp/auth_callback",
        "https://localhost:3118/callback",
        "http://localhost.evil.example:3118/callback",
        "http://localhost:3118/callback/other",
        "http://localhost:3118/callback?x=1",
        "http://192.168.0.10:3118/callback",
        "claude://callback",
        "javascript:alert(1)",
    ],
)
async def test_a_foreign_redirect_uri_is_refused(
    client: httpx2.AsyncClient, uri: str
) -> None:
    refused = await register(client, uri)
    assert refused.status_code == 400
    assert refused.json()["error"] in {
        "invalid_redirect_uri",
        "invalid_client_metadata",
    }

    # Not beside an allowed one, and not later on the authorization request.
    assert (await register(client, HOSTED, uri)).status_code == 400
    late = await authorize(client, await client_id_for(client), redirect_uri=uri)
    assert late.status_code == 400
    assert "location" not in late.headers


@pytest.mark.parametrize(
    "uri", [HOSTED, "https://claude.com/api/mcp/auth_callback", LOOPBACK]
)
async def test_the_callbacks_of_claude_are_accepted(
    client: httpx2.AsyncClient, uri: str
) -> None:
    form = await open_login(client, await client_id_for(client, uri), uri)

    assert (await submit(client, form)).headers["location"].startswith(f"{uri}?")


async def test_loopback_matches_on_any_port_but_not_on_another_host(
    client: httpx2.AsyncClient,
) -> None:
    """Claude Code listens on a new port each time (RFC 8252, section 7.3)."""
    client_id = await client_id_for(client, LOOPBACK)

    moved = await authorize(
        client, client_id, redirect_uri="http://localhost:50999/callback"
    )
    assert moved.status_code == 302
    for uri in (
        "http://127.0.0.1:3118/callback",
        # The very spelling loopback addresses are compared by inside.
        "loopback:localhost",
    ):
        other = await authorize(client, client_id, redirect_uri=uri)
        assert other.status_code == 400
        assert "location" not in other.headers


@pytest.mark.parametrize(
    ("over", "error"),
    [
        ({"code_challenge": None}, "invalid_request"),
        ({"code_challenge": ""}, "invalid_request"),
        ({"code_challenge": "short"}, "invalid_request"),
        ({"code_challenge_method": "plain"}, "invalid_request"),
        ({"resource": "https://other.example/mcp"}, "invalid_target"),
        ({"scope": "etch admin"}, "invalid_scope"),
        ({"state": "s" * (MAX_STATE + 1)}, "invalid_request"),
    ],
)
async def test_a_bad_authorization_request_never_reaches_the_login_page(
    client: httpx2.AsyncClient, over: dict[str, str | None], error: str
) -> None:
    answer = await authorize(client, await client_id_for(client), **over)

    assert answer.headers["location"].startswith(f"{HOSTED}?")
    params = callback_params(answer)
    assert params["error"] == error
    assert params["iss"] == PUBLIC_URL
    assert "code" not in params


async def test_the_longest_state_comes_back_whole(client: httpx2.AsyncClient) -> None:
    longest = "s" * MAX_STATE

    answer = await authorize(client, await client_id_for(client), state=longest)
    form = await open_login_at(client, answer.headers["location"])

    assert callback_params(await submit(client, form))["state"] == longest


async def test_a_client_registers_only_so_many_addresses(
    client: httpx2.AsyncClient,
) -> None:
    ports = [f"http://localhost:{3000 + n}/callback" for n in range(MAX_REDIRECT_URIS)]

    assert (await register(client, *ports)).status_code == 201
    assert (await register(client, *ports, HOSTED)).status_code == 400


async def test_a_code_needs_its_verifier(client: httpx2.AsyncClient) -> None:
    client_id = await client_id_for(client)
    code = await code_for(client, client_id)

    for verifier in ("w" * 64, CHALLENGE, ""):
        wrong = await exchange(client, client_id, code, code_verifier=verifier)
        assert wrong.status_code == 400


async def test_a_code_works_once_and_its_replay_revokes_the_tokens(
    client: httpx2.AsyncClient,
) -> None:
    client_id = await client_id_for(client)
    code = await code_for(client, client_id)
    issued = (await exchange(client, client_id, code)).json()

    replay = await exchange(client, client_id, code)

    assert replay.status_code == 400
    assert replay.json()["error"] == "invalid_grant"
    assert (await ping(client, issued["access_token"])).status_code == 401


async def test_a_code_belongs_to_its_client_and_expires(
    client: httpx2.AsyncClient, clock: Clock
) -> None:
    client_id, stranger = await client_id_for(client), await client_id_for(client)
    code = await code_for(client, client_id)

    assert (await exchange(client, stranger, code)).status_code == 400
    clock.advance(CODE_TTL_S + 1)
    assert (await exchange(client, client_id, code)).status_code == 400


async def test_an_access_token_lives_an_hour(
    client: httpx2.AsyncClient, clock: Clock
) -> None:
    tokens = await sign_in(client)
    assert ACCESS_TTL_S == 3600

    clock.advance(ACCESS_TTL_S - 1)
    assert (await ping(client, tokens.access)).status_code == 200
    clock.advance(2)
    assert (await ping(client, tokens.access)).status_code == 401


async def test_refresh_rotates_and_the_new_pair_works(
    client: httpx2.AsyncClient,
) -> None:
    first = await sign_in(client)

    second = (await refresh(client, first.client_id, first.refresh)).json()

    assert second["refresh_token"] != first.refresh
    assert second["access_token"] != first.access
    assert (await ping(client, second["access_token"])).status_code == 200
    third = await refresh(client, first.client_id, second["refresh_token"])
    assert third.status_code == 200


async def test_reusing_a_rotated_refresh_token_ends_the_whole_chain(
    client: httpx2.AsyncClient,
) -> None:
    """Either the thief or the owner holds the old one; nobody can tell which."""
    first, bystander = await sign_in(client), await sign_in(client)
    second = (await refresh(client, first.client_id, first.refresh)).json()

    reused = await refresh(client, first.client_id, first.refresh)

    assert reused.status_code == 400
    assert reused.json()["error"] == "invalid_grant"
    for access in (first.access, second["access_token"]):
        assert (await ping(client, access)).status_code == 401
    dead = await refresh(client, first.client_id, second["refresh_token"])
    assert dead.json()["error"] == "invalid_grant"
    assert (await ping(client, bystander.access)).status_code == 200


async def test_a_refresh_token_belongs_to_its_client_and_expires(
    client: httpx2.AsyncClient, clock: Clock
) -> None:
    tokens, stranger = await sign_in(client), await client_id_for(client)

    assert (await refresh(client, stranger, tokens.refresh)).status_code == 400
    clock.advance(REFRESH_TTL_S + 1)
    late = await refresh(client, tokens.client_id, tokens.refresh)
    assert late.json()["error"] == "invalid_grant"


async def test_refreshing_does_not_keep_a_chain_alive_for_ever(
    client: httpx2.AsyncClient, clock: Clock
) -> None:
    """The password is asked for again even if the client refreshes every day."""
    tokens = await sign_in(client)
    started, access, token = clock.now, tokens.access, tokens.refresh
    step = REFRESH_TTL_S - 1

    while clock.now + step < started + CHAIN_TTL_S:
        clock.advance(step)
        answer = await refresh(client, tokens.client_id, token)
        assert answer.status_code == 200, answer.text
        access, token = answer.json()["access_token"], answer.json()["refresh_token"]
    clock.now = started + CHAIN_TTL_S - 1
    last = (await refresh(client, tokens.client_id, token)).json()
    access, token = last["access_token"], last["refresh_token"]
    assert (await ping(client, access)).status_code == 200
    clock.advance(2)

    assert (await ping(client, access)).status_code == 401
    ended = await refresh(client, tokens.client_id, token)
    assert ended.json()["error"] == "invalid_grant"


async def test_a_token_is_not_given_for_another_resource(
    client: httpx2.AsyncClient,
) -> None:
    client_id = await client_id_for(client)
    code = await code_for(client, client_id)
    foreign = "https://other.example/mcp"

    refused = await exchange(client, client_id, code, resource=foreign)

    assert refused.status_code == 400
    assert refused.json()["error"] == "invalid_target"
    assert refused.headers["cache-control"] == "no-store"
    # The code was not spent on it.
    issued = await exchange(client, client_id, code, resource=f"{RESOURCE}/")
    assert issued.status_code == 200
    token = issued.json()["refresh_token"]
    again = await refresh(client, client_id, token, resource=foreign)
    assert again.json()["error"] == "invalid_target"
    assert (await refresh(client, client_id, token)).status_code == 200


@pytest.mark.parametrize("kind", ["access", "refresh"])
async def test_revoking_either_token_ends_the_chain(
    client: httpx2.AsyncClient, kind: str
) -> None:
    tokens = await sign_in(client)

    answer = await client.post(
        "/revoke",
        data={"client_id": tokens.client_id, "token": getattr(tokens, kind)},
    )

    assert answer.status_code == 200
    assert (await ping(client, tokens.access)).status_code == 401
    dead = await refresh(client, tokens.client_id, tokens.refresh)
    assert dead.status_code == 400


async def test_a_stranger_cannot_revoke(client: httpx2.AsyncClient) -> None:
    tokens, stranger = await sign_in(client), await client_id_for(client)

    await client.post("/revoke", data={"client_id": stranger, "token": tokens.access})

    assert (await ping(client, tokens.access)).status_code == 200


async def test_a_client_is_public_whatever_it_asks_for(
    client: httpx2.AsyncClient, settings: Settings
) -> None:
    """A secret would have to be stored readable; PKCE already does its job."""
    answer = await register(client, token_endpoint_auth_method="client_secret_post")

    assert answer.status_code == 201
    assert answer.json()["token_endpoint_auth_method"] == "none"
    assert "client_secret" not in answer.json()


async def test_the_database_holds_no_usable_token(
    client: httpx2.AsyncClient, settings: Settings
) -> None:
    client_id = await client_id_for(client)
    form = await open_login(client, client_id)
    unused = await code_for(client, client_id)
    tokens = await sign_in(client)
    rotated = (await refresh(client, tokens.client_id, tokens.refresh)).json()

    with sqlite3.connect(settings.db_path) as raw:
        dump = "\n".join(raw.iterdump())

    for secret in (
        form.request,
        unused,
        tokens.access,
        tokens.refresh,
        rotated["access_token"],
        rotated["refresh_token"],
        settings.owner_password_hash.get_secret_value(),
    ):
        assert secret not in dump
    assert settings.db_path.stat().st_mode & 0o077 == 0


async def test_tokens_survive_a_restart_but_not_a_new_password(
    settings: Settings, backend: FakeBackend
) -> None:
    transport = httpx2.ASGITransport(app=backend.app)
    async with running(create_app(settings, backend_transport=transport)) as client:
        tokens = await sign_in(client)
    async with running(create_app(settings, backend_transport=transport)) as client:
        assert (await ping(client, tokens.access)).status_code == 200

    changed = settings.model_copy(
        update={"owner_password_hash": SecretStr(hash_password("another password"))}
    )
    async with running(create_app(changed, backend_transport=transport)) as client:
        assert (await ping(client, tokens.access)).status_code == 401
        dead = await refresh(client, tokens.client_id, tokens.refresh)
        assert dead.status_code == 400


async def test_a_login_request_waits_ten_minutes(
    client: httpx2.AsyncClient, clock: Clock
) -> None:
    form = await open_login(client, await client_id_for(client))
    assert LOGIN_TTL_S == 600

    clock.advance(LOGIN_TTL_S - 1)
    assert (await client.get(form.url)).status_code == 200
    clock.advance(2)

    assert (await client.get(form.url)).status_code == 400
    late = await submit(client, form)
    assert late.status_code == 400
    assert "location" not in late.headers


async def test_a_client_nobody_let_in_is_forgotten_in_a_day_and_another_is_not(
    client: httpx2.AsyncClient, clock: Clock
) -> None:
    waiting = await client_id_for(client)
    known = (await sign_in(client)).client_id
    assert WAITING_CLIENT_TTL_S == 24 * 60 * 60

    clock.advance(WAITING_CLIENT_TTL_S + 1)
    await client_id_for(client)

    assert (await authorize(client, waiting)).status_code == 400
    assert (await authorize(client, known)).status_code == 302


async def test_registering_from_one_address_is_limited(
    client: httpx2.AsyncClient, clock: Clock
) -> None:
    for _ in range(REQUESTS_PER_SOURCE):
        assert (await register(client)).status_code == 201

    refused = await register(client)

    assert refused.status_code == 429
    assert int(refused.headers["retry-after"]) > 0
    # What the client typed in front of the proxy's own entry does not count.
    forged = await register(client, address="198.51.100.1, 127.0.0.1")
    assert forged.status_code == 429
    assert (await register(client, address="198.51.100.1")).status_code == 201
    clock.advance(WINDOW_S + 1)
    assert (await register(client)).status_code == 201


async def test_asking_to_sign_in_from_one_address_is_limited(
    client: httpx2.AsyncClient,
) -> None:
    client_id = await client_id_for(client)
    for _ in range(REQUESTS_PER_SOURCE):
        assert (await authorize(client, client_id)).status_code == 302

    refused = await authorize(client, client_id)

    # A person sees this one, so it is a page and not a line of JSON.
    assert refused.status_code == 429
    assert refused.headers["content-type"].startswith("text/html")
    assert int(refused.headers["retry-after"]) > 0
    elsewhere = await authorize(client, client_id, address="198.51.100.1")
    assert elsewhere.status_code == 302


def test_the_window_outlives_a_login_request() -> None:
    """
    What is admitted within one window fits into the room of the store.

    So a request can be pushed out only if it is older than the window. Were the
    window shorter, that would be a sign-in still under way.
    """
    assert WINDOW_S > LOGIN_TTL_S


async def test_a_flood_from_many_addresses_leaves_every_sign_in_alone(
    settings: Settings, backend: FakeBackend, monkeypatch: pytest.MonkeyPatch
) -> None:
    room = 5
    monkeypatch.setattr("app.store.MAX_WAITING", room)
    monkeypatch.setattr("app.auth_routes.MAX_WAITING", room)
    transport = httpx2.ASGITransport(app=backend.app)
    async with running(create_app(settings, backend_transport=transport)) as client:
        known = await sign_in(client)
        under_way = await open_login(client, await client_id_for(client))
        answers = []
        for number in range(40):
            address = f"198.51.100.{number}"
            answers.append((await register(client, address=address)).status_code)
            await authorize(client, known.client_id, address=address)
            await client.get(
                "/authorize?client_id=made-up", headers={"x-forwarded-for": address}
            )

        assert set(answers) == {201, 429}
        # The one who was about to type the password, and the one already inside.
        assert (await submit(client, under_way)).status_code == 303
        renewed = await refresh(client, known.client_id, known.refresh)
        assert renewed.status_code == 200

    with sqlite3.connect(settings.db_path) as raw:
        (clients,) = raw.execute("SELECT count(*) FROM client").fetchone()
        (requests,) = raw.execute("SELECT count(*) FROM login_request").fetchone()
    assert clients <= room + 2
    assert requests <= room + 1


async def test_a_client_already_let_in_can_sign_in_again_during_a_flood(
    settings: Settings, backend: FakeBackend, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr("app.auth_routes.MAX_WAITING", 5)
    transport = httpx2.ASGITransport(app=backend.app)
    async with running(create_app(settings, backend_transport=transport)) as client:
        known = await sign_in(client)
        newcomer = await client_id_for(client)
        flood = [
            await authorize(client, newcomer, address=f"198.51.100.{number}")
            for number in range(10)
        ]
        assert flood[-1].status_code == 429

        assert (await authorize(client, known.client_id)).status_code == 302


def test_the_store_never_pushes_out_a_client_who_was_let_in(tmp_path: Path) -> None:
    from app.store import Client, Store

    store = Store(tmp_path / "mcp.db")

    def ask(client_id: str, secret: str) -> None:
        store.add_login_request(
            secret,
            client_id=client_id,
            redirect_uri=HOSTED,
            redirect_uri_explicit=True,
            code_challenge=CHALLENGE,
            state=None,
        )

    store.add_client(Client("known", "Claude", (HOSTED,)))
    ask("known", "first")
    assert store.take_login_request("first", "code") is not None
    ask("known", "second")
    for number in range(MAX_WAITING + 1):
        store.add_client(Client(str(number), "flood", (HOSTED,)))
        ask(str(number), f"secret-{number}")

    assert store.client("known") is not None
    assert store.login_request("second") is not None
    assert store.client("0") is None
    assert store.client(str(MAX_WAITING)) is not None
    store.close()


def test_one_client_cannot_pile_up_login_requests(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from app.store import Client, Store

    monkeypatch.setattr("app.store.MAX_WAITING", 3)
    store = Store(tmp_path / "mcp.db")
    store.add_client(Client("waiting", "Claude", (HOSTED,)))
    for number in range(5):
        store.add_login_request(
            f"secret-{number}",
            client_id="waiting",
            redirect_uri=HOSTED,
            redirect_uri_explicit=True,
            code_challenge=CHALLENGE,
            state=None,
        )

    kept = [store.login_request(f"secret-{n}") is not None for n in range(5)]
    assert kept == [False, False, True, True, True]
    store.close()


@pytest.mark.parametrize("host", ["evil.example", "127.0.0.1:8826", "localhost"])
async def test_a_foreign_host_is_refused_everywhere(
    client: httpx2.AsyncClient, host: str
) -> None:
    """DNS rebinding: the attacker's page reaches this address under its own name."""
    token = (await sign_in(client)).access

    for path in ("/.well-known/oauth-authorization-server", "/login", "/healthz"):
        assert (await client.get(path, headers={"host": host})).status_code == 400
    answer = await client.post(
        "/mcp", headers={"host": host, "authorization": f"Bearer {token}"}
    )
    assert answer.status_code == 400


async def test_a_foreign_origin_is_refused_with_a_valid_token(
    client: httpx2.AsyncClient,
) -> None:
    token = (await sign_in(client)).access

    answer = await client.post(
        "/mcp",
        json={"jsonrpc": "2.0", "id": 1, "method": "ping"},
        headers={
            "accept": "application/json, text/event-stream",
            "authorization": f"Bearer {token}",
            "origin": "https://evil.example",
        },
    )

    assert answer.status_code == 403


async def test_an_oversized_body_is_refused_before_it_is_read(
    client: httpx2.AsyncClient,
) -> None:
    for path in ("/register", "/token", "/login", "/mcp"):
        answer = await client.post(path, content=b"x" * 300_000)
        assert answer.status_code in {401, 413}, path


def test_the_database_file_is_created_with_its_directory(tmp_path: Path) -> None:
    from app.store import Store

    Store(tmp_path / "deep" / "mcp.db").close()

    assert (tmp_path / "deep" / "mcp.db").exists()
