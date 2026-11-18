"""Keeping `subscriptions` in step with the App Store.

Two ways in, both carrying data signed by Apple and verified before use:

    POST /subscriptions/verify      the app, after a purchase or a restore,
                                    sends the transaction StoreKit gave it
    POST /apple/notifications       Apple's App Store Server Notifications V2

Both end in `apply_subscription_state` (migration 0009), the only writer of
`subscriptions`, which also grants credits and re-balances active children.

State comes from the verified transaction and renewal info, not from the
notification type, so every type is handled by the same rule:

    revoked        the transaction has a revocation date (refund, REVOKE)
    active         it has not expired — a cancellation only turns auto-renew
                   off, so access always runs to the verified expiry
    grace_period   expired, but inside Apple's billing grace period
    billing_retry  expired, Apple still retrying, no grace — no access
    expired        otherwise

Ordering: notifications can arrive late and out of order. An event signed
before the newest one already applied to the subscription is recorded and
skipped (`last_signed_at`). When the App Store Server API key is configured,
a notification is also confirmed against Apple's latest status, which makes
the order irrelevant.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any

from app.core.config import Settings
from app.core.errors import AneesError, ValidationError
from app.core.supabase import SupabaseREST
from app.services.apple_verifier import (
    AUTO_RENEWABLE,
    AppleVerifier,
    StatusSource,
    VerifiedNotification,
    VerifiedRenewal,
    VerifiedTransaction,
)
from app.services.entitlement_service import accepts_local_subscriptions

logger = logging.getLogger(__name__)


class SubscriptionLinkedElsewhereError(AneesError):
    """Restore on another Anees account: the subscription is already linked."""

    status_code = 409
    code = "subscription_linked_to_other_account"
    message = "هذا الاشتراك مرتبط بحساب آخر في أنيس"


def mask_email(email: str | None) -> str:
    """"sara@anees.test" → "s***@a***.test". Enough for a parent to recognise
    their other account, not enough to read someone else's address."""
    if not email or "@" not in email:
        return "***"
    local, _, domain = email.partition("@")
    name, dot, tld = domain.rpartition(".")
    if not dot:
        name, tld = domain, ""
    masked_domain = f"{name[:1]}***" + (f".{tld}" if tld else "")
    return f"{local[:1]}***@{masked_domain}"


@dataclass(frozen=True, slots=True)
class DerivedState:
    status: str
    grace_until: datetime | None
    auto_renew: bool
    auto_renew_product_id: str | None
    revoked_at: datetime | None


def derive_state(
    transaction: VerifiedTransaction,
    renewal: VerifiedRenewal | None,
    now: datetime | None = None,
) -> DerivedState:
    now = now or datetime.now(timezone.utc)
    auto_renew = renewal.auto_renew if renewal else True
    # A pending downgrade: the next renewal is a different product.
    next_product = renewal.auto_renew_product_id if renewal else None
    if next_product == transaction.product_id:
        next_product = None
    grace = renewal.grace_period_expires if renewal else None

    if transaction.revocation_date is not None:
        return DerivedState("revoked", None, False, None, transaction.revocation_date)
    if transaction.expires_date and transaction.expires_date > now:
        return DerivedState("active", None, auto_renew, next_product, None)
    if grace and grace > now:
        return DerivedState("grace_period", grace, auto_renew, next_product, None)
    if renewal and renewal.in_billing_retry:
        return DerivedState("billing_retry", None, auto_renew, next_product, None)
    return DerivedState("expired", None, auto_renew, next_product, None)


@dataclass(slots=True)
class Outcome:
    status: str                      # applied | stale | superseded | unlinked | account_deleted | unknown_product | ignored
    parent_id: str | None = None
    result: dict[str, Any] | None = None


