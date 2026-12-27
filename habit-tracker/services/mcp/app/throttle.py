# [review:need-review] PHASE-03/326
# summary: limiter of attempts per address and in total over one sliding window — for the password, for registering a client and for asking to sign in — and the address an attempt is counted against
"""
How many times something may be tried: a password above all.

An attempt is counted before the password is checked and stays counted when it
was wrong, so a burst of parallel guesses is limited like a slow sequence. One
list holds both limits: it never grows past the total, which bounds the memory an
attacker with many addresses can take.
"""

from __future__ import annotations

import time
from collections.abc import Callable
from ipaddress import IPv4Address, ip_address, ip_network

from starlette.requests import Request

FORWARDED_FOR = "x-forwarded-for"
UNKNOWN_SOURCE = "unknown"
# One home or one server gets a whole /64; counting single IPv6 addresses would
# hand its owner 2**64 fresh limits.
IPV6_PREFIX = 64


class AttemptThrottle:
    def __init__(
        self,
        *,
        per_source: int,
        total: int,
        window_s: float,
        clock: Callable[[], float] = time.time,
    ) -> None:
        self._per_source = per_source
        self._total = total
        self._window_s = window_s
        self._clock = clock
        self._attempts: list[tuple[float, str]] = []

    def admit(self, source: str) -> bool:
        """Count one attempt of `source`, or refuse it and count nothing."""
        now = self._clock()
        self._attempts = [
            (at, who) for at, who in self._attempts if now - at < self._window_s
        ]
        mine = sum(who == source for _, who in self._attempts)
        if mine >= self._per_source or len(self._attempts) >= self._total:
            return False
        self._attempts.append((now, source))
        return True

    def clear(self, source: str) -> None:
        """Forget `source`: it has just proved it knows the password."""
        self._attempts = [(at, who) for at, who in self._attempts if who != source]


def client_source(request: Request, *, trust_proxy: bool) -> str:
    """
    The address an attempt is counted against.

    Behind a proxy it is the last entry of `X-Forwarded-For`, the one the proxy
    wrote itself; the entries before it are whatever the client sent.
    """
    raw = request.client.host if request.client else UNKNOWN_SOURCE
    if trust_proxy:
        forwarded = ",".join(request.headers.getlist(FORWARDED_FOR))
        raw = forwarded.rsplit(",", 1)[-1].strip() or raw
    try:
        address = ip_address(raw)
    except ValueError:
        return UNKNOWN_SOURCE
    if isinstance(address, IPv4Address):
        return str(address)
    if address.ipv4_mapped is not None:
        return str(address.ipv4_mapped)
    return str(ip_network((address, IPV6_PREFIX), strict=False))
