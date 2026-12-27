# [review:need-review] PHASE-03/334
# summary: refused credentials are told apart from a failed answer in both CLI formats and in the API backend; every one-shot endpoint answers them with 503, the chat with its own code, the log names the reason, and an ordinary failure stays a 502
import ast
import asyncio
import json
import logging
from collections.abc import AsyncIterator, Sequence
from pathlib import Path
from typing import Any

import anthropic
import httpx
import pytest
from httpx import AsyncClient

from app.api.chat import ERROR_CODE_ACCESS, ERROR_CODE_STATUS, _machine_code
from app.api.deps import get_llm_client
from app.api.insights import get_llm_client as get_insights_client
from app.api.llm_failure import ACCESS_REFUSED_DETAIL, llm_failure
from app.llm.chat.client import (
    ChatChunk,
    CliChatClient,
    is_access_refusal,
)
from app.llm.chat.prompt import ChatTurn
from app.llm.cli import CliInsightsClient
from app.llm.client import LLMAccessError, LLMClient, LLMError, error_from_api
from app.main import app
from app.models.chat import MESSAGE_ROLE_USER

API_DIR = Path(__file__).parents[1] / "app" / "api"
# What CLI 2.1.316 printed on the server on 2026-12-27.
ORG_REFUSAL = (
    "Your organization has disabled Claude subscription access for Claude Code · "
    "Use an Anthropic API key instead, or ask your admin to enable access"
)
REFUSALS = [
    ORG_REFUSAL,
    "Failed to authenticate. API Error: 401 OAuth access token is invalid.",
    "Invalid API key · Please run /login",
    "Not logged in · Please run /login",
]


class FakeStdin:
    def write(self, data: bytes) -> None: ...

    async def drain(self) -> None: ...

    def close(self) -> None: ...


class FakeStdout:
    def __init__(self, lines: list[bytes]) -> None:
        self._lines = lines

    async def readline(self) -> bytes:
        return self._lines.pop(0) if self._lines else b""


class FakeProcess:
    """A CLI that printed `output` and left with code 1."""

    def __init__(self, output: bytes, stderr: bytes = b"") -> None:
        self._output = output
        self._stderr = stderr
        self.stdin = FakeStdin()
        self.stdout = FakeStdout(output.splitlines(keepends=True))
        self.returncode: int | None = None

    async def communicate(self, input: bytes | None = None) -> tuple[bytes, bytes]:
        self.returncode = 1
        return self._output, self._stderr

    async def wait(self) -> int:
        self.returncode = 1
        return 1

    def kill(self) -> None:
        self.returncode = -9


def install_cli(monkeypatch: pytest.MonkeyPatch, process: FakeProcess) -> None:
    async def spawn(*args: str, **kwargs: Any) -> FakeProcess:
        return process

    monkeypatch.setattr(asyncio, "create_subprocess_exec", spawn)


def result_line(status: int | None) -> bytes:
    event = {
        "type": "result",
        "is_error": True,
        "api_error_status": status,
        "result": ORG_REFUSAL,
        "session_id": "s",
        "usage": {"input_tokens": 0, "output_tokens": 0},
    }
    return json.dumps(event).encode() + b"\n"


async def run_turn(tmp_path: Path) -> list[ChatChunk]:
    client = CliChatClient(cwd=str(tmp_path), config_dir=str(tmp_path))
    turns: Sequence[ChatTurn] = [ChatTurn(MESSAGE_ROLE_USER, "вопрос")]
    stream: AsyncIterator[ChatChunk] = client.stream_turn(
        system_prompt="x", turns=turns
    )
    return [chunk async for chunk in stream]


