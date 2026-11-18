"""JWT verification.

These are the highest-value tests in the backend: every route that touches child
data sits behind `current_user`, so a hole here is a hole everywhere.

Each test forges a token that is valid in every way except one, and asserts it
is rejected. A verification step that is never tested against a token
specifically crafted to break it is not known to work.
"""

from __future__ import annotations

import time
import uuid

import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import ec

from app.core import security
from app.core.errors import AuthenticationError
from app.core.security import verify_token

pytestmark = pytest.mark.asyncio

TEST_KID = "test-key-1"


# ---------------------------------------------------------------------------
# The happy path
# ---------------------------------------------------------------------------


async def test_valid_token_resolves_the_caller(settings, primed_jwks, make_token):
    subject = str(uuid.uuid4())
    token = make_token(sub=subject, email="huda@anees.app")

    user = await verify_token(token, settings)

    assert user.id == subject
    assert user.email == "huda@anees.app"
    assert user.role == "authenticated"
    assert user.is_authenticated


# ---------------------------------------------------------------------------
# Forgery
# ---------------------------------------------------------------------------


async def test_token_signed_by_a_different_key_is_rejected(settings, primed_jwks):
    """The core forgery case: correct claims, wrong signer.

    Anyone can read the claim structure out of a real token. Only the signature
    proves Supabase issued it.
    """
    attacker_key = ec.generate_private_key(ec.SECP256R1())
    now = int(time.time())
    forged = jwt.encode(
        {
            "sub": str(uuid.uuid4()),
            "aud": "authenticated",
            "iss": f"{settings.supabase_url}/auth/v1",
            "exp": now + 3600,
        },
        attacker_key,
        algorithm="ES256",
        headers={"kid": TEST_KID},
    )

    with pytest.raises(AuthenticationError):
        await verify_token(forged, settings)


async def test_unsigned_token_is_rejected(settings, primed_jwks):
    """The `alg: none` attack. A verifier that trusts the header's algorithm
    accepts a token with no signature at all."""
    now = int(time.time())
    unsigned = jwt.encode(
        {
            "sub": str(uuid.uuid4()),
            "aud": "authenticated",
            "iss": f"{settings.supabase_url}/auth/v1",
            "exp": now + 3600,
        },
        key="",
        algorithm="none",
        headers={"kid": TEST_KID},
    )

    with pytest.raises(AuthenticationError):
        await verify_token(unsigned, settings)


async def test_token_from_another_project_is_rejected(settings, primed_jwks, make_token):
    """Wrong issuer. Without this check, a token minted by any other Supabase
    project would authenticate here."""
    token = make_token(iss="https://someone-elses-project.supabase.co/auth/v1")

    with pytest.raises(AuthenticationError):
        await verify_token(token, settings)


async def test_token_for_a_different_audience_is_rejected(settings, primed_jwks, make_token):
    """Supabase mints tokens for several audiences. Only `authenticated` is a
    user session."""
    token = make_token(aud="some-other-service")

    with pytest.raises(AuthenticationError):
        await verify_token(token, settings)


# ---------------------------------------------------------------------------
# Malformed and expired
# ---------------------------------------------------------------------------


async def test_expired_token_is_rejected(settings, primed_jwks, make_token):
    now = int(time.time())
    token = make_token(exp=now - 10, iat=now - 3600)

    with pytest.raises(AuthenticationError):
        await verify_token(token, settings)


async def test_token_without_expiry_is_rejected(settings, primed_jwks, make_token):
    """A token with no `exp` never expires. Requiring the claim means a
    malformed token cannot become a permanent credential."""
    token = make_token(exp=None)

    with pytest.raises(AuthenticationError):
        await verify_token(token, settings)


async def test_token_without_subject_is_rejected(settings, primed_jwks, make_token):
    token = make_token(sub=None)

    with pytest.raises(AuthenticationError):
        await verify_token(token, settings)


@pytest.mark.parametrize(
    "token",
    ["", "garbage", "a.b.c", "Bearer something", "eyJhbGciOiJFUzI1NiJ9.bm90."],
)
async def test_malformed_tokens_are_rejected(settings, primed_jwks, token):
    with pytest.raises(AuthenticationError):
        await verify_token(token, settings)


async def test_token_without_a_kid_is_rejected(settings, primed_jwks, signing_key):
    """No `kid` means no way to know which key signed it, so there is nothing
    to verify against."""
    now = int(time.time())
    token = jwt.encode(
        {
            "sub": str(uuid.uuid4()),
            "aud": "authenticated",
            "iss": f"{settings.supabase_url}/auth/v1",
            "exp": now + 3600,
        },
        signing_key,
        algorithm="ES256",
    )

    with pytest.raises(AuthenticationError):
        await verify_token(token, settings)


# ---------------------------------------------------------------------------
# JWKS cache
# ---------------------------------------------------------------------------


async def test_unknown_kid_does_not_hammer_the_jwks_endpoint(settings, signing_key):
    """Rate limiting on refresh.

    An unknown `kid` normally means Supabase rotated keys, so one refetch is
    right. But without a floor between refetches, a stream of tokens carrying
    random `kid` values would turn this service into a traffic amplifier aimed
    at Supabase's auth endpoint.
    """
    cache = security.get_jwks_cache(settings)
    cache.prime({TEST_KID: signing_key.public_key()})

    refreshes = 0

    async def counting_refresh() -> None:
        nonlocal refreshes
        refreshes += 1

    cache.refresh = counting_refresh  # type: ignore[method-assign]

    for _ in range(25):
        with pytest.raises(AuthenticationError):
            await cache.key_for("kid-that-does-not-exist")

    assert refreshes == 0, (
        f"refetched {refreshes} times within the cooldown; "
        "unknown-kid floods would be forwarded to Supabase"
    )


async def test_concurrent_first_requests_wait_for_the_same_fetch(settings, signing_key):
    """The race that signed parents out after a server restart.

    With an empty cache, two requests arrive together. The first starts a
    fetch; the second must wait for that fetch, not see "just refreshed, still
    no key" and reject a valid token.
    """
    import asyncio

    cache = security.JWKSCache("https://example.invalid/jwks.json")
    fetches = 0
    started = asyncio.Event()
    release = asyncio.Event()

    async def slow_refresh() -> None:
        nonlocal fetches
        fetches += 1
        cache._last_fetch = time.monotonic()
        started.set()
        await release.wait()
        cache._keys = {TEST_KID: signing_key.public_key()}

    cache.refresh = slow_refresh  # type: ignore[method-assign]

    first = asyncio.create_task(cache.key_for(TEST_KID))
    await started.wait()
    second = asyncio.create_task(cache.key_for(TEST_KID))
    await asyncio.sleep(0)
    release.set()

    assert await first is not None
    assert await second is not None, "the second request was refused mid-fetch"
    assert fetches == 1, "both requests should share one fetch"
