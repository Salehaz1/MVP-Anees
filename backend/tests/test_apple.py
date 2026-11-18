"""App Store verification, purchases, restores and Server Notifications.

Two halves:

1. Apple's own library, for real. Xcode StoreKit-testing data is not signed by
   Apple, so the tests can make some — and check it is accepted only by a
   local process and refused by a cloud one, which never builds an Xcode
   verifier. Production and sandbox data cannot be faked here (that is the
   point of them); their verifiers are only checked to be built correctly.

2. The sync logic, through the routes, with a verifier double that hands back
   already-"verified" data. Every notification type, idempotency, ordering,
   restores, and children paused on expiry.
"""

from __future__ import annotations

import time
import uuid
from datetime import datetime, timedelta, timezone

import jwt
import pytest
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.main import create_app
from app.services.apple_verifier import (
    AppleVerificationError,
    LibraryVerifier,
    VerifiedNotification,
    VerifiedRenewal,
    VerifiedTransaction,
    build_verifier,
)
from app.services.subscription_service import derive_state, mask_email
from tests.billing_fakes import BillingSupabase, FakeBilling

BUNDLE = "com.anees.app"
NOW = datetime.now(timezone.utc)


# ===========================================================================
# 1. The real library
# ===========================================================================


def xcode_jws(claims: dict) -> str:
    """Shaped like StoreKit testing's data: not signed by Apple."""
    return jwt.encode(claims, "xcode-local-key", algorithm="HS256")


def transaction_claims(**overrides) -> dict:
    ms = int(time.time() * 1000)
    claims = {
        "originalTransactionId": "2000000001", "transactionId": "2000000002",
        "bundleId": BUNDLE, "productId": "com.anees.plus.monthly",
        "type": "Auto-Renewable Subscription", "environment": "Xcode",
        "purchaseDate": ms, "originalPurchaseDate": ms, "expiresDate": ms + 30 * 86_400_000,
        "appAccountToken": str(uuid.uuid4()), "signedDate": ms, "offerType": 1,
    }
    claims.update(overrides)
    return claims


def settings_for(app_env: str, **extra) -> Settings:
    return Settings(app_env=app_env, apple_bundle_id=BUNDLE, **extra)


def test_xcode_data_is_accepted_by_a_local_process():
    verifier = build_verifier(settings_for("local"))
    assert verifier is not None and "Xcode" in verifier.environments
    tx = verifier.transaction(xcode_jws(transaction_claims()))
    assert tx.environment == "xcode", "stored as xcode, never as a real purchase"
    assert tx.product_id == "com.anees.plus.monthly"
    assert tx.is_trial and tx.expires_date > tx.purchase_date


def test_a_cloud_process_never_builds_an_xcode_verifier(tmp_path):
    (tmp_path / "AppleRootCA-G3.cer").write_bytes(b"not-a-real-certificate")
    assert build_verifier(settings_for("cloud")) is None, "no roots: nothing to verify with"

    verifier = build_verifier(settings_for(
        "cloud", apple_root_certificates_dir=str(tmp_path), apple_app_apple_id=123456789,
    ))
    assert verifier.environments == ["Production", "Sandbox"]

    with pytest.raises(AppleVerificationError) as error:
        verifier.transaction(xcode_jws(transaction_claims()))
    assert error.value.details["reason"] == "environment_not_accepted"


def test_unsigned_data_claiming_to_be_sandbox_is_refused(tmp_path):
    (tmp_path / "AppleRootCA-G3.cer").write_bytes(b"not-a-real-certificate")
    verifier = build_verifier(settings_for("cloud", apple_root_certificates_dir=str(tmp_path)))
    with pytest.raises(AppleVerificationError):
        verifier.transaction(xcode_jws(transaction_claims(environment="Sandbox")))


def test_another_apps_transaction_is_refused():
    verifier = build_verifier(settings_for("local"))
    with pytest.raises(AppleVerificationError) as error:
        verifier.transaction(xcode_jws(transaction_claims(bundleId="com.someone.else")))
    assert error.value.details["reason"] == "invalid_app_identifier"


def test_garbage_is_refused():
    verifier = build_verifier(settings_for("local"))
    with pytest.raises(AppleVerificationError):
        verifier.transaction("not.a.jws")


