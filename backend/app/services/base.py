"""Shared service scaffolding.

The layering, which the build spec fixes and Phase 7 fills in:

    endpoint  →  feature service  →  ai_service  →  provider

An endpoint never calls a provider. A feature service never calls one either —
it goes through `ai_service`, which is the single place holding the API key,
the timeout, the retry policy, and the safety checks. Scatter provider calls
across seven services and every one of those has to be re-implemented seven
times, and the seventh will be the one that forgets the safety pass.
"""

from __future__ import annotations

from dataclasses import dataclass

from app.core.config import Settings
from app.core.errors import UpstreamError
from app.core.security import CurrentUser
from app.core.supabase import SupabaseREST, _Scoped, assert_owns_child
from app.services.ai_service import AIService


@dataclass(slots=True)
class ServiceContext:
    """What every service call needs: who is asking, and how to reach data."""

    user: CurrentUser
    settings: Settings
    supabase: SupabaseREST
    ai: AIService

    @property
    def db(self) -> _Scoped:
        """Database access as the calling parent, so RLS applies."""
        return self.supabase.as_user(self.user.token)

    @property
    def service_token(self) -> str:
        """The service-role key, for the database functions only the backend
        may call.

        `touch_child_activity` (points, streak) and `add_child_time` are not
        executable by a parent's token since migration 0010 — otherwise anyone
        signed in could award their own child any number of points straight
        through PostgREST. Every caller must have confirmed ownership of the
        child with `owned_child` first: as the service role, the database
        trusts the call.
        """
        key = self.settings.supabase_service_role_key
        if not key:
            raise UpstreamError(
                "SUPABASE_SERVICE_ROLE_KEY is not configured",
                code="service_role_missing",
            )
        return key

    @property
    def actor_key(self) -> str:
        """Rate-limit key.

        Keyed on the parent account, not the child. A parent with three children
        should not get three times the AI budget, and the account is what the
        cost lands on.
        """
        return f"parent:{self.user.id}"

    async def owned_child(self, child_id: str) -> dict:
        """Resolves a client-supplied child id, or raises 403.

        Every service method that accepts a `child_id` starts here. The id comes
        from the request body, so it is untrusted no matter how the UI produced
        it.
        """
        return await assert_owns_child(self.db, child_id)


def service_context(request, user: CurrentUser) -> ServiceContext:
    """Builds a `ServiceContext` from the request.

    The Supabase client and the AI gateway are created once at startup and held
    on `app.state`; this binds them to the caller for a single request.
    """
    return ServiceContext(
        user=user,
        settings=request.app.state.settings,
        supabase=request.app.state.supabase,
        ai=request.app.state.ai,
    )
