# [review:need-review] PHASE-03/326
# summary: the authorization server the SDK drives — which redirect addresses exist at all, public clients only, codes and tokens bound to one resource, and the answer of the login page turned into a redirect with `iss`
"""
OAuth 2.1 for one owner.

The SDK parses the requests, checks PKCE and shapes the answers; this provider
decides what it is asked about. Three rules are stricter than the protocol:

- a redirect address is one of Claude's, whatever the client registers;
- every client is public. A client secret would have to be kept readable to be
  compared, and PKCE already ties a code to whoever asked for it;
- there is one scope and one resource, so a token either opens everything the
  tools expose or nothing.
"""

from __future__ import annotations

import re
import secrets

from anyio import to_thread
from mcp.server.auth.provider import (
    AccessToken,
    AuthorizationCode,
    AuthorizationParams,
    AuthorizeError,
    OAuthAuthorizationServerProvider,
    RefreshToken,
    RegistrationError,
    TokenError,
    construct_redirect_uri,
)
from mcp.shared.auth import (
    InvalidRedirectUriError,
    OAuthClientInformationFull,
    OAuthToken,
)
from pydantic import AnyUrl

from app.store import ACCESS_TTL_S, Client, LoginRequest, Store, TokenPair
from app.text import clean_text

SCOPE = "etch"
LOGIN_PATH = "/login"
PUBLIC_CLIENT = "none"
GRANT_TYPES = ("authorization_code", "refresh_token")

# https://claude.com/docs/connectors/building/authentication — the callback of
# the hosted apps, with the claude.com twin the same page asks to allow.
HOSTED_CALLBACKS = frozenset(
    {
        "https://claude.ai/api/mcp/auth_callback",
        "https://claude.com/api/mcp/auth_callback",
    }
)
# Claude Code listens on a free port it picks each time.
LOOPBACK_CALLBACK = re.compile(
    r"http://(?P<host>localhost|127\.0\.0\.1)(?::\d{1,5})?/callback"
)
MAX_REDIRECT_URIS = 10
MAX_CLIENT_NAME = 60
MAX_STATE = 2048
UNNAMED_CLIENT = "без имени"

# base64url of a sha256: the only thing an S256 challenge can be.
CODE_CHALLENGE = re.compile(r"[A-Za-z0-9_-]{43}")
SECRET_BYTES = 32
CODE_PREFIX = "etch_ac_"
ACCESS_PREFIX = "etch_at_"
REFRESH_PREFIX = "etch_rt_"


def _new_secret(prefix: str = "") -> str:
    return prefix + secrets.token_urlsafe(SECRET_BYTES)


def _new_pair() -> TokenPair:
    return TokenPair(_new_secret(ACCESS_PREFIX), _new_secret(REFRESH_PREFIX))


def is_loopback(uri: str) -> bool:
    return LOOPBACK_CALLBACK.fullmatch(uri) is not None


def _is_allowed(uri: str) -> bool:
    return uri in HOSTED_CALLBACKS or is_loopback(uri)


def _without_port(uri: str) -> str:
    """Loopback addresses compare without the port (RFC 8252, section 7.3)."""
    loopback = LOOPBACK_CALLBACK.fullmatch(uri)
    return uri if loopback is None else f"loopback:{loopback['host']}"


class EtchClient(OAuthClientInformationFull):
    """A registered client whose redirect address is checked on every use."""

    def validate_redirect_uri(self, redirect_uri: AnyUrl | None) -> AnyUrl:
        if redirect_uri is None:
            return super().validate_redirect_uri(None)
        asked = str(redirect_uri)
        registered = {_without_port(str(uri)) for uri in self.redirect_uris or ()}
        if not _is_allowed(asked) or _without_port(asked) not in registered:
            raise InvalidRedirectUriError("redirect_uri is not registered")
        return redirect_uri