def test_a_notification_decodes_its_transaction_and_renewal():
    verifier = build_verifier(settings_for("local"))
    ms = int(time.time() * 1000)
    renewal = xcode_jws({
        "originalTransactionId": "2000000001", "autoRenewProductId": "com.anees.plus.monthly",
        "productId": "com.anees.family.monthly",
        "autoRenewStatus": 0, "isInBillingRetryPeriod": False, "environment": "Xcode", "signedDate": ms,
    })
    payload = xcode_jws({
        "notificationType": "DID_CHANGE_RENEWAL_PREF", "subtype": "DOWNGRADE",
        "notificationUUID": "uuid-1", "version": "2.0", "signedDate": ms,
        "data": {"bundleId": BUNDLE, "environment": "Xcode",
                 "signedTransactionInfo": xcode_jws(transaction_claims(productId="com.anees.family.monthly")),
                 "signedRenewalInfo": renewal},
    })
    note = verifier.notification(payload)
    assert (note.notification_type, note.subtype) == ("DID_CHANGE_RENEWAL_PREF", "DOWNGRADE")
    assert note.transaction.product_id == "com.anees.family.monthly"
    assert note.renewal.auto_renew_product_id == "com.anees.plus.monthly"
    assert note.renewal.auto_renew is False


# ===========================================================================
# 2. The sync logic
# ===========================================================================


def tx(**overrides) -> VerifiedTransaction:
    values = dict(
        original_transaction_id="orig-1", transaction_id="t-1",
        product_id="com.anees.plus.monthly", type="Auto-Renewable Subscription",
        environment="production", purchase_date=NOW - timedelta(days=1),
        original_purchase_date=NOW - timedelta(days=1), expires_date=NOW + timedelta(days=29),
        app_account_token=None, signed_date=NOW,
    )
    values.update(overrides)
    return VerifiedTransaction(**values)


def renewal(**overrides) -> VerifiedRenewal:
    values = dict(original_transaction_id="orig-1", auto_renew_product_id="com.anees.plus.monthly",
                  auto_renew=True, in_billing_retry=False, grace_period_expires=None, signed_date=NOW)
    values.update(overrides)
    return VerifiedRenewal(**values)


class FakeVerifier:
    """Hands back whatever the test registered under a string. Anything else
    did not verify."""

    def __init__(self) -> None:
        self.items: dict[str, object] = {}

    def add(self, item) -> str:
        key = f"signed-{uuid.uuid4().hex}-padding"
        self.items[key] = item
        return key

    def _get(self, signed, kind):
        item = self.items.get(signed)
        if not isinstance(item, kind):
            raise AppleVerificationError(details={"reason": "verification_failure"})
        return item

    def transaction(self, signed):
        return self._get(signed, VerifiedTransaction)

    def renewal(self, signed):
        return self._get(signed, VerifiedRenewal)

    def notification(self, signed):
        return self._get(signed, VerifiedNotification)


class Apple:
    def __init__(self, settings, auth_headers, make_token, billing: FakeBilling, *, parent_id: str):
        self.billing = billing
        self.verifier = FakeVerifier()
        self.app = create_app(settings)
        self.app.state.supabase = BillingSupabase(billing)
        self.app.state.ai = None
        self.app.state.apple_verifier = self.verifier
        self.app.state.apple_status_source = None
        self.client = TestClient(self.app)
        self.headers = {"Authorization": f"Bearer {make_token(sub=parent_id)}"}

    def verify(self, transaction, renewal_info=None):
        body = {"signed_transaction": self.verifier.add(transaction)}
        if renewal_info is not None:
            body["signed_renewal_info"] = self.verifier.add(renewal_info)
        return self.client.post("/api/v1/subscriptions/verify", json=body, headers=self.headers)

    def notify(self, notification_type, subtype=None, *, transaction=None, renewal_info=None,
               uuid_=None, signed=None):
        note = VerifiedNotification(
            notification_uuid=uuid_ or str(uuid.uuid4()), notification_type=notification_type,
            subtype=subtype, environment="production", signed_date=signed or datetime.now(timezone.utc),
            transaction=transaction, renewal=renewal_info,
        )
        return self.client.post("/api/v1/apple/notifications",
                                json={"signedPayload": self.verifier.add(note)})

    @property
    def last(self) -> dict:
        return self.billing.applied[-1]


PARENT = str(uuid.uuid4())
OTHER = str(uuid.uuid4())


@pytest.fixture
def apple(settings, auth_headers, make_token, primed_jwks):
    billing = FakeBilling(parent_id=None)
    billing.parents = {PARENT: "sara@anees.test", OTHER: "faisal@example.com"}
    return Apple(settings, auth_headers, make_token, billing, parent_id=PARENT)


