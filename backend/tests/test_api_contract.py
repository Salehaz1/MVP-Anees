"""Contract-level guarantees that hold across the whole API surface.

These iterate the live OpenAPI schema rather than a hand-written list, so a
route added in a later phase is covered the moment it exists. A test that
enumerates routes by hand silently stops protecting anything the day someone
adds one and forgets to update it.
"""

from __future__ import annotations

import pytest
from fastapi.testclient import TestClient

from app.main import create_app

# Only these may be reachable without a token: liveness and readiness are used
# by orchestrators that have no credentials.
PUBLIC_PATHS = {"/api/v1/health", "/api/v1/ready"}

# Reachable without a user token, but not public: Apple calls these, and they
# trust only Apple's signature on the body. Tested below to refuse anything
# unsigned.
SIGNATURE_PATHS = {"/api/v1/apple/notifications"}


def _operations(app) -> list[tuple[str, str]]:
    spec = app.openapi()
    return [
        (method.upper(), path)
        for path, methods in spec["paths"].items()
        for method in methods
    ]


def _call(client: TestClient, method: str, path: str, **kwargs):
    # Path parameters are irrelevant here — authentication is checked before
    # any handler runs, so any placeholder value reaches the same gate.
    concrete = path.replace("{child_id}", "x").replace("{story_id}", "x").replace("{letter}", "ب")
    return client.request(method, concrete, **kwargs)


def test_every_non_public_route_requires_authentication(settings):
    """The invariant that matters most.

    Every route touching child data must sit behind `current_user`. Forgetting
    the dependency on one endpoint exposes it completely, and that is exactly
    the kind of omission code review misses.
    """
    app = create_app(settings)
    unprotected: list[str] = []

    with TestClient(app) as client:
        for method, path in _operations(app):
            if path in PUBLIC_PATHS or path in SIGNATURE_PATHS:
                continue
            response = _call(client, method, path, json={})
            if response.status_code != 401:
                unprotected.append(f"{method} {path} → {response.status_code}")

    assert not unprotected, "routes reachable without a token: " + "; ".join(unprotected)


def test_public_routes_stay_public(settings):
    app = create_app(settings)
    with TestClient(app) as client:
        for path in PUBLIC_PATHS:
            assert client.get(path).status_code == 200, path


def test_unauthenticated_errors_are_arabic_and_shaped(settings):
    """Every error the client can see uses one shape and Arabic prose."""
    app = create_app(settings)
    with TestClient(app) as client:
        body = client.post("/api/v1/writing/check", json={}).json()

    assert body["code"] == "unauthenticated"
    assert any("؀" <= ch <= "ۿ" for ch in body["message"]), body["message"]


# Routes whose phase has not landed yet. Each must still answer 501 rather than
# 404 — the contract is real and published, the server has not caught up. Remove
# an entry when its phase ships; the test fails either way if the list is wrong.
# Empty: every contract published in Phase 6 now has an implementation. Kept
# rather than deleted so a route added in a later phase has somewhere to declare
# itself as deliberately pending.
PENDING_ROUTES: set[str] = set()


def test_all_six_learning_modules_are_implemented(settings, auth_headers, primed_jwks):
    """Nothing outside the known-pending set may answer 501.

    This replaces the earlier test that pointed at one specific pending route
    and had to be re-aimed after every phase. Driving it from a declared set
    catches both directions: a module that regresses to unimplemented, and a
    route left off the list after its phase shipped.
    """
    app = create_app(settings)
    unexpected: list[str] = []

    with TestClient(app) as client:
        for method, path in _operations(app):
            if path in PUBLIC_PATHS or path in PENDING_ROUTES:
                continue
            response = _call(client, method, path, headers=auth_headers, json={})
            if response.status_code == 501:
                unexpected.append(f"{method} {path}")

    assert not unexpected, "unexpectedly unimplemented: " + "; ".join(unexpected)