class OwnerAuthProvider(
    OAuthAuthorizationServerProvider[AuthorizationCode, RefreshToken, AccessToken]
):
    def __init__(self, store: Store, *, issuer: str, resource: str) -> None:
        self._store = store
        self._issuer = issuer
        self._resource = resource

    def is_own_resource(self, resource: str) -> bool:
        return resource.rstrip("/") == self._resource

    async def has_signed_in(self, client_id: str) -> bool:
        """Whether the owner has ever let this client in with the password."""
        return await to_thread.run_sync(self._store.has_signed_in, client_id)

    async def get_client(self, client_id: str) -> OAuthClientInformationFull | None:
        client = await to_thread.run_sync(self._store.client, client_id)
        if client is None:
            return None
        return EtchClient(
            client_id=client.client_id,
            redirect_uris=[AnyUrl(uri) for uri in client.redirect_uris],
            token_endpoint_auth_method=PUBLIC_CLIENT,
            grant_types=list(GRANT_TYPES),
            scope=SCOPE,
        )

    async def register_client(self, client_info: OAuthClientInformationFull) -> None:
        uris = tuple(str(uri) for uri in client_info.redirect_uris or ())
        if not 0 < len(uris) <= MAX_REDIRECT_URIS or not all(map(_is_allowed, uris)):
            raise RegistrationError(
                "invalid_redirect_uri",
                "only the callbacks of claude.ai, claude.com and Claude Code",
            )
        # The SDK answers with this object, so the client learns what it became.
        client_info.token_endpoint_auth_method = PUBLIC_CLIENT
        client_info.client_secret = None
        client_info.client_secret_expires_at = None
        client_info.grant_types = list(GRANT_TYPES)
        client_info.scope = SCOPE
        # Cut first: whoever registers has shown nothing yet, not even a password,
        # and should not make the service work through a name of any length.
        sent = (client_info.client_name or "")[:MAX_CLIENT_NAME]
        name = clean_text(sent, limit=MAX_CLIENT_NAME)
        await to_thread.run_sync(
            self._store.add_client,
            Client(client_info.client_id, name or UNNAMED_CLIENT, uris),
        )

    async def authorize(
        self, client: OAuthClientInformationFull, params: AuthorizationParams
    ) -> str:
        if CODE_CHALLENGE.fullmatch(params.code_challenge) is None:
            raise AuthorizeError("invalid_request", "code_challenge must be S256")
        if not self.is_own_resource(params.resource or self._resource):
            raise AuthorizeError("invalid_target", "unknown resource")
        if len(params.state or "") > MAX_STATE:
            raise AuthorizeError("invalid_request", "state is too long")
        secret = _new_secret()
        await to_thread.run_sync(
            lambda: self._store.add_login_request(
                secret,
                client_id=client.client_id,
                redirect_uri=str(params.redirect_uri),
                redirect_uri_explicit=params.redirect_uri_provided_explicitly,
                code_challenge=params.code_challenge,
                state=params.state,
            )
        )
        return f"{self._issuer}{LOGIN_PATH}?request={secret}"

    async def pending(self, secret: str) -> LoginRequest | None:
        """The request behind a login page, while it waits for an answer."""
        return await to_thread.run_sync(self._store.login_request, secret)

    async def approve(self, secret: str) -> str | None:
        """The way back to the client with a code, or None if it is too late."""
        code = _new_secret(CODE_PREFIX)
        request = await to_thread.run_sync(self._store.take_login_request, secret, code)
        return None if request is None else self._answer(request, code=code)

    async def deny(self, secret: str) -> str | None:
        request = await to_thread.run_sync(self._store.take_login_request, secret)
        return None if request is None else self._answer(request, error="access_denied")

    def _answer(self, request: LoginRequest, **outcome: str) -> str:
        return construct_redirect_uri(
            request.redirect_uri, **outcome, state=request.state, iss=self._issuer
        )

    async def load_authorization_code(
        self, client: OAuthClientInformationFull, authorization_code: str
    ) -> AuthorizationCode | None:
        code = await to_thread.run_sync(self._store.code, authorization_code)
        if code is None or code.client_id != client.client_id:
            return None
        return AuthorizationCode(
            code=authorization_code,
            scopes=[SCOPE],
            expires_at=code.expires_at,
            client_id=code.client_id,
            code_challenge=code.code_challenge,
            redirect_uri=AnyUrl(code.redirect_uri),
            redirect_uri_provided_explicitly=code.redirect_uri_explicit,
            resource=self._resource,
        )

    async def exchange_authorization_code(
        self, client: OAuthClientInformationFull, authorization_code: AuthorizationCode
    ) -> OAuthToken:
        pair = _new_pair()
        if not await to_thread.run_sync(
            self._store.redeem_code, authorization_code.code, pair
        ):
            raise TokenError("invalid_grant", "the code has been used")
        return _token_answer(pair)

    async def load_refresh_token(
        self, client: OAuthClientInformationFull, refresh_token: str
    ) -> RefreshToken | None:
        token = await to_thread.run_sync(self._store.token, refresh_token, "refresh")
        if token is None or token.client_id != client.client_id:
            return None
        return RefreshToken(
            token=refresh_token,
            client_id=token.client_id,
            scopes=[SCOPE],
            expires_at=int(token.expires_at),
            resource=self._resource,
        )

    async def exchange_refresh_token(
        self,
        client: OAuthClientInformationFull,
        refresh_token: RefreshToken,
        scopes: list[str],
    ) -> OAuthToken:
        pair = _new_pair()
        if not await to_thread.run_sync(self._store.rotate, refresh_token.token, pair):
            raise TokenError("invalid_grant", "the refresh token has been used")
        return _token_answer(pair)

    async def load_access_token(self, token: str) -> AccessToken | None:
        found = await to_thread.run_sync(self._store.token, token, "access")
        if found is None:
            return None
        return AccessToken(
            token=token,
            client_id=found.client_id,
            scopes=[SCOPE],
            expires_at=int(found.expires_at),
            resource=self._resource,
        )

    async def revoke_token(self, token: AccessToken | RefreshToken) -> None:
        await to_thread.run_sync(self._store.revoke, token.token)


def _token_answer(pair: TokenPair) -> OAuthToken:
    return OAuthToken(
        access_token=pair.access,
        refresh_token=pair.refresh,
        expires_in=ACCESS_TTL_S,
        scope=SCOPE,
    )
