# [review:need-review] PHASE-03/326
# summary: SQLite behind the sign-in — clients, login requests, codes and token chains, with every secret reduced to its sha256 on the way in, single-use enforced by one UPDATE, a replay ending the whole chain and a chain ending on its own after ninety days; also the marks this service made, undone ones included
"""
What the service remembers.

Callers pass tokens and codes as they are; only this module knows they are kept
as sha256, so no caller can store a usable one by mistake. sha256 without a salt
is enough here: the values are 256 random bits, there is nothing to guess.

Every method is one transaction under one lock and blocks for the time of a
local SQLite write; the async side calls them in a thread.
"""

from __future__ import annotations

import hashlib
import json
import os
import sqlite3
import threading
import time
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Literal
from uuid import uuid4

LOGIN_TTL_S = 10 * 60
CODE_TTL_S = 5 * 60
ACCESS_TTL_S = 60 * 60
REFRESH_TTL_S = 30 * 24 * 60 * 60
# Every refresh starts the thirty days anew, so without an end of its own a stolen
# token that nobody else uses would live for ever.
CHAIN_TTL_S = 90 * 24 * 60 * 60
# Claude registers a client before the person has seen the login page; one that
# nobody approved is of no use the next day.
WAITING_CLIENT_TTL_S = 24 * 60 * 60
# Registration is open to anyone who finds the address, so what it can leave
# behind is capped and the oldest goes first. Only clients nobody has let in are
# counted and only they are dropped.
MAX_WAITING = 1000
PRIVATE_FILE = 0o600
PRIVATE_DIR = 0o700

TokenKind = Literal["access", "refresh"]

SCHEMA = """
CREATE TABLE IF NOT EXISTS client (
    client_id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    redirect_uris TEXT NOT NULL,
    created_at REAL NOT NULL,
    approved INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS login_request (
    hash TEXT PRIMARY KEY,
    client_id TEXT NOT NULL REFERENCES client ON DELETE CASCADE,
    redirect_uri TEXT NOT NULL,
    redirect_uri_explicit INTEGER NOT NULL,
    code_challenge TEXT NOT NULL,
    state TEXT,
    created_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS auth_code (
    hash TEXT PRIMARY KEY,
    client_id TEXT NOT NULL REFERENCES client ON DELETE CASCADE,
    chain_id TEXT NOT NULL,
    redirect_uri TEXT NOT NULL,
    redirect_uri_explicit INTEGER NOT NULL,
    code_challenge TEXT NOT NULL,
    expires_at REAL NOT NULL,
    chain_ends_at REAL NOT NULL,
    used INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS token (
    hash TEXT PRIMARY KEY,
    kind TEXT NOT NULL,
    client_id TEXT NOT NULL REFERENCES client ON DELETE CASCADE,
    chain_id TEXT NOT NULL,
    expires_at REAL NOT NULL,
    chain_ends_at REAL NOT NULL,
    used INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS token_chain ON token (chain_id);
CREATE TABLE IF NOT EXISTS own_mark (
    event_id INTEGER PRIMARY KEY,
    undone INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS grant_scope (fingerprint TEXT PRIMARY KEY);
"""


@dataclass(frozen=True)
class Client:
    client_id: str
    name: str
    redirect_uris: tuple[str, ...]


@dataclass(frozen=True)
class LoginRequest:
    client_id: str
    client_name: str
    redirect_uri: str
    redirect_uri_explicit: bool
    code_challenge: str
    state: str | None


@dataclass(frozen=True)
class Code:
    client_id: str
    redirect_uri: str
    redirect_uri_explicit: bool
    code_challenge: str
    expires_at: float


@dataclass(frozen=True)
class Token:
    client_id: str
    expires_at: float


@dataclass(frozen=True)
class TokenPair:
    access: str
    refresh: str


def _sha256(secret: str) -> str:
    return hashlib.sha256(secret.encode("utf-8")).hexdigest()


