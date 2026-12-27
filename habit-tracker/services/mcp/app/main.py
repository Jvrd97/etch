# [review:need-review] PHASE-03/326
# summary: the assembled app — the SDK's MCP endpoint and authorization server, its metadata narrowed to what is really accepted, `iss` on every answer of /authorize, the login page, and the Host and body-size limits around all of it
from __future__ import annotations

import time
from collections.abc import AsyncIterator, Callable
from contextlib import asynccontextmanager

import httpx2
from mcp.server.auth.handlers.authorize import AuthorizationHandler
from mcp.server.auth.handlers.metadata import MetadataHandler
from mcp.server.auth.provider import construct_redirect_uri
from mcp.server.auth.routes import (
    AUTHORIZATION_PATH,
    build_metadata,
    cors_middleware,
)
from mcp.server.auth.settings import (
    AuthSettings,
    ClientRegistrationOptions,
    RevocationOptions,
)
from mcp.server.mcpserver import MCPServer
from mcp.server.transport_security import (
    RequestBodyLimitMiddleware,
    TransportSecuritySettings,
)
from starlette.applications import Starlette
from starlette.middleware.trustedhost import TrustedHostMiddleware
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from app.backend import Backend
from app.config import MCP_PATH, Settings
from app.journal import FILE_NAME, Journal
from app.login import (
    ATTEMPTS_PER_SOURCE,
    ATTEMPTS_TOTAL,
    WINDOW_S,
    LoginPage,
)
from app.oauth import LOGIN_PATH, PUBLIC_CLIENT, SCOPE, OwnerAuthProvider
from app.store import Store
from app.throttle import AttemptThrottle
from app.tools import INSTRUCTIONS, register_tools

METADATA_PATH = "/.well-known/oauth-authorization-server"
HEALTH_PATH = "/healthz"
# The largest honest request is a workout of a dozen exercises.
MAX_BODY_BYTES = 256 * 1024


REGISTRATION = ClientRegistrationOptions(
    enabled=True, valid_scopes=[SCOPE], default_scopes=[SCOPE]
)
REVOCATION = RevocationOptions(enabled=True)


def _auth_settings(settings: Settings) -> AuthSettings:
    # From strings: a ready AnyHttpUrl gains a trailing slash, and clients compare
    # the issuer character by character.
    return AuthSettings.model_validate(
        {
            "issuer_url": settings.public_url,
            "resource_server_url": settings.resource_url,
            "validate_token_resource": True,
            "required_scopes": [SCOPE],
            "scopes_supported": [SCOPE],
            "client_registration_options": REGISTRATION,
            "revocation_options": REVOCATION,
        }
    )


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


def _authorize_route(settings: Settings, provider: OwnerAuthProvider) -> Route:
    """The SDK's handler; its error redirects lack the `iss` the metadata promises."""
    handler = AuthorizationHandler(provider)
    login = f"{settings.public_url}{LOGIN_PATH}?"

    async def authorize(request: Request) -> Response:
        response = await handler.handle(request)
        location = response.headers.get("location")
        if location is not None and not location.startswith(login):
            response.headers["location"] = construct_redirect_uri(
                location, iss=settings.public_url
            )
        return response

    return Route(AUTHORIZATION_PATH, authorize, methods=["GET", "POST"])


async def _healthz(_: Request) -> Response:
    return JSONResponse({"status": "ok"})


def create_app(
    settings: Settings,
    *,
    backend_transport: httpx2.AsyncBaseTransport | None = None,
    clock: Callable[[], float] = time.time,
) -> Starlette:
    store = Store(settings.db_path, clock)
    store.keep_grants_of(
        settings.owner_password_hash.get_secret_value(), settings.resource_url
    )
    provider = OwnerAuthProvider(
        store, issuer=settings.public_url, resource=settings.resource_url
    )
    throttle = AttemptThrottle(
        per_source=ATTEMPTS_PER_SOURCE,
        total=ATTEMPTS_TOTAL,
        window_s=WINDOW_S,
        clock=clock,
    )
    backend = Backend(settings.backend_url, settings.backend_api_key, backend_transport)
    auth = _auth_settings(settings)
    server = MCPServer(
        name="etch",
        title="Etch",
        instructions=INSTRUCTIONS,
        auth=auth,
        auth_server_provider=provider,
        # Logging is set up once in __main__, not by a library.
        log_level=None,
    )
    journal = Journal(settings.db_path.with_name(FILE_NAME), clock)
    register_tools(server, backend, store, journal)

    app = server.streamable_http_app(
        streamable_http_path=MCP_PATH,
        json_response=True,
        # No tool talks back during a call, so a restart has no sessions to lose.
        stateless_http=True,
        transport_security=TransportSecuritySettings(
            allowed_hosts=[settings.netloc], allowed_origins=[settings.public_url]
        ),
    )
    # The first matching route wins, so these two stand in for the SDK's own.
    app.router.routes[:0] = [
        _metadata_route(auth),
        _authorize_route(settings, provider),
        *LoginPage(settings, provider, throttle).routes(),
        Route(HEALTH_PATH, _healthz, methods=["GET"]),
    ]
    app.add_middleware(RequestBodyLimitMiddleware, max_body_size=MAX_BODY_BYTES)
    # Outermost: under a foreign name nothing answers, not even the metadata.
    app.add_middleware(TrustedHostMiddleware, allowed_hosts=[settings.hostname])

    sessions = app.router.lifespan_context

    @asynccontextmanager
    async def lifespan(running: Starlette) -> AsyncIterator[None]:
        try:
            async with sessions(running):
                yield
        finally:
            await backend.close()
            store.close()

    app.router.lifespan_context = lifespan
    return app
