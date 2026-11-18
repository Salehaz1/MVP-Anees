"""Verifying App Store signed data with Apple's own library.

Every signed transaction, renewal info and notification is checked with
`appstoreserverlibrary.SignedDataVerifier`: the certificate chain up to Apple's
root certificates, the ES256 signature, the bundle id, the app's Apple ID
(production) and the environment. Only then is anything read from it.

Which environments a process accepts
------------------------------------
    Production   when APPLE_APP_APPLE_ID and the root certificates are set
    Sandbox      when the root certificates are set — App Review and TestFlight
                 buy in the sandbox against the production server
    Xcode        only when APP_ENV=local

The Xcode case matters. Data from StoreKit testing in Xcode is not signed by
Apple, and the library skips signature verification for that environment. A
cloud process therefore never builds an Xcode verifier at all: a payload that
claims to come from Xcode finds no verifier and is refused. Locally, it is
accepted and stored with environment = xcode, which the entitlement rules
ignore everywhere except a local backend (see entitlement_service.py).

The rest of the backend sees only the small dataclasses below, never the
library's models, so the tests can hand in a double (`AppleVerifier` is a
protocol) without signing anything.
"""

from __future__ import annotations

import logging
import pathlib
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any, Protocol

import jwt

from app.core.config import Settings
from app.core.errors import AneesError

logger = logging.getLogger(__name__)

AUTO_RENEWABLE = "Auto-Renewable Subscription"
INTRODUCTORY_OFFER = 1

# Apple's environment names → subscriptions.environment.
ENVIRONMENTS = {
    "Production": "production",
    "Sandbox": "sandbox",
    "Xcode": "xcode",
    "LocalTesting": "xcode",
}


class AppleVerificationError(AneesError):
    """The signed data did not verify. Nothing in it was used."""

    status_code = 400
    code = "invalid_signed_data"
    message = "تعذّر التحقق من عملية الشراء"


class AppleNotConfiguredError(AneesError):
    status_code = 503
    code = "apple_not_configured"
    message = "الاشتراكات غير متاحة حاليًا. حاول لاحقًا"


def _time(ms: int | None) -> datetime | None:
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc) if ms else None


@dataclass(frozen=True, slots=True)
class VerifiedTransaction:
    original_transaction_id: str
    transaction_id: str
    product_id: str
    type: str
    environment: str                  # production | sandbox | xcode
    purchase_date: datetime
    original_purchase_date: datetime
    expires_date: datetime | None
    app_account_token: str | None = None
    revocation_date: datetime | None = None
    offer_type: int | None = None
    is_upgraded: bool = False
    signed_date: datetime | None = None

    @property
    def is_trial(self) -> bool:
        return self.offer_type == INTRODUCTORY_OFFER


@dataclass(frozen=True, slots=True)
class VerifiedRenewal:
    original_transaction_id: str
    auto_renew_product_id: str | None
    auto_renew: bool
    in_billing_retry: bool
    grace_period_expires: datetime | None
    signed_date: datetime | None = None


@dataclass(frozen=True, slots=True)
class VerifiedNotification:
    notification_uuid: str
    notification_type: str
    subtype: str | None
    environment: str
    signed_date: datetime | None
    transaction: VerifiedTransaction | None
    renewal: VerifiedRenewal | None


class AppleVerifier(Protocol):
    def transaction(self, signed: str) -> VerifiedTransaction: ...
    def renewal(self, signed: str) -> VerifiedRenewal: ...
    def notification(self, signed: str) -> VerifiedNotification: ...


# ---------------------------------------------------------------------------
# The real thing
# ---------------------------------------------------------------------------


def _claimed_environment(signed: str, *path: str) -> str | None:
    """The environment a payload *says* it is from — used only to choose
    which verifier checks it, which then checks the claim too."""
    try:
        claims: Any = jwt.decode(signed, options={"verify_signature": False})
    except jwt.PyJWTError:
        return None
    for key in path:
        claims = claims.get(key) if isinstance(claims, dict) else None
    return claims if isinstance(claims, str) else None


