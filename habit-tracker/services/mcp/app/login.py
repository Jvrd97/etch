# [review:need-review] PHASE-03/326
# summary: the page where the owner lets a client in — password with attempt limits, a double-submit CSRF token plus an Origin check, headers against framing and caching, and what is being allowed, and to whose account, spelled out
"""
The login page.

There is no session: the password is asked for on every connection, so a browser
left open grants nothing. The page is reached by a link anyone can make, which is
why it says where the answer goes and tells the person to refuse a connection he
did not start.
"""

from __future__ import annotations

import hmac
import logging
import re
import secrets
from html import escape
from urllib.parse import urlsplit

from anyio import CapacityLimiter, to_thread
from starlette.requests import Request
from starlette.responses import HTMLResponse, RedirectResponse, Response
from starlette.routing import Route

from app.config import Settings
from app.oauth import LOGIN_PATH, OwnerAuthProvider, is_loopback
from app.password import PasswordHash
from app.store import LOGIN_TTL_S, LoginRequest
from app.throttle import AttemptThrottle, client_source

logger = logging.getLogger(__name__)

WINDOW_S = 15 * 60
ATTEMPTS_PER_SOURCE = 5
ATTEMPTS_TOTAL = 30
# One guess takes 32 MiB; in parallel the whole allowance would take a gigabyte.
PARALLEL_CHECKS = 1

CSRF_BYTES = 32
CSRF_TOKEN = re.compile(r"[A-Za-z0-9_-]{43}")
NONCE_BYTES = 16

STYLE = """
:root{color-scheme:light dark}
body{font:16px/1.5 system-ui,sans-serif;margin:0;display:grid;place-items:center;
min-height:100vh;background:Canvas;color:CanvasText}
main{width:min(24rem,calc(100vw - 3rem));padding:1.5rem 0}
h1{font-size:1.4rem;margin:0 0 .75rem}
p{margin:0 0 .75rem;overflow-wrap:anywhere}
label{display:block;margin:1rem 0 .25rem}
input,button{font:inherit;box-sizing:border-box;width:100%;min-height:2.75rem;
border:1px solid GrayText;border-radius:.5rem;padding:0 .75rem}
button{margin-top:.75rem;background:transparent;color:inherit;cursor:pointer}
button[value=allow]{background:#1f6f54;border-color:#1f6f54;color:#fff}
.error{color:light-dark(#a3402a,#f0a08c)}
"""

GONE = "Этот вход уже использован или устарел. Вернитесь в Claude и подключитесь снова."
FORGED = "Форма устарела. Вернитесь в Claude и подключитесь снова."
WRONG = "Пароль не подошёл."
BLOCKED = (
    "Слишком много попыток входа. Подождите "
    f"{WINDOW_S // 60} минут и начните подключение снова."
)


