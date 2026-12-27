# [review:need-review] PHASE-03/326
# summary: the owner's password — a scrypt hash in a one-line format that survives a compose .env file, its verification with a cap on the length, and `python -m app.password`, which asks for the password and prints the hash
"""
The one password of the service and the hash it is stored as.

The format is `scrypt:n:r:p:salt:key` with hex values. No `$` on purpose: compose
interpolates `$` inside `.env`, so the usual `$argon2id$v=19$…` reaches the
container with its pieces missing, and the owner sees "wrong password".
"""

from __future__ import annotations

import getpass
import hashlib
import hmac
import secrets
import sys
import unicodedata
from dataclasses import dataclass

SCHEME = "scrypt"
# OWASP's scrypt setting for 32 MiB of memory per guess.
COST = 2**15
BLOCK_SIZE = 8
PARALLELISM = 3
SALT_BYTES = 16
KEY_BYTES = 32
MIN_PASSWORD_LENGTH = 12
# Normalizing sorts a run of combining marks by insertion, so a long enough text
# instead of a password would hold the whole process for seconds.
MAX_PASSWORD_LENGTH = 1024

FORMAT_HINT = (
    "expected scrypt:n:r:p:salt:key as printed by `python -m app.password`, "
    f"with n of at least {COST}"
)


def _derive(password: str, *, salt: bytes, n: int, r: int, p: int) -> bytes:
    # The same letter typed on a phone and on a Mac may arrive composed or not.
    secret = unicodedata.normalize("NFC", password).encode("utf-8")
    # OpenSSL refuses anything over 32 MiB unless told otherwise, and the
    # working set is slightly larger than the 128 * n * r of the table alone.
    return hashlib.scrypt(
        secret, salt=salt, n=n, r=r, p=p, maxmem=256 * n * r, dklen=KEY_BYTES
    )


@dataclass(frozen=True)
class PasswordHash:
    """A parsed hash. The parts never appear in a repr or in an error."""

    n: int
    r: int
    p: int
    salt: bytes
    key: bytes

    def __repr__(self) -> str:
        return "PasswordHash(...)"

    @classmethod
    def parse(cls, text: str) -> PasswordHash:
        try:
            scheme, n, r, p, salt, key = text.strip().split(":")
            parsed = cls(
                int(n), int(r), int(p), bytes.fromhex(salt), bytes.fromhex(key)
            )
        except ValueError:
            raise ValueError(FORMAT_HINT) from None
        if (
            scheme != SCHEME
            or parsed.n < COST
            or len(parsed.salt) < SALT_BYTES
            or len(parsed.key) != KEY_BYTES
        ):
            raise ValueError(FORMAT_HINT)
        return parsed

    def verify(self, password: str) -> bool:
        """Slow by design: call it off the event loop."""
        if len(password) > MAX_PASSWORD_LENGTH:
            return False
        candidate = _derive(password, salt=self.salt, n=self.n, r=self.r, p=self.p)
        return hmac.compare_digest(candidate, self.key)


def hash_password(password: str) -> str:
    if not MIN_PASSWORD_LENGTH <= len(password) <= MAX_PASSWORD_LENGTH:
        raise ValueError(
            f"from {MIN_PASSWORD_LENGTH} to {MAX_PASSWORD_LENGTH} characters"
        )
    salt = secrets.token_bytes(SALT_BYTES)
    key = _derive(password, salt=salt, n=COST, r=BLOCK_SIZE, p=PARALLELISM)
    return f"{SCHEME}:{COST}:{BLOCK_SIZE}:{PARALLELISM}:{salt.hex()}:{key.hex()}"


def main() -> None:
    password = getpass.getpass("Пароль для входа в MCP: ")
    if password != getpass.getpass("Ещё раз: "):
        sys.exit("Пароли не совпали.")
    try:
        print(hash_password(password))
    except ValueError:
        sys.exit(
            f"Пароль не подходит: нужно от {MIN_PASSWORD_LENGTH} "
            f"до {MAX_PASSWORD_LENGTH} знаков."
        )


if __name__ == "__main__":
    main()