# -- Purchases and restores --------------------------------------------------


def test_a_purchase_unlocks_plus_and_its_credits(apple):
    response = apple.verify(tx(app_account_token=PARENT))
    assert response.status_code == 200, response.text
    assert response.json()["plan"] == "plus"
    assert apple.last["target_parent"] == PARENT
    assert apple.last["p_status"] == "active" and apple.last["p_environment"] == "production"
    credits = apple.client.get("/api/v1/credits", headers=apple.headers).json()
    assert credits["balance"] == 400 and credits["usable"] is True


def test_a_trial_purchase_is_marked_as_trial(apple):
    apple.verify(tx(app_account_token=PARENT, offer_type=1))
    assert apple.last["p_is_trial"] is True
    assert apple.client.get("/api/v1/credits", headers=apple.headers).json()["balance"] == 80


def test_a_restore_onto_another_account_is_refused_with_a_masked_email(apple):
    apple.billing.subscriptions.append({
        "id": "s-other", "parent_id": OTHER, "original_transaction_id": "orig-1",
        "plan": "plus", "status": "active", "environment": "production", "is_trial": False,
        "last_signed_at": None,
    })
    response = apple.verify(tx(app_account_token=OTHER))
    assert response.status_code == 409
    body = response.json()
    assert body["code"] == "subscription_linked_to_other_account"
    assert body["details"]["account"] == "f***@e***.com"
    assert "faisal" not in body["message"] and "f***@e***.com" in body["message"]
    assert apple.billing.applied == [], "nothing was applied"


def test_an_unclaimed_restore_is_linked_to_the_caller(apple):
    """Bought on an account that no longer holds it (deleted, say): the
    restore links it here."""
    response = apple.verify(tx(app_account_token=OTHER))
    assert response.status_code == 200
    assert apple.last["target_parent"] == PARENT


def test_data_that_does_not_verify_is_refused(apple):
    response = apple.client.post("/api/v1/subscriptions/verify",
                                 json={"signed_transaction": "forged-transaction-jws"}, headers=apple.headers)
    assert response.status_code == 400 and response.json()["code"] == "invalid_signed_data"
    assert apple.billing.applied == []


def test_only_known_subscription_products_are_accepted(apple):
    assert apple.verify(tx(type="Consumable")).json()["code"] == "not_a_subscription"
    assert apple.verify(tx(product_id="com.anees.gems")).json()["code"] == "unknown_product"
    assert apple.billing.applied == []


def test_without_apple_configuration_the_endpoints_say_so(settings, auth_headers, primed_jwks):
    app = create_app(settings)
    app.state.apple_verifier = None
    app.state.ai = None
    app.state.supabase = BillingSupabase(FakeBilling(parent_id=None))
    client = TestClient(app)
    r = client.post("/api/v1/subscriptions/verify", json={"signed_transaction": "x" * 30}, headers=auth_headers)
    assert r.status_code == 503 and r.json()["code"] == "apple_not_configured"
    r = client.post("/api/v1/apple/notifications", json={"signedPayload": "x" * 30})
    assert r.status_code == 503


def test_an_older_transaction_does_not_undo_a_newer_state(apple):
    apple.verify(tx(app_account_token=PARENT, signed_date=NOW))
    applied = len(apple.billing.applied)
    apple.verify(tx(app_account_token=PARENT, signed_date=NOW - timedelta(days=3),
                    expires_date=NOW - timedelta(days=1)))
    assert len(apple.billing.applied) == applied, "the older transaction was skipped"


def test_a_renewal_for_another_subscription_is_refused(apple):
    response = apple.verify(tx(app_account_token=PARENT), renewal(original_transaction_id="orig-9"))
    assert response.status_code == 422 and response.json()["code"] == "renewal_mismatch"


# -- Notifications -----------------------------------------------------------


@pytest.fixture
def subscribed(apple):
    apple.verify(tx(app_account_token=PARENT, signed_date=NOW - timedelta(hours=1)))
    return apple


past = NOW - timedelta(hours=2)

