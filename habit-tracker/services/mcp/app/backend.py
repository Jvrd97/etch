# [review:need-review] PHASE-03/326
# summary: HTTP client of the Etch backend — the key in a header, every failure turned into this service's own sentence; the backend's `detail` is shown only where a tool asks for it by status
from __future__ import annotations

import logging
from collections.abc import Mapping
from dataclasses import dataclass
from typing import Any

import httpx2
from mcp.server.mcpserver.exceptions import ToolError
from pydantic import BaseModel, SecretStr, ValidationError

from app.text import clean_text

logger = logging.getLogger(__name__)

API_PREFIX = "/api/v1"
TIMEOUT_S = 15.0
# The backend itself gives the model two minutes to propose a workout.
PROPOSE_TIMEOUT_S = 150.0

UNREACHABLE = "Etch сейчас недоступен."
TOO_SLOW = "Etch не ответил вовремя. Запись могла пройти: проверь чтением."
UNREADABLE = "Etch ответил в незнакомом виде."
REFUSED = "Etch отклонил запрос."
BY_STATUS: Mapping[int, str] = {
    401: "Etch не принял ключ этого сервиса.",
    403: "Etch не принял ключ этого сервиса.",
    404: "В Etch такого нет.",
    409: "Etch отклонил запись: она противоречит тому, что уже записано.",
    422: "Etch отклонил запрос: значения не подходят.",
}


@dataclass(frozen=True)
class Reply:
    status: int
    data: Any


class Backend:
    def __init__(
        self,
        url: str,
        key: SecretStr,
        transport: httpx2.AsyncBaseTransport | None = None,
    ) -> None:
        self._http = httpx2.AsyncClient(
            base_url=url.rstrip("/") + API_PREFIX,
            headers={"X-API-Key": key.get_secret_value()},
            timeout=TIMEOUT_S,
            transport=transport,
        )

    async def close(self) -> None:
        await self._http.aclose()

    async def get(self, path: str, **query: str) -> Any:
        return (await self.send("GET", path, query=query)).data

    async def send(
        self,
        method: str,
        path: str,
        *,
        errors: Mapping[int, str] | None = None,
        query: Mapping[str, str] | None = None,
        body: Any = None,
        headers: Mapping[str, str] | None = None,
        timeout_s: float = TIMEOUT_S,
        shown: int | None = None,
    ) -> Reply:
        """
        One call, or a ToolError in words of this service.

        `errors` says what a status means for this very call. The body of a
        refusal stays here, since a `detail` can carry anything the backend put
        together. `shown` names the one status whose sentence is written for
        clients and goes out as it is.
        """
        try:
            answer = await self._http.request(
                method,
                path,
                params=query,
                json=body,
                headers=headers,
                timeout=timeout_s,
            )
        except httpx2.TimeoutException:
            raise ToolError(TOO_SLOW) from None
        except httpx2.HTTPError as broken:
            logger.warning("backend unreachable: %s", type(broken).__name__)
            raise ToolError(UNREACHABLE) from None
        if not answer.is_success:
            if answer.status_code == shown and (said := _sentence(answer)):
                raise ToolError(said)
            known = {**BY_STATUS, **(errors or {})}
            raise ToolError(known.get(answer.status_code, REFUSED))
        try:
            return Reply(answer.status_code, answer.json())
        except ValueError:
            raise ToolError(UNREADABLE) from None


def _sentence(refusal: httpx2.Response) -> str | None:
    """The `detail` when it is a sentence; the framework's own is a list of inputs."""
    try:
        detail = refusal.json()["detail"]
    except (ValueError, KeyError, TypeError):
        return None
    return clean_text(detail) if isinstance(detail, str) else None


def read[ViewT: BaseModel](model: type[ViewT], data: Any) -> ViewT:
    """Take from `data` what `model` lists and nothing else."""
    try:
        return model.model_validate(data)
    except ValidationError as unexpected:
        # Places and kinds only: the values are what must not be written down.
        places = [
            (error["loc"], error["type"])
            for error in unexpected.errors(include_input=False, include_url=False)
        ]
        logger.error("backend answer does not fit %s: %s", model.__name__, places)
        raise ToolError(UNREADABLE) from None
