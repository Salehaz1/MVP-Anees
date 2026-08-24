"""Liveness and readiness."""

from __future__ import annotations

import httpx
from fastapi import APIRouter, Request

from app.models import HealthResponse, ReadinessResponse

router = APIRouter(tags=["health"])


@router.get("/health", response_model=HealthResponse, summary="Liveness")
async def health() -> HealthResponse:
    """Is the process up?

    Deliberately checks nothing external. An orchestrator uses this to decide
    whether to restart the container, and restarting will not fix Supabase being
    down — that belongs in `/ready`, which gates traffic instead.
    """
    return HealthResponse(status="ok", service="anees-api")


@router.get("/ready", response_model=ReadinessResponse, summary="Readiness")
async def ready(request: Request) -> ReadinessResponse:
    """Can the service actually serve requests?

    Reports missing configuration by name rather than failing at startup, so a
    misconfigured deployment says what is wrong instead of crash-looping.
    """
    settings = request.app.state.settings
    checks: dict[str, str] = {}

    try:
        async with httpx.AsyncClient(timeout=5.0) as client:
            # The apikey header is required even on the health route — without
            # it GoTrue answers 401 and a perfectly healthy project reports as
            # degraded.
            response = await client.get(
                f"{settings.supabase_url}/auth/v1/health",
                headers={"apikey": settings.supabase_anon_key},
            )
        checks["supabase_auth"] = "ok" if response.status_code == 200 else "degraded"
    except httpx.HTTPError:
        checks["supabase_auth"] = "unreachable"

    missing = settings.missing_secrets()
    checks["configuration"] = "ok" if not missing else "incomplete"

    # Reported but not counted against readiness: the other thirteen endpoints
    # work fine without it, so an unloaded model is a degraded feature rather
    # than an unready service.
    model = getattr(request.app.state, "pronunciation", None)
    if not settings.pronunciation_model_enabled:
        checks["pronunciation_model"] = "disabled"
    elif model is not None and model.is_ready:
        checks["pronunciation_model"] = "ok"
    else:
        checks["pronunciation_model"] = "unavailable"

    retriever = getattr(request.app.state, "retriever", None)
    checks["story_retrieval"] = (
        "ok" if retriever is not None and retriever.is_ready else "unavailable"
    )

    word_bank = getattr(request.app.state, "word_bank", None)
    checks["word_bank"] = (
        "ok" if word_bank is not None and word_bank.is_ready else "unavailable"
    )

    handwriting = getattr(request.app.state, "handwriting", None)
    if not settings.handwriting_model_enabled:
        checks["handwriting_model"] = "disabled"
    elif handwriting is not None and handwriting.is_ready:
        checks["handwriting_model"] = "ok"
    else:
        checks["handwriting_model"] = "unavailable"

    optional = {"pronunciation_model", "handwriting_model"}
    required = {k: v for k, v in checks.items() if k not in optional}
    overall = "ok" if all(v == "ok" for v in required.values()) else "degraded"

    return ReadinessResponse(
        status=overall,
        service=settings.service_name,
        environment=settings.environment,
        checks=checks,
        missing_configuration=missing,
    )
