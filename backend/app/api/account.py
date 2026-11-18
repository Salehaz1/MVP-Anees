"""Account deletion.

    GET  /account/deletion   what the confirmation screen shows: whether an App
                             Store subscription is still billing, and whether
                             deletion is locked by wrong passwords
    POST /account/delete     deletes the caller's account, after Supabase Auth
                             confirms their password

Both act on the account in the token and nothing else. See
`app.services.account_service` for the steps and what each failure means.
"""

from __future__ import annotations

from datetime import datetime

from fastapi import APIRouter, Depends, Request
from pydantic import Field, SecretStr

from app.core.security import CurrentUser, current_user
from app.models import AneesModel
from app.services.account_service import AccountDeletion, SupabaseAuthAdmin

router = APIRouter(prefix="/account", tags=["account"])


def _deletion(request: Request) -> AccountDeletion:
    state = request.app.state
    auth = getattr(state, "auth_admin", None) or SupabaseAuthAdmin(state.settings, state.http)
    return AccountDeletion(state.supabase, auth)


class DeletionPreviewResponse(AneesModel):
    #: An App Store subscription is active and set to renew: deleting the
    #: account does not stop Apple's billing.
    subscription_still_billing: bool
    plan: str | None = None
    #: plan_limits.display_name, e.g. أنيس بلس
    plan_name: str | None = None
    renews_at: datetime | None = None
    #: Too many wrong passwords: deletion is refused until then.
    locked_until: datetime | None = None


class DeleteAccountRequest(AneesModel):
    #: The account password, checked again by Supabase Auth. Never logged.
    password: SecretStr = Field(min_length=1, max_length=200)


class DeleteAccountResponse(AneesModel):
    status: str
    subscription_still_billing: bool


@router.get("/deletion", response_model=DeletionPreviewResponse, summary="Before deleting the account")
async def deletion_preview(
    request: Request, user: CurrentUser = Depends(current_user)
) -> DeletionPreviewResponse:
    preview = await _deletion(request).preview(user.id)
    return DeletionPreviewResponse(
        subscription_still_billing=preview.subscription_still_billing,
        plan=preview.plan,
        plan_name=preview.plan_name,
        renews_at=preview.renews_at,
        locked_until=preview.locked_until,
    )


@router.post("/delete", response_model=DeleteAccountResponse, summary="Delete the caller's account")
async def delete_account(
    request: Request,
    payload: DeleteAccountRequest,
    user: CurrentUser = Depends(current_user),
) -> DeleteAccountResponse:
    """Deletes the account in the token: the parent, every child and all
    their data, the subscription link, the credits and their history.

    Safe to retry: an account already deleted answers `deleted` again.
    Errors: 403 `wrong_password` (with `remaining_attempts`), 429
    `password_attempts_exceeded`, 503 `account_deletion_failed` (nothing was
    deleted) or `account_deletion_unknown` (retry). None is a 401.
    """
    result = await _deletion(request).delete(user.id, payload.password.get_secret_value())
    return DeleteAccountResponse(
        status=result.status, subscription_still_billing=result.subscription_still_billing
    )