@pytest.mark.asyncio
class TestCli:
    @pytest.mark.parametrize("text", REFUSALS)
    @pytest.mark.parametrize("into_stderr", [False, True], ids=["stdout", "stderr"])
    async def test_a_refused_one_shot_call_is_an_access_error(
        self,
        monkeypatch: pytest.MonkeyPatch,
        tmp_path: Path,
        text: str,
        into_stderr: bool,
    ) -> None:
        said = text.encode()
        process = FakeProcess(b"", said) if into_stderr else FakeProcess(said)
        install_cli(monkeypatch, process)

        with pytest.raises(LLMAccessError) as caught:
            await CliInsightsClient(cwd=str(tmp_path)).generate("секрет дня")

        assert text not in str(caught.value)
        assert "секрет" not in str(caught.value)

    async def test_any_other_exit_is_not_an_access_error(
        self, monkeypatch: pytest.MonkeyPatch, tmp_path: Path
    ) -> None:
        install_cli(monkeypatch, FakeProcess(b"API Error: 529 Overloaded"))

        with pytest.raises(LLMError) as caught:
            await CliInsightsClient(cwd=str(tmp_path)).generate("x")

        assert not isinstance(caught.value, LLMAccessError)

    @pytest.mark.parametrize("status", [401, 403])
    async def test_a_refused_turn_ends_before_its_result_is_read_as_usage(
        self, monkeypatch: pytest.MonkeyPatch, tmp_path: Path, status: int
    ) -> None:
        install_cli(monkeypatch, FakeProcess(result_line(status)))

        with pytest.raises(LLMAccessError):
            await run_turn(tmp_path)

    async def test_an_overloaded_turn_is_an_ordinary_failure(
        self, monkeypatch: pytest.MonkeyPatch, tmp_path: Path
    ) -> None:
        install_cli(monkeypatch, FakeProcess(result_line(529)))

        with pytest.raises(LLMError) as caught:
            await run_turn(tmp_path)

        assert not isinstance(caught.value, LLMAccessError)


def test_words_of_an_answer_are_not_a_refusal() -> None:
    """Only the CLI's own result line counts, whatever the answer talks about."""
    delta = {"type": "stream_event", "event": {"text": '"api_error_status": 403'}}
    assert not is_access_refusal(json.dumps(delta).encode())
    assert not is_access_refusal(b'"api_error_status" not json')
    assert not is_access_refusal(result_line(None))


@pytest.mark.parametrize(
    ("status", "refused"), [(401, True), (403, True), (429, False), (500, False)]
)
def test_the_api_backend_tells_a_refused_key_by_its_status(
    status: int, refused: bool
) -> None:
    response = httpx.Response(status, request=httpx.Request("POST", "http://test"))
    error = error_from_api(
        anthropic.APIStatusError("секрет", response=response, body=None), "api"
    )

    assert isinstance(error, LLMAccessError) is refused
    assert "секрет" not in str(error)


class RefusedLLM(LLMClient):
    def __init__(self, error: LLMError) -> None:
        self._error = error

    async def generate(self, prompt: str) -> str:
        raise self._error


@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("url", "body"),
    [
        ("/api/v1/insights", {"period_days": 7}),
        ("/api/v1/onboarding/draft", {"transcript": "хочу пить воду"}),
        (
            "/api/v1/daily-summary/draft",
            {"transcript": "пил воду", "entry_date": "2026-12-27"},
        ),
    ],
)
@pytest.mark.parametrize(
    ("error", "status"),
    [(LLMAccessError(), 503), (LLMError("claude CLI timed out"), 502)],
    ids=["access", "failure"],
)
async def test_an_endpoint_says_whether_a_retry_can_help(
    client: AsyncClient,
    caplog: pytest.LogCaptureFixture,
    url: str,
    body: dict[str, Any],
    error: LLMError,
    status: int,
) -> None:
    for dependency in (get_llm_client, get_insights_client):
        app.dependency_overrides[dependency] = lambda: RefusedLLM(error)

    with caplog.at_level(logging.WARNING):
        response = await client.post(url, json=body)

    assert response.status_code == status, response.text
    assert str(error) in caplog.text
    if status == 503:
        assert response.json()["detail"] == ACCESS_REFUSED_DETAIL


def test_every_endpoint_goes_through_the_one_translation() -> None:
    """A handler of LLMError that builds its own 502 would hide the refusal again."""
    strays = []
    for path in sorted(API_DIR.glob("*.py")):
        for node in ast.walk(ast.parse(path.read_text(encoding="utf-8"))):
            if not isinstance(node, ast.ExceptHandler) or node.type is None:
                continue
            if "LLMError" not in ast.unparse(node.type):
                continue
            body = "\n".join(ast.unparse(line) for line in node.body)
            if "llm_failure(" not in body and "_machine_code(" not in body:
                strays.append(f"{path.name}:{node.lineno}")
    assert strays == []


def test_the_chat_has_a_code_of_its_own_for_it() -> None:
    assert _machine_code(LLMAccessError()) == ERROR_CODE_ACCESS
    assert ERROR_CODE_STATUS[ERROR_CODE_ACCESS] == 503


def test_the_failure_keeps_the_detail_of_its_endpoint() -> None:
    logger = logging.getLogger("test")
    failed = llm_failure(LLMError("x"), logger=logger, what="w", detail="Своё.")
    assert (failed.status_code, failed.detail) == (502, "Своё.")