class Store:
    def __init__(self, path: Path, clock: Callable[[], float] = time.time) -> None:
        path.parent.mkdir(parents=True, exist_ok=True, mode=PRIVATE_DIR)
        # Created before SQLite opens it: SQLite would use the default mask, and
        # its journal files copy the mode of the database.
        os.close(os.open(path, os.O_CREAT | os.O_RDWR, PRIVATE_FILE))
        self._db = sqlite3.connect(path, check_same_thread=False)
        self._db.row_factory = sqlite3.Row
        self._db.execute("PRAGMA foreign_keys = ON")
        self._db.executescript(SCHEMA)
        self._lock = threading.Lock()
        self._clock = clock

    def close(self) -> None:
        with self._lock:
            self._db.close()

    @contextmanager
    def _transaction(self) -> Iterator[sqlite3.Connection]:
        with self._lock, self._db:
            yield self._db

    def keep_grants_of(self, *identity: str) -> None:
        """
        Drop every grant given under another password or for another address.

        Changing the password is how the owner throws everyone out, so tokens
        issued before the change must not outlive it.
        """
        fingerprint = _sha256("\n".join(identity))
        with self._transaction() as db:
            known = db.execute("SELECT fingerprint FROM grant_scope").fetchone()
            if known is not None and known["fingerprint"] == fingerprint:
                return
            for table in ("token", "auth_code", "login_request", "grant_scope"):
                db.execute(f"DELETE FROM {table}")
            db.execute("INSERT INTO grant_scope VALUES (?)", (fingerprint,))

    def add_client(self, client: Client) -> None:
        now = self._clock()
        with self._transaction() as db:
            db.execute(
                "INSERT INTO client (client_id, name, redirect_uris, created_at)"
                " VALUES (?, ?, ?, ?)",
                (client.client_id, client.name, json.dumps(client.redirect_uris), now),
            )
            db.execute(
                "DELETE FROM client WHERE approved = 0 AND (created_at < ?"
                " OR rowid NOT IN (SELECT rowid FROM client WHERE approved = 0"
                " ORDER BY created_at DESC, rowid DESC LIMIT ?))",
                (now - WAITING_CLIENT_TTL_S, MAX_WAITING),
            )

    def client(self, client_id: str) -> Client | None:
        with self._transaction() as db:
            row = db.execute(
                "SELECT * FROM client WHERE client_id = ?", (client_id,)
            ).fetchone()
        if row is None:
            return None
        return Client(
            row["client_id"], row["name"], tuple(json.loads(row["redirect_uris"]))
        )

    def has_signed_in(self, client_id: str) -> bool:
        with self._transaction() as db:
            row = db.execute(
                "SELECT approved FROM client WHERE client_id = ?", (client_id,)
            ).fetchone()
        return row is not None and bool(row["approved"])

    def add_login_request(
        self,
        secret: str,
        *,
        client_id: str,
        redirect_uri: str,
        redirect_uri_explicit: bool,
        code_challenge: str,
        state: str | None,
    ) -> None:
        now = self._clock()
        with self._transaction() as db:
            db.execute(
                "INSERT INTO login_request VALUES (?, ?, ?, ?, ?, ?, ?)",
                (
                    _sha256(secret),
                    client_id,
                    redirect_uri,
                    redirect_uri_explicit,
                    code_challenge,
                    state,
                    now,
                ),
            )
            waiting = (
                "SELECT login_request.rowid FROM login_request"
                " JOIN client USING (client_id) WHERE approved = 0"
            )
            db.execute(
                "DELETE FROM login_request WHERE created_at < ?"
                f" OR (rowid IN ({waiting}) AND rowid NOT IN ({waiting}"
                " ORDER BY login_request.created_at DESC, login_request.rowid DESC"
                " LIMIT ?))",
                (now - LOGIN_TTL_S, MAX_WAITING),
            )

    def login_request(self, secret: str) -> LoginRequest | None:
        with self._transaction() as db:
            return self._login_request(db, secret)

    def _login_request(
        self, db: sqlite3.Connection, secret: str
    ) -> LoginRequest | None:
        row = db.execute(
            "SELECT login_request.*, client.name FROM login_request"
            " JOIN client USING (client_id) WHERE hash = ? AND login_request.created_at"
            " >= ?",
            (_sha256(secret), self._clock() - LOGIN_TTL_S),
        ).fetchone()
        if row is None:
            return None
        return LoginRequest(
            client_id=row["client_id"],
            client_name=row["name"],
            redirect_uri=row["redirect_uri"],
            redirect_uri_explicit=bool(row["redirect_uri_explicit"]),
            code_challenge=row["code_challenge"],
            state=row["state"],
        )

    def take_login_request(
        self, secret: str, code: str | None = None
    ) -> LoginRequest | None:
        """Answer the request once: with `code` the owner agreed, without — not."""
        now = self._clock()
        with self._transaction() as db:
            request = self._login_request(db, secret)
            if request is None:
                return None
            db.execute("DELETE FROM login_request WHERE hash = ?", (_sha256(secret),))
            if code is not None:
                db.execute(
                    "UPDATE client SET approved = 1 WHERE client_id = ?",
                    (request.client_id,),
                )
                db.execute(
                    "INSERT INTO auth_code (hash, client_id, chain_id, redirect_uri,"
                    " redirect_uri_explicit, code_challenge, expires_at,"
                    " chain_ends_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                    (
                        _sha256(code),
                        request.client_id,
                        str(uuid4()),
                        request.redirect_uri,
                        request.redirect_uri_explicit,
                        request.code_challenge,
                        now + CODE_TTL_S,
                        now + CHAIN_TTL_S,
                    ),
                )
        return request

    def code(self, secret: str) -> Code | None:
        """A code that has not expired, used or not: `redeem` tells them apart."""
        with self._transaction() as db:
            row = db.execute(
                "SELECT * FROM auth_code WHERE hash = ? AND expires_at > ?",
                (_sha256(secret), self._clock()),
            ).fetchone()
        if row is None:
            return None
        return Code(
            client_id=row["client_id"],
            redirect_uri=row["redirect_uri"],
            redirect_uri_explicit=bool(row["redirect_uri_explicit"]),
            code_challenge=row["code_challenge"],
            expires_at=row["expires_at"],
        )

    def token(self, secret: str, kind: TokenKind) -> Token | None:
        """A token that has not expired; a used refresh token is still found."""
        with self._transaction() as db:
            row = db.execute(
                "SELECT * FROM token WHERE hash = ? AND kind = ? AND expires_at > ?",
                (_sha256(secret), kind, self._clock()),
            ).fetchone()
        return None if row is None else Token(row["client_id"], row["expires_at"])

    def redeem_code(self, secret: str, pair: TokenPair) -> bool:
        return self._redeem("auth_code", secret, pair)

    def rotate(self, secret: str, pair: TokenPair) -> bool:
        return self._redeem("token", secret, pair)

    def _redeem(
        self, table: Literal["auth_code", "token"], secret: str, pair: TokenPair
    ) -> bool:
        """
        Turn a one-time secret into the next pair of its chain.

        A second use means two parties hold the secret, and there is no telling
        which of them is the owner: the whole chain ends. The UPDATE decides, so
        two simultaneous requests cannot both win.
        """
        now = self._clock()
        with self._transaction() as db:
            row = db.execute(
                f"SELECT client_id, chain_id, chain_ends_at FROM {table}"
                " WHERE hash = ?",
                (_sha256(secret),),
            ).fetchone()
            if row is None:
                return False
            won = db.execute(
                f"UPDATE {table} SET used = 1"
                " WHERE hash = ? AND used = 0 AND expires_at > ?",
                (_sha256(secret), now),
            ).rowcount
            if not won:
                db.execute("DELETE FROM token WHERE chain_id = ?", (row["chain_id"],))
                return False
            db.execute("DELETE FROM token WHERE expires_at <= ?", (now,))
            db.execute("DELETE FROM auth_code WHERE expires_at <= ?", (now,))
            chain_ends_at = row["chain_ends_at"]
            db.executemany(
                "INSERT INTO token (hash, kind, client_id, chain_id, expires_at,"
                " chain_ends_at) VALUES (?, ?, ?, ?, ?, ?)",
                [
                    (
                        _sha256(token),
                        kind,
                        row["client_id"],
                        row["chain_id"],
                        min(now + ttl, chain_ends_at),
                        chain_ends_at,
                    )
                    for token, kind, ttl in (
                        (pair.access, "access", ACCESS_TTL_S),
                        (pair.refresh, "refresh", REFRESH_TTL_S),
                    )
                ],
            )
        return True

    def revoke(self, secret: str) -> None:
        """End the chain a token of either kind belongs to."""
        with self._transaction() as db:
            db.execute(
                "DELETE FROM token WHERE chain_id IN"
                " (SELECT chain_id FROM token WHERE hash = ?)",
                (_sha256(secret),),
            )

    def remember_mark(self, event_id: int) -> None:
        with self._transaction() as db:
            db.execute(
                "INSERT OR IGNORE INTO own_mark (event_id) VALUES (?)", (event_id,)
            )

    def last_mark(self) -> int | None:
        """The newest mark made here and not taken back yet."""
        with self._transaction() as db:
            (event_id,) = db.execute(
                "SELECT max(event_id) FROM own_mark WHERE undone = 0"
            ).fetchone()
        return None if event_id is None else int(event_id)

    def mark_undone(self, event_id: int) -> None:
        """Keep the row: a repeat of its key would otherwise make it the last again."""
        with self._transaction() as db:
            db.execute("UPDATE own_mark SET undone = 1 WHERE event_id = ?", (event_id,))
