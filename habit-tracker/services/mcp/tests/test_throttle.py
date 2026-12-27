# [review:need-review] PHASE-03/326
# summary: the limiter of password attempts — per address and in total, window by window, with an IPv6 /64 counted as one address and the proxy header, in one line or several, trusted only when told to
from __future__ import annotations

from starlette.requests import Request

from app.throttle import AttemptThrottle, client_source
from tests.conftest import Clock


def throttle(clock: Clock) -> AttemptThrottle:
    return AttemptThrottle(per_source=3, total=5, window_s=60, clock=clock)


def test_one_address_runs_out_and_another_does_not() -> None:
    limited = throttle(Clock())

    assert [limited.admit("a") for _ in range(4)] == [True, True, True, False]
    assert limited.admit("b")


def test_many_addresses_together_run_out() -> None:
    limited = throttle(Clock())

    assert [limited.admit(str(n)) for n in range(6)] == [True] * 5 + [False]


def test_the_window_gives_attempts_back() -> None:
    clock = Clock()
    limited = throttle(clock)
    for _ in range(3):
        limited.admit("a")

    clock.advance(61)

    assert limited.admit("a")


def test_a_successful_sign_in_clears_only_its_own_address() -> None:
    limited = throttle(Clock())
    for source in ("a", "a", "b", "b"):
        limited.admit(source)

    limited.clear("a")

    assert limited.admit("a")
    assert limited.admit("b")
    assert not limited.admit("b")


def request_from(peer: str, *forwarded: str) -> Request:
    headers = [(b"x-forwarded-for", one.encode()) for one in forwarded]
    return Request({"type": "http", "client": (peer, 1), "headers": headers})


def test_the_header_is_ignored_unless_the_proxy_is_trusted() -> None:
    request = request_from("10.0.0.1", "203.0.113.5")

    assert client_source(request, trust_proxy=False) == "10.0.0.1"
    assert client_source(request, trust_proxy=True) == "203.0.113.5"


def test_the_address_added_by_the_nearest_proxy_wins() -> None:
    """Everything to the left of it was typed by the client."""
    request = request_from("10.0.0.1", "1.1.1.1, 2.2.2.2, 203.0.113.5")

    assert client_source(request, trust_proxy=True) == "203.0.113.5"


def test_the_header_may_come_in_several_lines() -> None:
    """A client that sends its own line must not decide by being the first."""
    request = request_from("10.0.0.1", "1.1.1.1", "2.2.2.2, 203.0.113.5")

    assert client_source(request, trust_proxy=True) == "203.0.113.5"


def test_an_ipv6_network_counts_as_one_address() -> None:
    first = client_source(request_from("2001:db8:1:2::1"), trust_proxy=False)
    second = client_source(request_from("2001:db8:1:2:ffff::9"), trust_proxy=False)
    other = client_source(request_from("2001:db8:1:3::1"), trust_proxy=False)

    assert first == second != other
