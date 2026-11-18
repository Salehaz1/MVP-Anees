"""Authentication: verifying Supabase-issued JWTs.

Tokens are verified **locally** against the public keys Supabase publishes at
its JWKS endpoint. The alternative — calling ``GET /auth/v1/user`` on every
request — would add a network round-trip to Supabase to each API call and make
the whole service unavailable whenever their auth service is slow.

Supabase signs with ES256 (asymmetric), so the backend never needs a shared
secret to verify a token. The service-role key is for database access, not
authentication, and is never involved here.
"""

from __future__ import annotations

import asyncio
import logging
import time
from dataclasses import dataclass
from typing import Any

import httpx
import jwt
from fastapi import Depends, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from app.core.config import Settings, get_settings
from app.core.errors import AuthenticationError, UpstreamError

logger = logging.getLogger(__name__)

# Supabase stamps every user token with this audience.
EXPECTED_AUDIENCE = "authenticated"


@dataclass(frozen=True, slots=True)
class CurrentUser:
    """The authenticated parent, as proven by their token.

    ``id`` is the ``sub`` claim, which is also ``parents.id`` and
    ``auth.users.id`` — the same value throughout the system, so no lookup is
    needed to know who is calling.
    """

    id: str
    email: str | None
    role: str
    token: str

    @property
    def is_authenticated(self) -> bool:
        return bool(self.id)


class JWKSCache:
    """Caches Supabase's signing keys.

    Refetching JWKS on every request would be a round-trip per API call, so keys
    are cached. But caching forever breaks key rotation, so a token whose ``kid``
    is unknown triggers one refetch.

    That refetch is rate-limited. Without the limit, anyone could send a stream
    of tokens carrying random ``kid`` values and turn this service into a
    traffic amplifier pointed at Supabase's auth endpoint.

    Refetches are serialised. Without that, the first requests after a restart
    raced: the first started the fetch and marked it as "just done" before it
    had finished, and a second request arriving in that gap saw a fresh fetch
    with no key, and was refused as a forged token. The app signs out on a 401,
    so a parent was signed out by the server restarting. Now the second request
    waits for the fetch already in flight and uses its result.
    """

    def __init__(self, url: str, *, min_refresh_interval: float = 30.0) -> None:
        self._url = url
        self._min_refresh_interval = min_refresh_interval
        self._keys: dict[str, Any] = {}
        self._last_fetch: float = 0.0
        self._lock = asyncio.Lock()

    async def key_for(self, kid: str) -> Any:
        if kid in self._keys:
            return self._keys[kid]

        async with self._lock:
            # Another request may have fetched while this one waited.
            if kid in self._keys:
                return self._keys[kid]

            if time.monotonic() - self._last_fetch < self._min_refresh_interval:
                # Recently refreshed and the key still is not there, so it is
                # not a rotation — it is a token this project did not issue.
                raise AuthenticationError()

            await self.refresh()

        key = self._keys.get(kid)
        if key is None:
            raise AuthenticationError()
        return key

    async def refresh(self) -> None:
        self._last_fetch = time.monotonic()
        try:
            async with httpx.AsyncClient(timeout=10.0) as client:
                response = await client.get(self._url)
                response.raise_for_status()
                document = response.json()
        except (httpx.HTTPError, ValueError) as exc:
            logger.warning("JWKS fetch failed: %s", exc)
            raise UpstreamError() from exc

        keys: dict[str, Any] = {}
        for entry in document.get("keys", []):
            kid = entry.get("kid")
            if not kid:
                continue
            try:
                keys[kid] = jwt.PyJWK(entry).key
            except Exception as exc:  # noqa: BLE001 - one bad key must not void the set
                logger.warning("skipping unusable JWK %s: %s", kid, exc)

        if keys:
            self._keys = keys

    def prime(self, keys: dict[str, Any]) -> None:
        """Injects keys directly. Tests only."""
        self._keys = dict(keys)
        self._last_fetch = time.monotonic()


_jwks_cache: JWKSCache | None = None


def get_jwks_cache(settings: Settings | None = None) -> JWKSCache:
    global _jwks_cache
    if _jwks_cache is None:
        _jwks_cache = JWKSCache((settings or get_settings()).jwks_url)
    return _jwks_cache


def reset_jwks_cache() -> None:
    """Drops the cached keys. Tests only."""
    global _jwks_cache
    _jwks_cache = None


async def verify_token(token: str, settings: Settings | None = None) -> CurrentUser:
    """Verifies a Supabase access token and returns who it belongs to.

    Checks the signature, expiry, audience, and issuer. Skipping any one of
    those turns the check into decoration: an unverified signature accepts
    forged tokens, a missing audience check accepts tokens minted for a
    different Supabase service, and a missing issuer check accepts tokens from
    an entirely different project.
    """
    settings = settings or get_settings()

    try:
        header = jwt.get_unverified_header(token)
    except jwt.PyJWTError as exc:
        raise AuthenticationError() from exc

    kid = header.get("kid")
    if not kid:
        raise AuthenticationError()

    key = await get_jwks_cache(settings).key_for(kid)

    try:
        claims = jwt.decode(
            token,
            key=key,
            algorithms=["ES256"],
            audience=EXPECTED_AUDIENCE,
            issuer=f"{settings.supabase_url}/auth/v1",
            options={"require": ["exp", "sub", "aud"]},
        )
    except jwt.ExpiredSignatureError as exc:
        raise AuthenticationError("انتهت الجلسة. الرجاء تسجيل الدخول مرة أخرى") from exc
    except jwt.PyJWTError as exc:
        # Every other verification failure collapses to one error. Reporting
        # *why* a token failed tells an attacker how to iterate.
        logger.info("token rejected: %s", type(exc).__name__)
        raise AuthenticationError() from exc

    subject = claims.get("sub")
    if not subject:
        raise AuthenticationError()

    return CurrentUser(
        id=subject,
        email=claims.get("email"),
        role=claims.get("role", "authenticated"),
        token=token,
    )


# ---------------------------------------------------------------------------
# FastAPI dependencies
# ---------------------------------------------------------------------------

# auto_error=False so a missing header raises the app's own Arabic 401 rather
# than FastAPI's English default.
_bearer = HTTPBearer(auto_error=False)


async def current_user(
    request: Request,
    credentials: HTTPAuthorizationCredentials | None = Depends(_bearer),
) -> CurrentUser:
    """Requires a valid token. Use on every route that touches child data."""
    if credentials is None or not credentials.credentials:
        raise AuthenticationError()

    user = await verify_token(credentials.credentials, request.app.state.settings)
    return user


async def optional_user(
    request: Request,
    credentials: HTTPAuthorizationCredentials | None = Depends(_bearer),
) -> CurrentUser | None:
    """Resolves a user when a token is present, without requiring one."""
    if credentials is None or not credentials.credentials:
        return None
    try:
        return await verify_token(credentials.credentials, request.app.state.settings)
    except AneesAuthFailure:
        return None


# Alias kept narrow so `optional_user` cannot accidentally swallow upstream
# failures, which should still surface as 503.
AneesAuthFailure = AuthenticationError
