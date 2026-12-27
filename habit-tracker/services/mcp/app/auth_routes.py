# [review:need-review] PHASE-03/326
# summary: the OAuth endpoints where this service is stricter than the SDK — metadata narrowed to what is really accepted, limits per address on registering and on asking to sign in, `iss` on every answer of /authorize, a token refused for a foreign resource
"""
The routes that stand in front of the SDK's own.

Each one lets the handler of the SDK do the protocol and adds what it lacks. The
first matching route wins, so the app puts these before the ones it got from the
SDK; `/revoke` needs nothing and stays as it is.

Registering and asking to sign in cost nothing and need no password, so both are
limited per address. Their common total equals the room the store keeps for
clients nobody has let in: whatever is admitted within the window fits there, so
a sign-in under way is refused at the start or not at all, never pushed out in
the middle. Clients the owner has let in before are counted apart, and a flood of
strangers does not touch them.
"""

from __future__ import annotations

import time
from collections.abc import Callable

from mcp.server.auth.handlers.authorize import AuthorizationHandler
from mcp.server.auth.handlers.metadata import MetadataHandler
from mcp.server.auth.handlers.register import RegistrationHandler
from mcp.server.auth.handlers.token import TokenHandler
from mcp.server.auth.middleware.client_auth import ClientAuthenticator
from mcp.server.auth.provider import construct_redirect_uri
from mcp.server.auth.routes import (
    AUTHORIZATION_PATH,
    REGISTRATION_PATH,
    TOKEN_PATH,
    build_metadata,
    cors_middleware,
)
from mcp.server.auth.settings import (
    AuthSettings,
    ClientRegistrationOptions,
    RevocationOptions,
)
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from app.config import Settings
from app.login import message_page
from app.oauth import LOGIN_PATH, PUBLIC_CLIENT, SCOPE, OwnerAuthProvider
from app.store import MAX_WAITING
from app.throttle import AttemptThrottle, client_source

METADATA_PATH = "/.well-known/oauth-authorization-server"
# Longer than a login request lives, see the module docstring.
WINDOW_S = 15 * 60
# claude.ai registers from addresses all its users share, so this is far above
# what one person connecting and failing a few times needs.
REQUESTS_PER_SOURCE = 20
RETRY_LATER = {"Retry-After": str(WINDOW_S)}
TOO_MANY = (
    "Слишком много попыток подключения. Подождите "
    f"{WINDOW_S // 60} минут и начните подключение снова."
)

REGISTRATION = ClientRegistrationOptions(
    enabled=True, valid_scopes=[SCOPE], default_scopes=[SCOPE]
)
REVOCATION = RevocationOptions(enabled=True)


def auth_routes(
    settings: Settings,
    auth: AuthSettings,
    provider: OwnerAuthProvider,
    clock: Callable[[], float] = time.time,
) -> list[Route]:
    def throttle() -> AttemptThrottle:
        return AttemptThrottle(
            per_source=REQUESTS_PER_SOURCE,
            total=MAX_WAITING,
            window_s=WINDOW_S,
            clock=clock,
        )

    return [
        _metadata_route(auth),
        _register_route(settings, provider, throttle()),
        _authorize_route(
            settings, provider, strangers=throttle(), known_clients=throttle()
        ),
        _token_route(provider),
    ]


def _metadata_route(auth: AuthSettings) -> Route:
    """The SDK's document, minus client secrets and plus the `iss` parameter."""
    metadata = build_metadata(auth.issuer_url, None, REGISTRATION, REVOCATION)
    metadata.token_endpoint_auth_methods_supported = [PUBLIC_CLIENT]
    metadata.revocation_endpoint_auth_methods_supported = [PUBLIC_CLIENT]
    metadata.authorization_response_iss_parameter_supported = True
    methods = ["GET", "OPTIONS"]
    return Route(
        METADATA_PATH,
        cors_middleware(MetadataHandler(metadata).handle, methods),
        methods=methods,
    )


def _register_route(
    settings: Settings, provider: OwnerAuthProvider, throttle: AttemptThrottle
) -> Route:
    handler = RegistrationHandler(provider, REGISTRATION)

    async def register(request: Request) -> Response:
        source = client_source(request, trust_proxy=settings.trust_proxy)
        if not throttle.admit(source):
            return JSONResponse({"error": "too_many_requests"}, 429, RETRY_LATER)
        return await handler.handle(request)

    methods = ["POST", "OPTIONS"]
    return Route(REGISTRATION_PATH, cors_middleware(register, methods), methods=methods)


def _authorize_route(
    settings: Settings,
    provider: OwnerAuthProvider,
    *,
    strangers: AttemptThrottle,
    known_clients: AttemptThrottle,
) -> Route:
    """Limited; and the error redirects get the `iss` the metadata promises."""
    handler = AuthorizationHandler(provider)
    login = f"{settings.public_url}{LOGIN_PATH}?"

    async def authorize(request: Request) -> Response:
        is_get = request.method == "GET"
        sent = request.query_params if is_get else await request.form()
        is_known = await provider.has_signed_in(str(sent.get("client_id", "")))
        throttle = known_clients if is_known else strangers
        if not throttle.admit(client_source(request, trust_proxy=settings.trust_proxy)):
            return message_page(TOO_MANY, 429, RETRY_LATER)
        response = await handler.handle(request)
        location = response.headers.get("location")
        if location is not None and not location.startswith(login):
            response.headers["location"] = construct_redirect_uri(
                location, iss=settings.public_url
            )
        return response

    return Route(AUTHORIZATION_PATH, authorize, methods=["GET", "POST"])


def _token_route(provider: OwnerAuthProvider) -> Route:
    """The SDK reads `resource` here and does not compare it with anything."""
    handler = TokenHandler(provider, ClientAuthenticator(provider))

    async def token(request: Request) -> Response:
        named = (await request.form()).getlist("resource")
        if not all(provider.is_own_resource(str(one)) for one in named if one):
            return JSONResponse(
                {"error": "invalid_target", "error_description": "unknown resource"},
                400,
                {"Cache-Control": "no-store"},
            )
        answer: Response = await handler.handle(request)
        return answer

    methods = ["POST", "OPTIONS"]
    return Route(TOKEN_PATH, cors_middleware(token, methods), methods=methods)
