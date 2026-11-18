"""App Store purchases: the app's verification call, and Apple's notifications.

    POST /subscriptions/verify     parent token; body: the signed transaction
    POST /apple/notifications      no token; trusted only through Apple's
                                   signature (set this URL in App Store Connect)

Nothing from either request is used until `apple_verifier` has checked it
against Apple's root certificates.
"""

from __future__ import annotations

import logging

from fastapi import APIRouter, Depends, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field

from app.api.subscription import SubscriptionState, subscription_state
from app.models import AneesModel
from app.services.apple_verifier import AppleNotConfiguredError
from app.services.credit_service import FeatureGate, feature_gate
from app.services.subscription_service import SubscriptionSync

logger = logging.getLogger(__name__)

router = APIRouter(tags=["subscription"])


def _sync(request: Request) -> SubscriptionSync:
    verifier = getattr(request.app.state, "apple_verifier", None)
    if verifier is None:
        raise AppleNotConfiguredError()
    return SubscriptionSync(
        request.app.state.settings,
        request.app.state.supabase,
        verifier,
        getattr(request.app.state, "apple_status_source", None),
    )


class VerifyRequest(AneesModel):
    #: `Transaction.jwsRepresentation` from StoreKit 2.
    signed_transaction: str = Field(min_length=20, max_length=20_000)
    #: `Product.SubscriptionInfo.RenewalInfo` JWS, when the app has it: it
    #: carries auto-renew, a pending downgrade and the billing grace period.
    signed_renewal_info: str | None = Field(default=None, max_length=20_000)


@router.post(
    "/subscriptions/verify",
    response_model=SubscriptionState,
    summary="Verify a purchase or restore",
)
async def verify(
    request: Request,
    payload: VerifyRequest,
    gate: FeatureGate = Depends(feature_gate),
) -> SubscriptionState:
    """After a purchase, or for each transaction a restore returns.

    The app finishes the StoreKit transaction only after this answers 200, and
    unlocks nothing itself: the entitlement is the state returned here.
    A subscription linked to another Anees account is refused with 409
    `subscription_linked_to_other_account` and that account's masked email.
    """
    sync = _sync(request)
    await sync.verify_purchase(
        gate.context.user.id, payload.signed_transaction, payload.signed_renewal_info
    )
    return await subscription_state(gate.entitlements)


class NotificationBody(BaseModel):
    """Apple's body: exactly one field, in Apple's spelling."""

    model_config = ConfigDict(extra="ignore")
    signedPayload: str = Field(min_length=20, max_length=200_000)


@router.post("/apple/notifications", summary="App Store Server Notifications V2", include_in_schema=True)
async def notifications(request: Request, body: NotificationBody) -> JSONResponse:
    """Apple retries anything but a 2xx, so:

    200  processed, or a repeat of one already processed (by notificationUUID),
         or nothing to do (unlinked purchase, unknown product, TEST)
    400  the signature did not verify — retrying will not change that
    503  we could not process it now — Apple will retry
    """
    outcome = await _sync(request).handle_notification(body.signedPayload)
    return JSONResponse({"status": outcome.status})
