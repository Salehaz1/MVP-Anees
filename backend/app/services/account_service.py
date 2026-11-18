"""Account deletion (App Store guideline 5.1.1(v)).

The order matters, and each step says what has happened if it fails:

    1. Is the account already gone?   a retry after a lost response → done
    2. Is deletion locked?             too many wrong passwords → 429, nothing deleted
    3. Is the password right?          Supabase Auth checks it → 403, nothing deleted
    4. Record the request               (account_deletions; whether Apple still bills)
    5. Delete the auth user             Supabase Auth's admin API, one transaction:
                                        parents, children, every activity table,
                                        subscriptions, credits, ledger, usage logs
    6. Purge Supabase Auth's traces    its audit log and PKCE state (best effort)
    7. Mark the deletion complete

Up to step 5 nothing is deleted, and every failure says so. Step 5 is all or
nothing in the database. If its answer is lost, the account is looked up again:
gone means done, present means nothing was deleted, and only when even that
cannot be answered does the caller hear "not sure — retrying is safe". After
step 5 the account is deleted whatever happens to steps 6 and 7, so their
failures are logged, never reported as a failed deletion.

The deleted user's id comes from the verified token only. Nothing in the
request body can name another account.
"""

from __future__ import annotations

import logging
import math
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any

import httpx

from app.core.arabic_numbers import ATTEMPT, MINUTE, counted
from app.core.config import Settings
from app.core.errors import AneesError, RateLimitError, UpstreamError, ValidationError
from app.core.supabase import SupabaseREST

logger = logging.getLogger(__name__)

#: Subscription states in which Apple still charges at the next renewal.
BILLING_STATUSES = {"active", "grace_period", "billing_retry"}


# ---------------------------------------------------------------------------
# Errors — none of them is a 401, which would sign the app out
# ---------------------------------------------------------------------------


class WrongPasswordError(AneesError):
    status_code = 403
    code = "wrong_password"
    message = "كلمة المرور غير صحيحة، ولم يُحذف شيء."

    def __init__(self, remaining: int) -> None:
        message = self.message
        if remaining > 0:
            message += f" بقيت لك {counted(remaining, ATTEMPT)}."
        super().__init__(message, details={"remaining_attempts": remaining})


class PasswordAttemptsExceededError(RateLimitError):
    code = "password_attempts_exceeded"

    def __init__(self, locked_until: datetime | None) -> None:
        minutes = 1
        if locked_until is not None:
            seconds = (locked_until - datetime.now(timezone.utc)).total_seconds()
            minutes = max(1, math.ceil(seconds / 60))
        super().__init__(
            "أُدخلت كلمة مرور غير صحيحة عدة مرات، ولم يُحذف شيء. "
            f"حاول مرة أخرى بعد {counted(minutes, MINUTE, genitive=True)}.",
            details={
                "retry_after_minutes": minutes,
                "locked_until": locked_until.isoformat() if locked_until else None,
            },
        )


class AuthBusyError(RateLimitError):
    """Supabase Auth throttled the password check."""

    code = "password_check_busy"
    message = "محاولات كثيرة الآن، ولم يُحذف شيء. انتظر قليلًا ثم حاول مرة أخرى."


class PasswordUnavailableError(ValidationError):
    """An account with no password (a future social sign-in)."""

    code = "password_unavailable"
    message = "لا يمكن تأكيد هذا الحساب بكلمة مرور. تواصل معنا لحذفه."


class AccountDeletionFailedError(UpstreamError):
    code = "account_deletion_failed"
    message = "تعذّر حذف الحساب الآن، ولم يُحذف شيء. حاول مرة أخرى بعد قليل."


class AccountDeletionUnknownError(UpstreamError):
    code = "account_deletion_unknown"
    message = "لم نتمكن من التأكد من اكتمال الحذف. أعد المحاولة، فإعادة المحاولة آمنة."


# ---------------------------------------------------------------------------
# Supabase Auth
# ---------------------------------------------------------------------------


class AuthUnavailable(Exception):
    """Supabase Auth did not answer, or answered with a server error."""


