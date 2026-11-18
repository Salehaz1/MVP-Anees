"""Shared test fixtures.

The JWT fixtures generate a real EC keypair and sign real ES256 tokens, then
prime the JWKS cache with the public key. That exercises the actual verification
path — signature, expiry, audience, issuer — rather than stubbing out the thing
most worth testing.
"""

from __future__ import annotations

import time
import uuid
from typing import Any

import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import ec
from fastapi.testclient import TestClient

from app.core import security
from app.core.config import Settings
from app.main import create_app

TEST_SUPABASE_URL = "https://test-project.supabase.co"
TEST_KID = "test-key-1"


@pytest.fixture
def settings() -> Settings:
    return Settings(
        environment="development",
        supabase_url=TEST_SUPABASE_URL,
        supabase_anon_key="sb_publishable_test",
        supabase_service_role_key="sb_secret_test",
    )


@pytest.fixture
def signing_key() -> ec.EllipticCurvePrivateKey:
    """A throwaway P-256 key, matching the ES256 Supabase signs with."""
    return ec.generate_private_key(ec.SECP256R1())


@pytest.fixture(autouse=True)
def _service_role_key(monkeypatch: pytest.MonkeyPatch) -> None:
    """A service key for every `Settings()` a test builds.

    Points and time are recorded with the service role (migration 0010), so a
    service test that awards points needs a key. Without this the suite would
    pass on a machine whose backend/.env has one and fail on one that does not.
    A test that passes `supabase_service_role_key=` explicitly still wins.
    """
    monkeypatch.setenv("SUPABASE_SERVICE_ROLE_KEY", "sb_secret_test_env")


@pytest.fixture(autouse=True)
def _reset_jwks() -> Any:
    security.reset_jwks_cache()
    yield
    security.reset_jwks_cache()


@pytest.fixture
def primed_jwks(settings: Settings, signing_key: ec.EllipticCurvePrivateKey) -> None:
    """Loads the public half into the cache so no network call is made."""
    cache = security.get_jwks_cache(settings)
    cache.prime({TEST_KID: signing_key.public_key()})


@pytest.fixture
def make_token(settings: Settings, signing_key: ec.EllipticCurvePrivateKey):
    """Mints a signed token, with any claim overridable so tests can break one."""

    def _make(**overrides: Any) -> str:
        now = int(time.time())
        claims: dict[str, Any] = {
            "sub": str(uuid.uuid4()),
            "email": "parent@anees.app",
            "role": "authenticated",
            "aud": "authenticated",
            "iss": f"{settings.supabase_url}/auth/v1",
            "iat": now,
            "exp": now + 3600,
        }
        claims.update(overrides)
        for key in [k for k, v in claims.items() if v is None]:
            del claims[key]
        return jwt.encode(
            claims, signing_key, algorithm="ES256", headers={"kid": TEST_KID}
        )

    return _make


@pytest.fixture
def client(settings: Settings) -> TestClient:
    return TestClient(create_app(settings))


@pytest.fixture
def auth_headers(make_token) -> dict[str, str]:
    return {"Authorization": f"Bearer {make_token()}"}
