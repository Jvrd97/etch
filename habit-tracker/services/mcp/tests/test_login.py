# [review:need-review] PHASE-03/326
# summary: the login page — password limits per address and in total, CSRF and framing, a request usable once, refusal, client names cut, cleaned and escaped, one password check at a time, and logs that carry no secret
from __future__ import annotations

import asyncio
import logging
import threading
import time

import httpx2
import pytest

from app.login import ATTEMPTS_PER_SOURCE, ATTEMPTS_TOTAL, WINDOW_S
from app.oauth import MAX_CLIENT_NAME
from app.password import PasswordHash
from tests.conftest import PASSWORD, PUBLIC_URL, Clock
from tests.flow import (
    HOSTED,
    LOOPBACK,
    callback_params,
    client_id_for,
    exchange,
    open_login,
    register,
    sign_in,
    submit,
)


async def test_a_wrong_password_gives_no_code(client: httpx2.AsyncClient) -> None:
    form = await open_login(client, await client_id_for(client))

    refused = await submit(client, form, "wrong password")

    assert refused.status_code == 403
    assert "location" not in refused.headers
    # The same form still works: a typo must not send the person back to Claude.
    assert (await submit(client, form)).status_code == 303


async def test_guessing_from_one_address_stops_even_for_the_right_password(
    client: httpx2.AsyncClient, clock: Clock
) -> None:
    form = await open_login(client, await client_id_for(client))
    for _ in range(ATTEMPTS_PER_SOURCE):
        assert (await submit(client, form, "wrong")).status_code == 403

    blocked = await submit(client, form)
    assert blocked.status_code == 429
    assert int(blocked.headers["retry-after"]) > 0

    elsewhere = await submit(client, form, address="198.51.100.7")
    assert elsewhere.status_code == 303
    clock.advance(WINDOW_S + 1)
    later = await open_login(client, await client_id_for(client))
    assert (await submit(client, later)).status_code == 303


async def test_guessing_from_many_addresses_stops_too(
    client: httpx2.AsyncClient,
) -> None:
    form = await open_login(client, await client_id_for(client))
    for number in range(ATTEMPTS_TOTAL):
        address = f"198.51.100.{number}"
        assert (await submit(client, form, "no", address=address)).status_code == 403

    fresh = await submit(client, form, address="203.0.113.99")
    assert fresh.status_code == 429


async def test_a_forged_form_is_refused_before_the_password_is_looked_at(
    client: httpx2.AsyncClient,
) -> None:
    form = await open_login(client, await client_id_for(client))

    assert (await submit(client, form, csrf="forged")).status_code == 403
    assert (await submit(client, form, csrf="")).status_code == 403
    foreign = await submit(client, form, origin="https://evil.example")
    assert foreign.status_code == 403
    assert (await submit(client, form, origin="null")).status_code == 403

    client.cookies.clear()
    assert (await submit(client, form)).status_code == 403


async def test_the_page_cannot_be_framed_cached_or_leak_its_address(
    client: httpx2.AsyncClient,
) -> None:
    form = await open_login(client, await client_id_for(client))

    policy = form.headers["content-security-policy"]
    assert "default-src 'none'" in policy
    assert "frame-ancestors 'none'" in policy
    assert form.headers["x-frame-options"] == "DENY"
    assert form.headers["cache-control"] == "no-store"
    assert form.headers["referrer-policy"] == "same-origin"
    cookie = form.headers["set-cookie"]
    assert cookie.startswith("__Host-")
    for flag in ("Secure", "HttpOnly", "SameSite=strict", "Path=/"):
        assert flag in cookie


async def test_a_request_is_good_for_one_sign_in(client: httpx2.AsyncClient) -> None:
    form = await open_login(client, await client_id_for(client))
    assert (await submit(client, form)).status_code == 303

    again = await submit(client, form)

    assert again.status_code == 400
    assert "location" not in again.headers
    assert (await client.get(form.url)).status_code == 400


async def test_an_unknown_or_missing_request_is_a_plain_page(
    client: httpx2.AsyncClient,
) -> None:
    for url in ("/login", "/login?request=made-up"):
        page = await client.get(url)
        assert page.status_code == 400
        assert page.headers["content-type"].startswith("text/html")