class LibraryVerifier:
    """`SignedDataVerifier`, one per accepted environment."""

    def __init__(self, verifiers: dict[str, Any]) -> None:
        self._verifiers = verifiers

    @property
    def environments(self) -> list[str]:
        return sorted(self._verifiers)

    def _pick(self, environment: str | None) -> Any:
        verifier = self._verifiers.get(environment or "")
        if verifier is None:
            logger.warning("refused signed data from environment %r", environment)
            raise AppleVerificationError(details={"reason": "environment_not_accepted"})
        return verifier

    def _call(self, method: str, signed: str, environment: str | None) -> Any:
        from appstoreserverlibrary.signed_data_verifier import VerificationException

        try:
            return getattr(self._pick(environment), method)(signed)
        except VerificationException as exc:
            logger.warning("App Store data failed verification: %s", exc.status)
            raise AppleVerificationError(details={"reason": str(exc.status.name).lower()}) from None

    def transaction(self, signed: str) -> VerifiedTransaction:
        decoded = self._call(
            "verify_and_decode_signed_transaction", signed, _claimed_environment(signed, "environment")
        )
        return VerifiedTransaction(
            original_transaction_id=decoded.originalTransactionId,
            transaction_id=decoded.transactionId,
            product_id=decoded.productId,
            type=decoded.rawType or "",
            environment=ENVIRONMENTS[decoded.rawEnvironment],
            purchase_date=_time(decoded.purchaseDate),
            original_purchase_date=_time(decoded.originalPurchaseDate) or _time(decoded.purchaseDate),
            expires_date=_time(decoded.expiresDate),
            app_account_token=decoded.appAccountToken,
            revocation_date=_time(decoded.revocationDate),
            offer_type=decoded.rawOfferType,
            is_upgraded=bool(decoded.isUpgraded),
            signed_date=_time(decoded.signedDate),
        )

    def renewal(self, signed: str) -> VerifiedRenewal:
        decoded = self._call(
            "verify_and_decode_renewal_info", signed, _claimed_environment(signed, "environment")
        )
        return VerifiedRenewal(
            original_transaction_id=decoded.originalTransactionId,
            auto_renew_product_id=decoded.autoRenewProductId,
            auto_renew=decoded.rawAutoRenewStatus == 1,
            in_billing_retry=bool(decoded.isInBillingRetryPeriod),
            grace_period_expires=_time(decoded.gracePeriodExpiresDate),
            signed_date=_time(decoded.signedDate),
        )

    def notification(self, signed: str) -> VerifiedNotification:
        decoded = self._call(
            "verify_and_decode_notification", signed, _claimed_environment(signed, "data", "environment")
        )
        data = decoded.data
        transaction = self.transaction(data.signedTransactionInfo) if data and data.signedTransactionInfo else None
        renewal = self.renewal(data.signedRenewalInfo) if data and data.signedRenewalInfo else None
        environment = data.rawEnvironment if data else None
        return VerifiedNotification(
            notification_uuid=decoded.notificationUUID,
            notification_type=decoded.rawNotificationType or "",
            subtype=decoded.rawSubtype,
            environment=ENVIRONMENTS.get(environment or "", "production"),
            signed_date=_time(decoded.signedDate),
            transaction=transaction,
            renewal=renewal,
        )


def build_verifier(settings: Settings) -> LibraryVerifier | None:
    """The verifier this process may use, or None if Apple is not configured."""
    if not settings.apple_bundle_id:
        return None

    from appstoreserverlibrary.models.Environment import Environment
    from appstoreserverlibrary.signed_data_verifier import SignedDataVerifier

    roots: list[bytes] = []
    if settings.apple_root_certificates_dir:
        folder = pathlib.Path(settings.apple_root_certificates_dir)
        roots = [p.read_bytes() for p in sorted(folder.glob("*.cer"))]
        if not roots:
            logger.warning("no Apple root certificates in %s", folder)

    def make(environment: Environment, app_apple_id: int | None = None) -> SignedDataVerifier:
        return SignedDataVerifier(
            roots, settings.apple_enable_online_checks, environment,
            settings.apple_bundle_id, app_apple_id,
        )

    verifiers: dict[str, Any] = {}
    if roots:
        verifiers["Sandbox"] = make(Environment.SANDBOX)
        if settings.apple_app_apple_id:
            verifiers["Production"] = make(Environment.PRODUCTION, settings.apple_app_apple_id)
        else:
            logger.warning("APPLE_APP_APPLE_ID unset: production purchases cannot be verified")
    # Unsigned StoreKit-testing data: this machine only.
    if settings.app_env == "local":
        verifiers["Xcode"] = make(Environment.XCODE)
        verifiers["LocalTesting"] = make(Environment.LOCAL_TESTING)

    if not verifiers:
        logger.warning("Apple configured without root certificates: nothing can be verified")
        return None
    logger.info("App Store verification ready for: %s", ", ".join(sorted(verifiers)))
    return LibraryVerifier(verifiers)


# ---------------------------------------------------------------------------
# App Store Server API — Apple's latest status for a subscription
# ---------------------------------------------------------------------------


class StatusSource(Protocol):
    def latest(self, original_transaction_id: str, environment: str) -> tuple[str, str | None] | None:
        """(signedTransactionInfo, signedRenewalInfo) for the newest transaction, or None."""


class LibraryStatusSource:
    """`AppStoreServerAPIClient.get_all_subscription_statuses`. Its answer is
    signed data like any other and goes through the verifier."""

    def __init__(self, settings: Settings) -> None:
        self._settings = settings
        self._key = pathlib.Path(settings.apple_private_key_path).read_bytes()

    def latest(self, original_transaction_id: str, environment: str) -> tuple[str, str | None] | None:
        from appstoreserverlibrary.api_client import AppStoreServerAPIClient
        from appstoreserverlibrary.models.Environment import Environment

        api_environment = {"production": Environment.PRODUCTION, "sandbox": Environment.SANDBOX}.get(environment)
        if api_environment is None:
            return None
        client = AppStoreServerAPIClient(
            self._key, self._settings.apple_key_id, self._settings.apple_issuer_id,
            self._settings.apple_bundle_id, api_environment,
        )
        response = client.get_all_subscription_statuses(original_transaction_id)
        for group in response.data or []:
            for item in group.lastTransactions or []:
                if item.originalTransactionId == original_transaction_id:
                    return item.signedTransactionInfo, item.signedRenewalInfo
        return None


def build_status_source(settings: Settings) -> LibraryStatusSource | None:
    if not (settings.apple_issuer_id and settings.apple_key_id and settings.apple_private_key_path):
        return None
    try:
        return LibraryStatusSource(settings)
    except OSError:
        logger.exception("APPLE_PRIVATE_KEY_PATH could not be read")
        return None