def test_pending_routes_answer_501_not_404(settings, auth_headers, primed_jwks):
    """A route whose phase has not landed says "not implemented", not "not
    found". 404 would tell a client its URL is wrong.

    Vacuous while PENDING_ROUTES is empty — every route is implemented — and
    that is the point: it stays here so the next deliberately-pending route is
    covered the moment it is declared.
    """
    app = create_app(settings)

    with TestClient(app) as client:
        for path in PENDING_ROUTES:
            response = _call(client, "GET", path, headers=auth_headers,
                             params={"child_id": "abc"})
            assert response.status_code == 501, f"{path} → {response.status_code}"


def test_authenticated_identity_is_echoed(settings, make_token, primed_jwks):
    """End-to-end proof that a real signed token flows through the dependency
    into a handler."""
    token = make_token(sub="parent-123", email="huda@anees.app")
    app = create_app(settings)

    with TestClient(app) as client:
        response = client.get(
            "/api/v1/auth/me", headers={"Authorization": f"Bearer {token}"}
        )

    assert response.status_code == 200
    assert response.json() == {
        "id": "parent-123",
        "email": "huda@anees.app",
        "role": "authenticated",
    }


def test_unknown_fields_are_rejected_not_ignored(settings, auth_headers, primed_jwks):
    """A silently dropped field is how a client ends up believing it sent
    something the server never saw."""
    app = create_app(settings)
    with TestClient(app) as client:
        response = client.post(
            "/api/v1/writing/check",
            headers=auth_headers,
            json={"child_id": "abc", "text": "نص", "unexpected": "value"},
        )

    assert response.status_code == 422
    assert response.json()["code"] == "invalid_input"


def test_validation_errors_do_not_leak_pydantic_internals(settings, auth_headers, primed_jwks):
    """FastAPI's default 422 body is a list of pydantic dicts — useful to a
    developer, meaningless to a parent, and it exposes internal field paths."""
    app = create_app(settings)
    with TestClient(app) as client:
        body = client.post(
            "/api/v1/writing/check", headers=auth_headers, json={"child_id": "abc"}
        ).json()

    assert set(body) <= {"code", "message", "details"}
    assert body["code"] == "invalid_input"
    assert any("؀" <= ch <= "ۿ" for ch in body["message"])


@pytest.mark.parametrize("path", ["/api/v1/pronunciation/letters", "/api/v1/stories/topics"])
def test_static_reference_data_is_available_immediately(
    settings, auth_headers, primed_jwks, path
):
    """These need no model and no database, so they answer even while the
    feature phases are outstanding — enough for the client to build its UI."""
    app = create_app(settings)
    with TestClient(app) as client:
        response = client.get(path, headers=auth_headers)

    assert response.status_code == 200
    assert len(response.json()) > 0


def test_letters_endpoint_covers_the_arabic_alphabet(settings, auth_headers, primed_jwks):
    app = create_app(settings)
    with TestClient(app) as client:
        letters = client.get("/api/v1/pronunciation/letters", headers=auth_headers).json()

    assert len(letters) == 28, "the reference dataset covers exactly 28 letters"
    assert all("؀" <= letter <= "ۿ" for letter in letters)


def test_story_topics_match_the_existing_generator(settings, auth_headers, primed_jwks):
    """These eight are what `StoryGenerator.topic_queries` supports. Offering a
    ninth in the API would produce a runtime failure downstream."""
    app = create_app(settings)
    with TestClient(app) as client:
        topics = client.get("/api/v1/stories/topics", headers=auth_headers).json()

    assert len(topics) == 8
    assert "الصدق" in topics
    assert "الصداقة" in topics


def test_signature_routes_refuse_unsigned_bodies(settings):
    """No token, so the signature is the only gate: an unsigned or forged body
    must never be processed — refused as invalid, or 503 when Apple is not
    configured, but never a 2xx."""
    app = create_app(settings)
    forged = "eyJhbGciOiJub25lIn0.eyJub3RpZmljYXRpb25UeXBlIjoiU1VCU0NSSUJFRCJ9.x"
    with TestClient(app) as client:
        for path in SIGNATURE_PATHS:
            for body in ({}, {"signedPayload": forged}):
                response = client.post(path, json=body)
                assert response.status_code in (400, 422, 503), (path, body, response.status_code)
