"""Health and readiness."""

from __future__ import annotations


def test_health_returns_the_contracted_shape(client):
    """The build spec fixes this response exactly. Deployment tooling and the
    iOS client both key off it, so the shape is a contract, not a detail."""
    response = client.get("/api/v1/health")

    assert response.status_code == 200
    assert response.json() == {"status": "ok", "service": "anees-api"}


def test_health_needs_no_authentication(client):
    """A liveness probe that requires a token cannot be used by an orchestrator."""
    assert client.get("/api/v1/health").status_code == 200


def test_health_does_not_touch_supabase(client, monkeypatch):
    """Liveness must not depend on anything external.

    If it did, a Supabase outage would make every container look dead and get
    restarted in a loop — turning a partial degradation into a total one.
    """
    def explode(*args, **kwargs):
        raise AssertionError("liveness must not make network calls")

    monkeypatch.setattr("httpx.AsyncClient.get", explode)
    assert client.get("/api/v1/health").status_code == 200


def test_ready_reports_missing_configuration_by_name():
    from app.core.config import Settings
    from fastapi.testclient import TestClient
    from app.main import create_app

    bare = Settings(supabase_anon_key="", supabase_service_role_key="")
    with TestClient(create_app(bare)) as bare_client:
        body = bare_client.get("/api/v1/ready").json()

    assert body["status"] == "degraded"
    assert "SUPABASE_ANON_KEY" in body["missing_configuration"]
    assert "SUPABASE_SERVICE_ROLE_KEY" in body["missing_configuration"]


def test_docs_are_exposed_outside_production(client):
    assert client.get("/docs").status_code == 200


def test_docs_are_hidden_in_production():
    """Interactive docs publish every route and schema. That is a development
    convenience and a production information disclosure."""
    from app.core.config import Settings
    from fastapi.testclient import TestClient
    from app.main import create_app

    prod = Settings(
        environment="production",
        supabase_anon_key="x",
        supabase_service_role_key="y",
        groq_api_key="z",
    )
    with TestClient(create_app(prod)) as prod_client:
        assert prod_client.get("/docs").status_code == 404
        assert prod_client.get("/openapi.json").status_code == 404
        # The API itself still works.
        assert prod_client.get("/api/v1/health").status_code == 200


def test_ready_sends_the_apikey_header_to_supabase(client, monkeypatch):
    """GoTrue answers 401 without it, which made a healthy project report as
    degraded. Regression guard for that bug.
    """
    seen: dict[str, object] = {}

    class FakeResponse:
        status_code = 200

    async def fake_get(self, url, **kwargs):
        seen["url"] = url
        seen["headers"] = kwargs.get("headers") or {}
        return FakeResponse()

    monkeypatch.setattr("httpx.AsyncClient.get", fake_get)
    body = client.get("/api/v1/ready").json()

    assert "apikey" in seen["headers"], "readiness probe omitted the apikey header"
    assert body["checks"]["supabase_auth"] == "ok"