CASES = [
    # type, subtype, transaction overrides, renewal overrides, expected status
    ("SUBSCRIBED", "INITIAL_BUY", {}, {}, "active"),
    ("SUBSCRIBED", "RESUBSCRIBE", {}, {}, "active"),
    ("DID_RENEW", None, {"transaction_id": "t-2", "purchase_date": NOW}, {}, "active"),
    ("DID_RENEW", "BILLING_RECOVERY", {"transaction_id": "t-2"}, {}, "active"),
    ("OFFER_REDEEMED", None, {}, {}, "active"),
    ("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", {}, {"auto_renew": False}, "active"),
    ("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_ENABLED", {}, {"auto_renew": True}, "active"),
    ("EXPIRED", "VOLUNTARY", {"expires_date": past}, {"auto_renew": False}, "expired"),
    ("EXPIRED", "BILLING_RETRY", {"expires_date": past}, {}, "expired"),
    ("DID_FAIL_TO_RENEW", "GRACE_PERIOD", {"expires_date": past},
     {"in_billing_retry": True, "grace_period_expires": NOW + timedelta(days=6)}, "grace_period"),
    ("DID_FAIL_TO_RENEW", None, {"expires_date": past}, {"in_billing_retry": True}, "billing_retry"),
    ("GRACE_PERIOD_EXPIRED", None, {"expires_date": past},
     {"in_billing_retry": True, "grace_period_expires": past}, "billing_retry"),
    ("REFUND", None, {"revocation_date": NOW}, {}, "revoked"),
    ("REVOKE", None, {"revocation_date": NOW}, {}, "revoked"),
]


@pytest.mark.parametrize("kind,subtype,tx_over,renewal_over,expected", CASES)
def test_every_notification_type(subscribed, kind, subtype, tx_over, renewal_over, expected):
    response = subscribed.notify(kind, subtype, transaction=tx(**tx_over), renewal_info=renewal(**renewal_over))
    assert response.status_code == 200 and response.json()["status"] == "applied", response.text
    assert subscribed.last["p_status"] == expected
    if expected == "grace_period":
        assert subscribed.last["p_grace_until"]
    if expected == "revoked":
        assert subscribed.last["p_revoked_at"]
    if subtype == "AUTO_RENEW_DISABLED":
        assert subscribed.last["p_auto_renew"] is False, "cancelling turns auto-renew off and nothing else"


def test_cancellation_never_ends_access_before_expiry():
    state = derive_state(tx(expires_date=NOW + timedelta(days=12)), renewal(auto_renew=False))
    assert state.status == "active" and state.auto_renew is False


def test_upgrade_applies_the_new_plan_and_ignores_the_replaced_transaction(subscribed):
    subscribed.notify("DID_CHANGE_RENEWAL_PREF", "UPGRADE",
                      transaction=tx(transaction_id="t-3", product_id="com.anees.family.monthly", purchase_date=NOW),
                      renewal_info=renewal(auto_renew_product_id="com.anees.family.monthly"))
    assert subscribed.last["p_product_id"] == "com.anees.family.monthly"
    count = len(subscribed.billing.applied)
    response = subscribed.notify("DID_RENEW", transaction=tx(is_upgraded=True))
    assert response.json()["status"] == "superseded" and len(subscribed.billing.applied) == count


def test_downgrade_waits_for_the_renewal(subscribed):
    subscribed.notify("DID_CHANGE_RENEWAL_PREF", "UPGRADE",
                      transaction=tx(product_id="com.anees.family.monthly"),
                      renewal_info=renewal(auto_renew_product_id="com.anees.family.monthly"))
    subscribed.notify("DID_CHANGE_RENEWAL_PREF", "DOWNGRADE",
                      transaction=tx(product_id="com.anees.family.monthly"),
                      renewal_info=renewal(auto_renew_product_id="com.anees.plus.monthly"))
    assert subscribed.last["p_product_id"] == "com.anees.family.monthly", "still Family until renewal"
    assert subscribed.last["p_auto_renew_product_id"] == "com.anees.plus.monthly"
    state = subscribed.client.get("/api/v1/subscription", headers=subscribed.headers).json()
    assert state["plan"] == "family" and state["renews_to_plan"] == "plus"


def test_expiry_pauses_the_newest_children(apple):
    for i, minutes in enumerate((40, 30, 20, 10)):
        apple.billing.add_child(f"k{i}", minutes_ago=minutes)
    apple.verify(tx(app_account_token=PARENT, product_id="com.anees.family.monthly",
                    signed_date=NOW - timedelta(hours=1)))
    assert sum(c["paused_at"] is None for c in apple.billing.children) == 4

    apple.notify("EXPIRED", "VOLUNTARY",
                 transaction=tx(product_id="com.anees.family.monthly", expires_date=past),
                 renewal_info=renewal(auto_renew=False))
    active = [c["id"] for c in apple.billing.ordered_children() if c["paused_at"] is None]
    assert active == ["k0"], "the oldest stays active until the parent chooses"


