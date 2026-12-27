# [review:need-review] PHASE-03/334
# summary: the one translation of a failed model call into an HTTP answer — refused credentials are a 503 (a retry cannot help), everything else the 502 of the endpoint — with the machine reason in the log
import logging

from fastapi import HTTPException, status

from app.llm.client import LLMAccessError, LLMError

ACCESS_REFUSED_DETAIL = (
    "Модель выключена: сервис не принял ключ доступа. Нужен новый токен на сервере."
)


def llm_failure(
    error: LLMError, *, logger: logging.Logger, what: str, detail: str
) -> HTTPException:
    """
    What the endpoint raises when the model did not answer.

    `what` names the use case in the log line. The reason beside it is the
    message of `LLMError`, which by its contract holds no prompt and no answer.
    """
    logger.warning("%s LLM backend failed: %s", what, error)
    if isinstance(error, LLMAccessError):
        return HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=ACCESS_REFUSED_DETAIL,
        )
    return HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail=detail)