class SupabaseAuthAdmin:
    """The three Supabase Auth calls deletion needs.

    The admin endpoints take the service-role key, which exists only in the
    backend's environment. The password check is an ordinary sign-in with the
    publishable key; the session it creates is signed out at once.
    """

    def __init__(self, settings: Settings, client: httpx.AsyncClient) -> None:
        self._settings = settings
        self._client = client
        self._base = f"{settings.supabase_url}/auth/v1"

    def _admin_headers(self) -> dict[str, str]:
        key = self._settings.supabase_service_role_key
        if not key:
            raise UpstreamError("SUPABASE_SERVICE_ROLE_KEY is not configured", code="service_role_missing")
        return {"apikey": key, "Authorization": f"Bearer {key}"}

    async def _send(self, method: str, path: str, **kwargs: Any) -> httpx.Response:
        try:
            response = await self._client.request(method, f"{self._base}{path}", **kwargs)
        except httpx.HTTPError as exc:
            logger.warning("supabase auth transport error on %s %s: %s", method, path.split("?")[0], exc)
            raise AuthUnavailable() from exc
        if response.status_code >= 500:
            logger.warning("supabase auth %s on %s %s", response.status_code, method, path.split("?")[0])
            raise AuthUnavailable()
        return response

    async def get_user(self, user_id: str) -> dict[str, Any] | None:
        """The auth user, or None when there is none."""
        response = await self._send("GET", f"/admin/users/{user_id}", headers=self._admin_headers())
        if response.status_code == 404:
            return None
        if response.status_code >= 400:
            logger.warning("supabase auth get user: %s %s", response.status_code, response.text[:200])
            raise AuthUnavailable()
        return response.json()

    async def password_matches(self, email: str, password: str) -> bool:
        response = await self._send(
            "POST",
            "/token?grant_type=password",
            headers={"apikey": self._settings.supabase_anon_key},
            json={"email": email, "password": password},
        )
        if response.status_code == 429:
            raise AuthBusyError()
        if response.status_code in (400, 401, 403, 422):
            return False
        if response.status_code >= 300:
            raise AuthUnavailable()
        # The check signed in; that session is not needed. Best effort — the
        # deletion that follows removes every session of the user anyway.
        token = response.json().get("access_token")
        if token:
            try:
                await self._client.post(
                    f"{self._base}/logout?scope=local",
                    headers={"apikey": self._settings.supabase_anon_key, "Authorization": f"Bearer {token}"},
                )
            except httpx.HTTPError:
                logger.info("could not sign out the password-check session; deletion removes it")
        return True

    async def delete_user(self, user_id: str) -> bool:
        """Deletes the auth user (hard delete). False when it was already gone."""
        response = await self._send(
            "DELETE", f"/admin/users/{user_id}",
            headers=self._admin_headers(), json={"should_soft_delete": False},
        )
        if response.status_code == 404:
            return False
        if response.status_code >= 300:
            logger.warning("supabase auth delete user: %s %s", response.status_code, response.text[:200])
            raise AuthUnavailable()
        return True


# ---------------------------------------------------------------------------
# The deletion
# ---------------------------------------------------------------------------


@dataclass(slots=True)
class DeletionPreview:
    subscription_still_billing: bool
    plan: str | None
    plan_name: str | None
    renews_at: datetime | None
    locked_until: datetime | None


@dataclass(slots=True)
class DeletionResult:
    status: str                         # deleted
    subscription_still_billing: bool


def _parse_time(value: Any) -> datetime | None:
    if not value:
        return None
    if isinstance(value, datetime):
        return value
    return datetime.fromisoformat(str(value).replace("Z", "+00:00"))


