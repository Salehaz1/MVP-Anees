"""Identity endpoints.

Sign-in, sign-up, and password reset are **not** here. The iOS app talks to
Supabase Auth directly for those: GoTrue already implements them correctly,
including rate limiting, confirmation emails, and password hashing, and
proxying them through FastAPI would add a hop that reimplements those badly.

What FastAPI owns is everything *after* the token exists — verifying it, and
answering questions about the caller.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends

from app.core.security import CurrentUser, current_user
from app.models import AneesModel

router = APIRouter(prefix="/auth", tags=["auth"])


class MeResponse(AneesModel):
    id: str
    email: str | None
    role: str


@router.get("/me", response_model=MeResponse, summary="Who is calling")
async def me(user: CurrentUser = Depends(current_user)) -> MeResponse:
    """Echoes the verified identity.

    Used by the client to confirm a restored token is still valid before showing
    a signed-in UI, and by us to smoke-test that JWT verification works end to
    end against a real token.
    """
    return MeResponse(id=user.id, email=user.email, role=user.role)
