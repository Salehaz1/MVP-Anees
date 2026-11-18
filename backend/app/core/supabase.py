"""PostgREST access.

Two ways to reach the database, and the choice matters:

**As the user** (``as_user``) — forwards the caller's own JWT, so every Row
Level Security policy applies exactly as it does for the iOS app. This is the
default and should stay the default. A bug in an endpoint then leaks nothing,
because the database itself refuses to return another family's rows.

**As the service role** (``as_service``) — bypasses every policy. Needed for the
few operations that legitimately act outside a single user's scope: seeding,
scheduled aggregation, admin tooling. Every call site must be able to justify
itself, because at that point application code is the only thing standing
between one family's data and another's.
"""

from __future__ import annotations

import logging
from typing import Any, Literal

import httpx

from app.core.config import Settings
from app.core.errors import AuthorizationError, NotFoundError, UpstreamError

logger = logging.getLogger(__name__)

Method = Literal["GET", "POST", "PATCH", "DELETE"]


class SupabaseREST:
    """Thin PostgREST client."""

    def __init__(self, settings: Settings, client: httpx.AsyncClient) -> None:
        self._settings = settings
        self._client = client

    # -- Constructors --------------------------------------------------------

    def as_user(self, access_token: str) -> _Scoped:
        """Requests made as the signed-in parent. RLS applies."""
        return _Scoped(self, access_token, privileged=False)

    def as_service(self) -> _Scoped:
        """Requests that bypass RLS. Justify every use."""
        key = self._settings.supabase_service_role_key
        if not key:
            raise UpstreamError(
                "SUPABASE_SERVICE_ROLE_KEY is not configured",
                code="service_role_missing",
            )
        return _Scoped(self, key, privileged=True)

    # -- Transport -----------------------------------------------------------

    async def request(
        self,
        method: Method,
        table: str,
        *,
        token: str,
        params: dict[str, Any] | None = None,
        json: Any = None,
        prefer: str | None = None,
    ) -> Any:
        headers = {
            "apikey": self._settings.supabase_anon_key,
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
        }
        if prefer:
            headers["Prefer"] = prefer

        try:
            response = await self._client.request(
                method,
                f"{self._settings.rest_url}/{table}",
                headers=headers,
                params=params,
                json=json,
            )
        except httpx.HTTPError as exc:
            logger.warning("supabase transport error on %s %s: %s", method, table, exc)
            raise UpstreamError() from exc

        if response.status_code == 401:
            raise AuthorizationError()
        if response.status_code == 404:
            raise NotFoundError()
        if response.status_code >= 400:
            # PostgREST error bodies can name columns and constraints. Useful in
            # the log, never in the response — that is schema disclosure.
            logger.warning(
                "supabase error %s on %s %s: %s",
                response.status_code, method, table, response.text[:500],
            )
            raise UpstreamError()

        if response.status_code == 204 or not response.content:
            return None
        return response.json()


class _Scoped:
    """A `SupabaseREST` bound to one identity."""

    def __init__(self, rest: SupabaseREST, token: str, *, privileged: bool) -> None:
        self._rest = rest
        self._token = token
        self.privileged = privileged

    async def select(
        self,
        table: str,
        *,
        columns: str = "*",
        filters: dict[str, str] | None = None,
        order: str | None = None,
        limit: int | None = None,
    ) -> list[dict[str, Any]]:
        params: dict[str, Any] = {"select": columns}
        params.update(filters or {})
        if order:
            params["order"] = order
        if limit is not None:
            params["limit"] = limit

        rows = await self._rest.request("GET", table, token=self._token, params=params)
        return rows or []

    async def insert(self, table: str, payload: Any) -> list[dict[str, Any]]:
        rows = await self._rest.request(
            "POST", table, token=self._token, json=payload,
            prefer="return=representation",
        )
        return rows or []

    async def update(
        self, table: str, *, filters: dict[str, str], payload: dict[str, Any]
    ) -> list[dict[str, Any]]:
        rows = await self._rest.request(
            "PATCH", table, token=self._token, params=filters, json=payload,
            prefer="return=representation",
        )
        return rows or []

    async def delete(self, table: str, *, filters: dict[str, str]) -> None:
        await self._rest.request("DELETE", table, token=self._token, params=filters)

    async def rpc(self, function: str, payload: dict[str, Any] | None = None) -> Any:
        """Calls a database function. Returns what it returns, decoded."""
        return await self._rest.request(
            "POST", f"rpc/{function}", token=self._token, json=payload or {}
        )


async def assert_owns_child(scoped: _Scoped, child_id: str) -> dict[str, Any]:
    """Confirms the caller owns ``child_id`` and returns the row.

    Called at the top of every endpoint that takes a ``child_id`` from the
    request body. The client supplies that id, so it is untrusted input.

    When ``scoped`` is a user scope this is belt-and-braces — RLS would return
    no row anyway. The value is that it converts "silently empty result" into an
    explicit 403, so an ownership bug surfaces as an error instead of as a blank
    screen. When ``scoped`` is a service scope, it is the *only* check there is.
    """
    rows = await scoped.select(
        "children", columns="*", filters={"id": f"eq.{child_id}"}, limit=1
    )
    if not rows:
        raise AuthorizationError()
    return rows[0]
