# [review:need-review] PHASE-03/326
# summary: settings from MCP_* variables — a hole or a weak value stops the start with the variable named and its value never printed
from __future__ import annotations

import sys
from pathlib import Path
from urllib.parse import urlsplit

from pydantic import SecretStr, ValidationError, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

from app.password import PasswordHash

ENV_PREFIX = "MCP_"
MCP_PATH = "/mcp"
LOCAL_HOSTS = frozenset({"localhost", "127.0.0.1"})
DEFAULT_PORT = 8826


class Settings(BaseSettings):
    # An error message with the rejected input in it would print a password.
    model_config = SettingsConfigDict(
        env_prefix=ENV_PREFIX, hide_input_in_errors=True, frozen=True
    )

    owner_password_hash: SecretStr
    backend_api_key: SecretStr
    public_url: str
    backend_url: str = "http://localhost:8000"
    db_path: Path = Path("data/mcp.db")
    host: str = "127.0.0.1"
    port: int = DEFAULT_PORT
    # Only behind a proxy that writes X-Forwarded-For itself; otherwise a client
    # could name a new address for every password it tries.
    trust_proxy: bool = False

    @field_validator("owner_password_hash")
    @classmethod
    def _readable_hash(cls, value: SecretStr) -> SecretStr:
        PasswordHash.parse(value.get_secret_value())
        return value

    @field_validator("backend_api_key")
    @classmethod
    def _present_key(cls, value: SecretStr) -> SecretStr:
        if not value.get_secret_value().strip():
            raise ValueError("must not be empty")
        return value

    @field_validator("public_url")
    @classmethod
    def _bare_origin(cls, value: str) -> str:
        """Scheme and host only: every OAuth URL and check is built from it."""
        parts = urlsplit(value.strip())
        local = parts.scheme == "http" and parts.hostname in LOCAL_HOSTS
        if parts.scheme != "https" and not local:
            raise ValueError("must be https://<domain>; http only for localhost")
        if not parts.hostname or "@" in parts.netloc:
            raise ValueError("must name a host and no user")
        if parts.path not in {"", "/"} or parts.query or parts.fragment:
            raise ValueError("must have no path, query or fragment")
        return f"{parts.scheme}://{parts.netloc.lower()}"

    @property
    def resource_url(self) -> str:
        """What a person types into Claude; tokens are issued for this address."""
        return f"{self.public_url}{MCP_PATH}"

    @property
    def netloc(self) -> str:
        return urlsplit(self.public_url).netloc

    @property
    def hostname(self) -> str:
        return urlsplit(self.public_url).hostname or ""

    @property
    def is_https(self) -> bool:
        return self.public_url.startswith("https://")


def load_settings() -> Settings:
    """The settings, or an exit that says which variables to fix."""
    try:
        return Settings()
    except ValidationError as invalid:
        for error in invalid.errors(include_input=False, include_url=False):
            name = ENV_PREFIX + str(error["loc"][0]).upper()
            print(f"{name}: {error['msg']}", file=sys.stderr)
        sys.exit(1)