class AccountDeletion:
    def __init__(self, rest: SupabaseREST, auth: SupabaseAuthAdmin) -> None:
        self.rest = rest
        self.auth = auth

    # -- What the screen shows before the parent confirms --------------------

    async def preview(self, user_id: str) -> DeletionPreview:
        service = self.rest.as_service()
        billing = await self._billing_subscription(user_id)
        lock = await service.rpc("deletion_password_lock", {"p_parent": user_id}) or {}
        plan_name = None
        if billing:
            names = await service.select(
                "plan_limits", columns="display_name", filters={"plan": f"eq.{billing.get('plan')}"}, limit=1
            )
            plan_name = names[0]["display_name"] if names else None
        return DeletionPreview(
            subscription_still_billing=billing is not None,
            plan=billing.get("plan") if billing else None,
            plan_name=plan_name,
            renews_at=_parse_time(billing.get("expires_at")) if billing else None,
            locked_until=_parse_time(lock.get("locked_until")),
        )

    async def _billing_subscription(self, user_id: str) -> dict[str, Any] | None:
        """The subscription Apple will charge again, if any.

        Every environment counts here: the warning is about Apple's billing,
        and a sandbox or Xcode subscription shows it the same way in testing.
        """
        rows = await self.rest.as_service().select(
            "subscriptions",
            columns="plan,status,auto_renew,expires_at,grace_until,environment",
            filters={"parent_id": f"eq.{user_id}"},
            order="expires_at.desc",
        )
        for row in rows:
            if row.get("status") in BILLING_STATUSES and row.get("auto_renew"):
                return row
        return None

    # -- The deletion ---------------------------------------------------------

    async def delete(self, user_id: str, password: str) -> DeletionResult:
        service = self.rest.as_service()

        # 1. Already gone: a retry whose first answer was lost.
        try:
            auth_user = await self.auth.get_user(user_id)
        except AuthUnavailable as exc:
            raise AccountDeletionFailedError() from exc
        if auth_user is None:
            had_billing = await self._finish(user_id, email=None)
            return DeletionResult("deleted", had_billing)

        # 2. Locked by wrong passwords.
        lock = await service.rpc("deletion_password_lock", {"p_parent": user_id}) or {}
        if lock.get("locked_until"):
            raise PasswordAttemptsExceededError(_parse_time(lock["locked_until"]))

        # 3. The password, checked by Supabase Auth.
        email = auth_user.get("email")
        if not email:
            raise PasswordUnavailableError()
        try:
            matches = await self.auth.password_matches(email, password)
        except AuthUnavailable as exc:
            raise AccountDeletionFailedError() from exc
        if not matches:
            failed = await service.rpc("deletion_password_failed", {"p_parent": user_id}) or {}
            if failed.get("locked_until"):
                raise PasswordAttemptsExceededError(_parse_time(failed["locked_until"]))
            raise WrongPasswordError(int(failed.get("remaining") or 0))
        await service.rpc("deletion_password_succeeded", {"p_parent": user_id})

        # 4. Record the request.
        try:
            billing = await self._billing_subscription(user_id) is not None
            await service.rpc(
                "record_account_deletion_request", {"p_parent": user_id, "p_had_billing": billing}
            )
        except UpstreamError as exc:
            raise AccountDeletionFailedError() from exc

        # 5. Delete. All or nothing in the database.
        try:
            await self.auth.delete_user(user_id)
        except AuthUnavailable:
            # The answer may have been lost after the delete went through.
            try:
                still_there = await self.auth.get_user(user_id) is not None
            except AuthUnavailable as exc:
                logger.error("account deletion for %s: outcome unknown", user_id)
                raise AccountDeletionUnknownError() from exc
            if still_there:
                raise AccountDeletionFailedError()

        # 6–7. The account is gone; nothing below can undo that.
        await self._finish(user_id, email=email)
        logger.info("account %s deleted", user_id)
        return DeletionResult("deleted", billing)

    async def _finish(self, user_id: str, *, email: str | None) -> bool:
        """Purges Supabase Auth's traces and marks the deletion complete.

        Returns whether a subscription was still billing when it was requested.
        Never raises: the account is already deleted.
        """
        service = self.rest.as_service()
        purged: bool | None = None
        try:
            result = await service.rpc("purge_auth_traces", {"p_user": user_id, "p_email": email})
            purged = bool(result and result.get("purged"))
            if not purged:
                logger.warning("auth traces of %s not fully purged: %s", user_id, result and result.get("errors"))
        except Exception:
            logger.warning("purging auth traces of %s failed", user_id, exc_info=True)
        try:
            done = await service.rpc(
                "complete_account_deletion", {"p_parent": user_id, "p_auth_traces_purged": purged}
            ) or {}
            if not done.get("completed"):
                logger.error("account %s: the parent row is still there after deletion", user_id)
            return bool(done.get("had_billing_subscription"))
        except Exception:
            logger.warning("marking the deletion of %s complete failed", user_id, exc_info=True)
            return False