class LoginPage:
    def __init__(
        self, settings: Settings, provider: OwnerAuthProvider, throttle: AttemptThrottle
    ) -> None:
        self._origin = settings.public_url
        self._trust_proxy = settings.trust_proxy
        self._secure = settings.is_https
        # The prefix makes a browser refuse the cookie from a sibling subdomain;
        # it demands https, which a run on localhost does not have.
        self._cookie = "__Host-etch-login" if self._secure else "etch-login"
        self._password = PasswordHash.parse(
            settings.owner_password_hash.get_secret_value()
        )
        self._provider = provider
        self._throttle = throttle
        self._checks = CapacityLimiter(PARALLEL_CHECKS)

    def routes(self) -> list[Route]:
        return [
            Route(LOGIN_PATH, self.show, methods=["GET"]),
            Route(LOGIN_PATH, self.submit, methods=["POST"]),
        ]

    async def show(self, request: Request) -> Response:
        secret = request.query_params.get("request", "")
        pending = await self._provider.pending(secret)
        if pending is None:
            return message_page(GONE, 400)
        return self._form(request, secret, pending)

    async def submit(self, request: Request) -> Response:
        form = await request.form()
        fields = {name: value for name, value in form.items() if isinstance(value, str)}
        if not self._is_own_form(request, fields.get("csrf", "")):
            return message_page(FORGED, 403)
        secret = fields.get("request", "")
        pending = await self._provider.pending(secret)
        if pending is None:
            return message_page(GONE, 400)
        if fields.get("decision") != "allow":
            logger.info("sign-in declined")
            return _go(await self._provider.deny(secret))

        source = client_source(request, trust_proxy=self._trust_proxy)
        if not self._throttle.admit(source):
            logger.warning("sign-in blocked: too many attempts")
            return message_page(BLOCKED, 429, {"Retry-After": str(WINDOW_S)})
        if not await to_thread.run_sync(
            self._password.verify, fields.get("password", ""), limiter=self._checks
        ):
            logger.warning("sign-in refused: wrong password")
            return self._form(request, secret, pending, error=WRONG, status=403)
        self._throttle.clear(source)
        logger.info("sign-in accepted")
        return _go(await self._provider.approve(secret))

    def _is_own_form(self, request: Request, csrf: str) -> bool:
        origin = request.headers.get("origin")
        if origin is not None and origin != self._origin:
            return False
        cookie = request.cookies.get(self._cookie, "")
        return CSRF_TOKEN.fullmatch(cookie) is not None and hmac.compare_digest(
            cookie.encode(), csrf.encode()
        )

    def _form(
        self,
        request: Request,
        secret: str,
        pending: LoginRequest,
        *,
        error: str = "",
        status: int = 200,
    ) -> Response:
        # The cookie is Strict, so it does not come along when Claude sends the
        # browser here: each connection starts with a new token, and a form still
        # open in another tab goes stale. It does come after a wrong password,
        # and then the token stays the same.
        csrf = request.cookies.get(self._cookie, "")
        if CSRF_TOKEN.fullmatch(csrf) is None:
            csrf = secrets.token_urlsafe(CSRF_BYTES)
        if is_loopback(pending.redirect_uri):
            goes_to = (
                "Доступ получит программа на этом компьютере (localhost), из которой "
                "начато подключение, например Claude Code. Разрешайте, только если "
                "вы сами только что начали подключение."
            )
        else:
            # The address is the same for every user of claude.ai, so it cannot
            # tell the owner's account from that of whoever sent him the link.
            goes_to = (
                f"Доступ получит тот аккаунт {urlsplit(pending.redirect_uri).hostname}, "
                "из которого начато подключение, — даже если это чужой аккаунт. "
                "Разрешайте, только если вы сами только что начали подключение в "
                "своём Claude."
            )
        body = f"""<h1>Вход в Etch</h1>
<p>Подключается клиент, который назвал себя «{escape(pending.client_name)}».</p>
<p>{escape(goes_to)}</p>
<p>Он сможет читать план, привычки и данные о здоровье, ставить отметки и менять
план тренировки.</p>
<form method="post" action="{LOGIN_PATH}">
<input type="hidden" name="request" value="{escape(secret)}">
<input type="hidden" name="csrf" value="{csrf}">
<label for="password">Пароль владельца</label>
<input id="password" name="password" type="password"
 autocomplete="current-password" autofocus>
<p class="error" role="alert">{escape(error)}</p>
<button name="decision" value="allow">Разрешить</button>
<button name="decision" value="deny">Отказать</button>
</form>"""
        response = _page(body, status)
        response.set_cookie(
            self._cookie,
            csrf,
            max_age=LOGIN_TTL_S,
            path="/",
            secure=self._secure,
            httponly=True,
            samesite="strict",
        )
        return response


def _go(location: str | None) -> Response:
    if location is None:
        return message_page(GONE, 400)
    return RedirectResponse(location, 303, headers={"Cache-Control": "no-store"})


def message_page(
    text: str, status: int, headers: dict[str, str] | None = None
) -> HTMLResponse:
    page = _page(f"<h1>Вход в Etch</h1><p>{escape(text)}</p>", status)
    page.headers.update(headers or {})
    return page


def _page(body: str, status: int) -> HTMLResponse:
    nonce = secrets.token_urlsafe(NONCE_BYTES)
    # No `form-action`: Chrome applies it to the redirect after the form as well,
    # and the way back to Claude would be blocked.
    policy = (
        f"default-src 'none'; style-src 'nonce-{nonce}'; "
        "base-uri 'none'; frame-ancestors 'none'"
    )
    html = f"""<!doctype html>
<html lang="ru"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Вход в Etch</title><style nonce="{nonce}">{STYLE}</style></head>
<body><main>{body}</main></body></html>"""
    return HTMLResponse(
        html,
        status,
        headers={
            "Content-Security-Policy": policy,
            "X-Frame-Options": "DENY",
            "X-Content-Type-Options": "nosniff",
            "Cache-Control": "no-store",
            # Not `no-referrer`: with it the browser sends `Origin: null` with
            # the form, and the check above could not tell our page from another.
            "Referrer-Policy": "same-origin",
        },
    )