def test_a_notification_is_processed_once(subscribed):
    first = subscribed.notify("DID_RENEW", transaction=tx(transaction_id="t-5"), uuid_="n-1")
    count = len(subscribed.billing.applied)
    second = subscribed.notify("DID_RENEW", transaction=tx(transaction_id="t-5"), uuid_="n-1")
    assert first.json()["status"] == "applied"
    assert second.status_code == 200 and second.json()["status"] == "duplicate"
    assert len(subscribed.billing.applied) == count
    assert [e["notification_uuid"] for e in subscribed.billing.events] == ["n-1"]
    assert subscribed.billing.events[0]["outcome"] == "applied"


def test_a_late_notification_does_not_undo_a_newer_one(subscribed):
    subscribed.notify("REFUND", transaction=tx(revocation_date=NOW), signed=NOW + timedelta(minutes=5))
    count = len(subscribed.billing.applied)
    late = subscribed.notify("DID_RENEW", transaction=tx(transaction_id="t-old"), signed=NOW)
    assert late.json()["status"] == "stale"
    assert len(subscribed.billing.applied) == count
    assert subscribed.billing.subscriptions[0]["status"] == "revoked"


def test_apples_latest_status_wins_when_the_api_is_configured(subscribed):
    """With the App Store Server API key, the notification is confirmed
    against Apple's current state — here, already expired."""
    expired = tx(expires_date=past, signed_date=NOW + timedelta(minutes=1))

    class Latest:
        def latest(self, original_transaction_id, environment):
            return subscribed.verifier.add(expired), subscribed.verifier.add(renewal(auto_renew=False))

    subscribed.app.state.apple_status_source = Latest()
    subscribed.notify("DID_RENEW", transaction=tx(transaction_id="t-x"))
    assert subscribed.last["p_status"] == "expired"


def test_a_purchase_nobody_has_linked_yet_is_recorded_and_waits(apple):
    response = apple.notify("SUBSCRIBED", "INITIAL_BUY", transaction=tx(app_account_token=str(uuid.uuid4())))
    assert response.status_code == 200 and response.json()["status"] == "unlinked"
    assert apple.billing.applied == [] and apple.billing.events[0]["outcome"] == "unlinked"
    # The app then sends the same transaction and it is linked.
    assert apple.verify(tx(app_account_token=PARENT)).status_code == 200


def test_the_account_token_identifies_a_new_subscriber(apple):
    response = apple.notify("SUBSCRIBED", "INITIAL_BUY", transaction=tx(app_account_token=PARENT))
    assert response.json()["status"] == "applied" and apple.last["target_parent"] == PARENT


def test_a_notification_for_a_deleted_account_recreates_nothing(apple):
    deleted = str(uuid.uuid4())
    apple.billing.deleted_accounts.add(deleted)
    response = apple.notify("DID_RENEW", transaction=tx(app_account_token=deleted))
    assert response.status_code == 200 and response.json()["status"] == "account_deleted"
    assert apple.billing.applied == []
    assert apple.billing.events[0]["outcome"] == "account_deleted"
    assert apple.billing.events[0]["parent_id"] is None
    # The parent signs up again and restores: the subscription follows them.
    assert apple.verify(tx(app_account_token=deleted)).status_code == 200
    assert apple.last["target_parent"] == PARENT


def test_a_notification_that_does_not_verify_changes_nothing(apple):
    response = apple.client.post("/api/v1/apple/notifications", json={"signedPayload": "forged-notification-jws"})
    assert response.status_code == 400
    assert apple.billing.events == [] and apple.billing.applied == []


def test_test_notifications_are_acknowledged(apple):
    assert apple.notify("TEST").json()["status"] == "ignored"


# -- Helpers -------------------------------------------------------------------


@pytest.mark.parametrize("email,masked", [
    ("sara@anees.test", "s***@a***.test"),
    ("faisal.alharbi@gmail.com", "f***@g***.com"),
    ("x@localhost", "x***@l***"),
    ("", "***"),
    (None, "***"),
])
def test_mask_email(email, masked):
    assert mask_email(email) == masked