class SubscriptionSync:
    def __init__(
        self,
        settings: Settings,
        supabase: SupabaseREST,
        verifier: AppleVerifier,
        status_source: StatusSource | None = None,
    ) -> None:
        self.settings = settings
        self.service = supabase.as_service()
        self.verifier = verifier
        self.status_source = status_source

    @property
    def accepts_local(self) -> bool:
        return accepts_local_subscriptions(self.settings)

    # -- Lookups -------------------------------------------------------------

    async def _existing(self, original_transaction_id: str) -> dict | None:
        rows = await self.service.select(
            "subscriptions",
            columns="id,parent_id,last_signed_at",
            filters={"original_transaction_id": f"eq.{original_transaction_id}"},
            limit=1,
        )
        return rows[0] if rows else None

    async def _parent_exists(self, parent_id: str) -> bool:
        rows = await self.service.select(
            "parents", columns="id", filters={"id": f"eq.{parent_id}"}, limit=1
        )
        return bool(rows)

    async def _account_deleted(self, parent_id: str) -> bool:
        try:
            return bool(await self.service.rpc("account_was_deleted", {"p_parent": parent_id}))
        except Exception:
            logger.warning("could not check whether account %s was deleted", parent_id, exc_info=True)
            return False

    async def masked_email(self, parent_id: str) -> str:
        rows = await self.service.select(
            "parents", columns="email", filters={"id": f"eq.{parent_id}"}, limit=1
        )
        return mask_email(rows[0]["email"] if rows else None)

    async def _linked_elsewhere(self, owner_id: str | None) -> SubscriptionLinkedElsewhereError:
        account = await self.masked_email(owner_id) if owner_id else "***"
        return SubscriptionLinkedElsewhereError(
            f"هذا الاشتراك مرتبط بحساب آخر في أنيس: {account}",
            details={"account": account},
        )

    async def _known_product(self, product_id: str) -> bool:
        rows = await self.service.select(
            "plan_products", columns="product_id", filters={"product_id": f"eq.{product_id}"}, limit=1
        )
        return bool(rows)

    # -- Applying ------------------------------------------------------------

    @staticmethod
    def _is_stale(existing: dict | None, signed: datetime | None) -> bool:
        if not existing or not existing.get("last_signed_at") or signed is None:
            return False
        last = datetime.fromisoformat(str(existing["last_signed_at"]).replace("Z", "+00:00"))
        return signed < last

    async def _apply(
        self,
        parent_id: str,
        transaction: VerifiedTransaction,
        renewal: VerifiedRenewal | None,
        signed: datetime | None,
    ) -> dict:
        state = derive_state(transaction, renewal)
        result = await self.service.rpc("apply_subscription_state", {
            "target_parent": parent_id,
            "p_original_transaction_id": transaction.original_transaction_id,
            "p_latest_transaction_id": transaction.transaction_id,
            "p_product_id": transaction.product_id,
            "p_status": state.status,
            "p_environment": transaction.environment,
            "p_original_purchase_at": transaction.original_purchase_date.isoformat(),
            "p_period_anchor_at": transaction.purchase_date.isoformat(),
            "p_expires_at": (transaction.expires_date or transaction.purchase_date).isoformat(),
            "p_grace_until": state.grace_until.isoformat() if state.grace_until else None,
            "p_is_trial": transaction.is_trial,
            "p_auto_renew": state.auto_renew,
            "p_auto_renew_product_id": state.auto_renew_product_id,
            "p_app_account_token": transaction.app_account_token,
            "p_revoked_at": state.revoked_at.isoformat() if state.revoked_at else None,
            "backend_accepts_local": self.accepts_local,
        })
        if result.get("status") == "applied" and signed is not None:
            await self.service.update(
                "subscriptions",
                filters={"original_transaction_id": f"eq.{transaction.original_transaction_id}"},
                payload={"last_signed_at": signed.isoformat()},
            )
        return result

    def _check_product(self, transaction: VerifiedTransaction) -> None:
        if transaction.type != AUTO_RENEWABLE:
            raise ValidationError("هذا المنتج ليس اشتراكًا", code="not_a_subscription")

    # -- From the app ----------------------------------------------------------

    async def verify_purchase(
        self, parent_id: str, signed_transaction: str, signed_renewal: str | None = None
    ) -> Outcome:
        """A purchase or a restore, sent by the app with the parent's token.

        appAccountToken is the parent id the app passed to Apple at purchase.
        When it matches the caller, the subscription is theirs. When it does
        not — a restore on a different Anees account — it is linked only if no
        account holds it yet; otherwise the caller is told which account does,
        with the address masked.
        """
        transaction = self.verifier.transaction(signed_transaction)
        renewal = self.verifier.renewal(signed_renewal) if signed_renewal else None
        if renewal and renewal.original_transaction_id != transaction.original_transaction_id:
            raise ValidationError("بيانات التجديد لا تخص هذا الاشتراك", code="renewal_mismatch")
        self._check_product(transaction)
        if not await self._known_product(transaction.product_id):
            raise ValidationError("هذا الاشتراك غير معروف", code="unknown_product")
        if transaction.is_upgraded:
            # Replaced by a higher plan in the same group; that transaction is
            # the one to send.
            return Outcome("superseded", parent_id)

        existing = await self._existing(transaction.original_transaction_id)
        if existing and existing["parent_id"] != parent_id:
            raise await self._linked_elsewhere(existing["parent_id"])
        if transaction.app_account_token and transaction.app_account_token.lower() != parent_id.lower():
            logger.info("restore onto a different account than the purchase (unclaimed): linking")

        signed = max(filter(None, [transaction.signed_date, renewal.signed_date if renewal else None]), default=None)
        if self._is_stale(existing, signed):
            return Outcome("stale", parent_id)

        result = await self._apply(parent_id, transaction, renewal, signed)
        if result.get("status") == "claimed_by_other":
            raise await self._linked_elsewhere(result.get("owner_parent_id"))
        return Outcome("applied", parent_id, result)

    # -- From Apple ------------------------------------------------------------

    async def handle_notification(self, signed_payload: str) -> Outcome:
        """One App Store Server Notification, processed at most once."""
        notification = self.verifier.notification(signed_payload)

        events = await self.service.select(
            "subscription_events",
            columns="id,processed_at,outcome",
            filters={"notification_uuid": f"eq.{notification.notification_uuid}"},
            limit=1,
        )
        if events and events[0].get("processed_at"):
            return Outcome("duplicate")
        if events:
            event_id = events[0]["id"]
        else:
            transaction = notification.transaction
            inserted = await self.service.insert("subscription_events", {
                "notification_uuid": notification.notification_uuid,
                "notification_type": notification.notification_type,
                "subtype": notification.subtype,
                "environment": notification.environment,
                "original_transaction_id": transaction.original_transaction_id if transaction else None,
                "signed_at": notification.signed_date.isoformat() if notification.signed_date else None,
                "metadata": {
                    "product_id": transaction.product_id if transaction else None,
                    "transaction_id": transaction.transaction_id if transaction else None,
                },
            })
            event_id = inserted[0]["id"]

        outcome = await self._process(notification)

        await self.service.update(
            "subscription_events",
            filters={"id": f"eq.{event_id}"},
            payload={
                "processed_at": datetime.now(timezone.utc).isoformat(),
                "outcome": outcome.status,
                "parent_id": outcome.parent_id,
            },
        )
        logger.info(
            "notification %s %s/%s → %s",
            notification.notification_uuid, notification.notification_type,
            notification.subtype, outcome.status,
        )
        return outcome

    async def _process(self, notification: VerifiedNotification) -> Outcome:
        transaction, renewal = notification.transaction, notification.renewal
        if transaction is None:
            # TEST, summaries, consumption requests: nothing to apply.
            return Outcome("ignored")
        if transaction.type != AUTO_RENEWABLE:
            return Outcome("ignored")

        signed = notification.signed_date

        # Apple's latest status, when the API key is configured: whatever
        # order notifications arrive in, the newest state wins.
        if self.status_source is not None:
            try:
                latest = self.status_source.latest(
                    transaction.original_transaction_id, transaction.environment
                )
            except Exception:
                logger.warning("App Store Server API unavailable; using the notification", exc_info=True)
                latest = None
            if latest is not None:
                transaction = self.verifier.transaction(latest[0])
                renewal = self.verifier.renewal(latest[1]) if latest[1] else renewal
                signed = max(filter(None, [signed, transaction.signed_date]), default=signed)

        if not await self._known_product(transaction.product_id):
            return Outcome("unknown_product")
        if transaction.is_upgraded:
            return Outcome("superseded")

        existing = await self._existing(transaction.original_transaction_id)
        if existing:
            parent_id = existing["parent_id"]
        elif transaction.app_account_token and await self._parent_exists(transaction.app_account_token):
            parent_id = transaction.app_account_token
        elif transaction.app_account_token and await self._account_deleted(transaction.app_account_token):
            # Bought by an account that has since been deleted. Nothing is
            # recreated; Apple gets its 200 and stops resending. If the parent
            # signs up again and restores, /subscriptions/verify links it.
            return Outcome("account_deleted")
        else:
            # A purchase not yet linked to any account. The app's
            # /subscriptions/verify will link it.
            return Outcome("unlinked")

        if self._is_stale(existing, signed):
            return Outcome("stale", parent_id)

        result = await self._apply(parent_id, transaction, renewal, signed)
        return Outcome(result.get("status", "applied"), parent_id, result)