async def test_refusing_tells_the_client_and_needs_no_password(
    client: httpx2.AsyncClient,
) -> None:
    form = await open_login(client, await client_id_for(client))

    answer = await submit(client, form, "", decision="deny")

    assert answer.status_code == 303
    params = callback_params(answer)
    assert params["error"] == "access_denied"
    assert params["iss"] == PUBLIC_URL
    assert "code" not in params


async def test_the_page_names_where_the_answer_goes(client: httpx2.AsyncClient) -> None:
    hosted = await open_login(client, await client_id_for(client))
    assert "claude.ai" in hosted.html
    assert "localhost" not in hosted.html
    # A stranger's claude.ai looks the same from here, so the page says it aloud.
    assert "аккаунт claude.ai, из которого начато подключение" in " ".join(
        hosted.html.split()
    )
    assert "чужой аккаунт" in hosted.html

    local = await open_login(client, await client_id_for(client, LOOPBACK), LOOPBACK)
    assert "localhost" in local.html
    assert "Claude Code" in local.html


async def test_a_client_name_is_text_not_markup(client: httpx2.AsyncClient) -> None:
    answer = await register(client, client_name='<script>alert("x")</script>' * 20)

    form = await open_login(client, answer.json()["client_id"])

    assert "<script" not in form.html
    assert "&lt;script&gt;" in form.html
    assert len(form.html) < 6000


@pytest.mark.parametrize(
    ("name", "shown"),
    [
        ("Claude\u200b\u202e\n Code", "Claude Code"),
        ("\u3164\u200b", "без имени"),
        ("n" * 500, "n" * MAX_CLIENT_NAME),
        (None, "без имени"),
    ],
)
async def test_a_client_name_is_cut_and_cleaned(
    client: httpx2.AsyncClient, name: str | None, shown: str
) -> None:
    answer = await register(client, client_name=name)

    form = await open_login(client, answer.json()["client_id"])

    assert f"«{shown}»" in form.html


@pytest.mark.parametrize("seed", ["1тысяч", "1 000 ", "\u0315\u0316"])
async def test_a_huge_client_name_costs_nothing(
    client: httpx2.AsyncClient, seed: str
) -> None:
    """
    One such request, sent without a password, used to stop the service.

    Long enough to take seconds if it is worked through, and only seconds.
    """
    name = seed * (20_000 // len(seed))

    started = time.perf_counter()
    answer = await register(client, client_name=name)

    assert answer.status_code == 201
    assert time.perf_counter() - started < 1


async def test_passwords_are_checked_one_at_a_time(
    client: httpx2.AsyncClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Each check takes 32 MiB: thirty at once would take a gigabyte."""
    lock, running, most = threading.Lock(), 0, 0

    def verify(_: PasswordHash, password: str) -> bool:
        nonlocal running, most
        with lock:
            running += 1
            most = max(most, running)
        time.sleep(0.02)
        with lock:
            running -= 1
        return False

    form = await open_login(client, await client_id_for(client))
    monkeypatch.setattr(PasswordHash, "verify", verify)

    answers = await asyncio.gather(
        *(
            submit(client, form, "no", address=f"198.51.100.{number}")
            for number in range(6)
        )
    )

    assert {one.status_code for one in answers} == {403}
    assert most == 1


async def test_logs_carry_neither_password_nor_token_nor_address(
    client: httpx2.AsyncClient, caplog: pytest.LogCaptureFixture
) -> None:
    caplog.set_level(logging.DEBUG)
    form = await open_login(client, await client_id_for(client))
    await submit(client, form, "a wrong guess")
    accepted = await submit(client, form)
    code = callback_params(accepted)["code"]
    tokens = await sign_in(client)
    await exchange(client, tokens.client_id, code, redirect_uri=HOSTED)

    written = "\n".join(
        record.getMessage() for record in caplog.records if record.name[:3] == "app"
    )

    assert "sign-in" in written
    for secret in (
        "a wrong guess",
        PASSWORD,
        form.request,
        form.csrf,
        code,
        tokens.access,
        tokens.refresh,
        "203.0.113.5",
    ):
        assert secret not in written
