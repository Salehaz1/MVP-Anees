"""Account deletion: POST /account/delete and GET /account/deletion.

Supabase is faked at the HTTP level — Auth's admin and token endpoints and
PostgREST's RPCs — behind httpx's MockTransport, so the real `SupabaseREST`
and `SupabaseAuthAdmin` code runs, headers and all. The SQL functions
themselves (the throttle, the record, the purge, the cascade) are proven
against Postgres by scripts/sql-harness/04_account_deletion.sql; the fake
here follows the same rules.
"""

from __future__ import annotations

import json
import logging
import uuid
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone

import httpx
import pytest
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.core.supabase import SupabaseREST
from app.main import create_app
from app.services.account_service import (
    PasswordAttemptsExceededError,
    SupabaseAuthAdmin,
    WrongPasswordError,
)

SERVICE_KEY = "sb_secret_test"
ANON_KEY = "sb_publishable_test"
PASSWORD = "Correct-horse-42"

PARENT = str(uuid.uuid4())
OTHER = str(uuid.uuid4())


# ---------------------------------------------------------------------------
# A fake Supabase: Auth + PostgREST
# ---------------------------------------------------------------------------


@dataclass
class FakeSupabase:
    users: dict[str, dict] = field(default_factory=dict)          # id → {email, password}
    subscriptions: list[dict] = field(default_factory=list)
    throttle: dict[str, dict] = field(default_factory=dict)       # account_deletion_throttle
    deletions: dict[str, dict] = field(default_factory=dict)      # account_deletions
    audit: list[dict] = field(default_factory=list)               # auth.audit_log_entries
    calls: list[str] = field(default_factory=list)
    max_failures: int = 5
    lock_minutes: int = 15
    # Failure injection
    get_user_fails: bool = False
    delete_fails: str | None = None      # "error" | "lost_after_commit"
    token_status: int | None = None
    purge_fails: bool = False

    def add_user(self, user_id: str, email: str, password: str = PASSWORD) -> None:
        self.users[user_id] = {"email": email, "password": password}
        self.audit.append({"actor_id": user_id, "actor_username": email, "action": "login"})

    # -- Transport -----------------------------------------------------------

    def handler(self, request: httpx.Request) -> httpx.Response:
        path = request.url.path
        self.calls.append(f"{request.method} {path}")
        if path.startswith("/auth/v1/admin/"):
            assert request.headers["authorization"] == f"Bearer {SERVICE_KEY}", "admin call without the service key"
            assert request.headers["apikey"] == SERVICE_KEY
            user_id = path.rsplit("/", 1)[-1]
            if request.method == "GET":
                if self.get_user_fails:
                    raise httpx.ConnectError("auth down")
                user = self.users.get(user_id)
                if user is None:
                    return httpx.Response(404, json={"error_code": "user_not_found"})
                return httpx.Response(200, json={"id": user_id, "email": user["email"]})
            if request.method == "DELETE":
                assert json.loads(request.content) == {"should_soft_delete": False}
                if self.delete_fails == "error":
                    return httpx.Response(500, json={"msg": "database error"})
                if user_id not in self.users:
                    return httpx.Response(404, json={"error_code": "user_not_found"})
                email = self.users.pop(user_id)["email"]
                # The cascade: everything of the family goes with the user.
                self.subscriptions = [s for s in self.subscriptions if s["parent_id"] != user_id]
                self.throttle.pop(user_id, None)
                self.audit.append({"actor_id": "service_role", "action": "user_deleted",
                                   "traits": {"user_id": user_id, "user_email": email}})
                if self.delete_fails == "lost_after_commit":
                    self.delete_fails = None
                    raise httpx.ReadTimeout("answer lost")
                return httpx.Response(200, json={})
        if path == "/auth/v1/token":
            assert request.url.params["grant_type"] == "password"
            assert request.headers["apikey"] == ANON_KEY
            assert "authorization" not in request.headers
            if self.token_status:
                return httpx.Response(self.token_status, json={"error_code": "over_request_rate_limit"})
            body = json.loads(request.content)
            for user_id, user in self.users.items():
                if user["email"] == body["email"] and user["password"] == body["password"]:
                    self.audit.append({"actor_id": user_id, "actor_username": user["email"], "action": "login"})
                    return httpx.Response(200, json={"access_token": "check-session", "user": {"id": user_id}})
            return httpx.Response(400, json={"error_code": "invalid_credentials"})
        if path == "/auth/v1/logout":
            assert request.headers["authorization"] == "Bearer check-session"
            return httpx.Response(204)
        if path.startswith("/rest/v1/rpc/"):
            assert request.headers["authorization"] == f"Bearer {SERVICE_KEY}"
            name = path.rsplit("/", 1)[-1]
            payload = json.loads(request.content or b"{}")
            return getattr(self, f"_rpc_{name}")(payload)
        if path == "/rest/v1/plan_limits":
            plan = request.url.params["plan"].removeprefix("eq.")
            names = {"plus": "أنيس بلس", "family": "أنيس العائلة"}
            return httpx.Response(200, json=[{"display_name": names[plan]}] if plan in names else [])
        if path == "/rest/v1/subscriptions":
            assert request.headers["authorization"] == f"Bearer {SERVICE_KEY}"
            parent = request.url.params["parent_id"].removeprefix("eq.")
            return httpx.Response(200, json=[s for s in self.subscriptions if s["parent_id"] == parent])
        raise AssertionError(f"unexpected call {request.method} {path}")

    # -- The SQL functions of migration 0013, as the harness proves them -----

    def _now(self) -> datetime:
        return datetime.now(timezone.utc)

    def _rpc_deletion_password_lock(self, p):
        row = self.throttle.get(p["p_parent"])
        locked = row and row.get("locked_until") and row["locked_until"] > self._now()
        return httpx.Response(200, json={"locked_until": row["locked_until"].isoformat() if locked else None})

    def _rpc_deletion_password_failed(self, p):
        parent = p["p_parent"]
        if parent not in self.users:
            return httpx.Response(200, json={"failures": 0, "remaining": 0, "locked_until": None})
        row = self.throttle.setdefault(parent, {"failures": 0, "locked_until": None})
        if row["locked_until"] and row["locked_until"] > self._now():
            return httpx.Response(200, json={"failures": self.max_failures, "remaining": 0,
                                             "locked_until": row["locked_until"].isoformat()})
        row["failures"] += 1
        if row["failures"] >= self.max_failures:
            row["locked_until"] = self._now() + timedelta(minutes=self.lock_minutes)
        return httpx.Response(200, json={
            "failures": row["failures"], "remaining": max(self.max_failures - row["failures"], 0),
            "locked_until": row["locked_until"].isoformat() if row["locked_until"] else None})

    def _rpc_deletion_password_succeeded(self, p):
        self.throttle.pop(p["p_parent"], None)
        return httpx.Response(204)

    def _rpc_record_account_deletion_request(self, p):
        row = self.deletions.get(p["p_parent"])
        if row:
            row["attempts"] += 1
            row["had_billing"] = row["had_billing"] or p["p_had_billing"]
        else:
            row = self.deletions[p["p_parent"]] = {
                "attempts": 1, "had_billing": p["p_had_billing"], "completed": False, "purged": None}
        return httpx.Response(200, json={"attempts": row["attempts"], "completed": row["completed"]})

    def _rpc_purge_auth_traces(self, p):
        if self.purge_fails:
            return httpx.Response(500, json={"message": "permission denied for table audit_log_entries"})
        user, email = p["p_user"], p["p_email"]
        if user in self.users:
            return httpx.Response(400, json={"code": "55000"})
        before = len(self.audit)
        self.audit = [e for e in self.audit
                      if e.get("actor_id") != user
                      and e.get("traits", {}).get("user_id") != user
                      and (email is None or e.get("actor_username") != email)]
        return httpx.Response(200, json={"audit_log_entries": before - len(self.audit),
                                         "flow_state": 0, "purged": True, "errors": []})

    def _rpc_complete_account_deletion(self, p):
        parent = p["p_parent"]
        if parent in self.users:
            return httpx.Response(200, json={"completed": False, "had_billing_subscription": None})
        row = self.deletions.setdefault(parent, {"attempts": 1, "had_billing": False, "completed": False, "purged": None})
        row["completed"] = True
        if p["p_auth_traces_purged"] is not None:
            row["purged"] = p["p_auth_traces_purged"]
        return httpx.Response(200, json={"completed": True, "had_billing_subscription": row["had_billing"]})


# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------


class Harness:
    def __init__(self, settings: Settings, make_token, fake: FakeSupabase) -> None:
        self.fake = fake
        self.make_token = make_token
        http = httpx.AsyncClient(transport=httpx.MockTransport(fake.handler))
        self.app = create_app(settings)
        self.app.state.http = http
        self.app.state.supabase = SupabaseREST(settings, http)
        self.app.state.auth_admin = SupabaseAuthAdmin(settings, http)
        self.app.state.ai = None
        self.client = TestClient(self.app)
        self.headers = {"Authorization": f"Bearer {make_token(sub=PARENT, email='sara@anees.test')}"}

    def delete(self, password: str = PASSWORD, headers=None, **extra):
        return self.client.post("/api/v1/account/delete", json={"password": password, **extra},
                                headers=self.headers if headers is None else headers)

    def preview(self):
        return self.client.get("/api/v1/account/deletion", headers=self.headers)

    def calls(self, prefix: str) -> list[str]:
        return [c for c in self.fake.calls if c.startswith(prefix)]


@pytest.fixture
def account(settings, make_token, primed_jwks) -> Harness:
    fake = FakeSupabase()
    fake.add_user(PARENT, "sara@anees.test")
    fake.add_user(OTHER, "faisal@example.com")
    fake.subscriptions = [
        {"parent_id": PARENT, "plan": "plus", "status": "active", "auto_renew": True,
         "expires_at": "2026-12-18T12:00:00+00:00", "grace_until": None, "environment": "production"},
        {"parent_id": OTHER, "plan": "family", "status": "active", "auto_renew": True,
         "expires_at": "2026-12-20T12:00:00+00:00", "grace_until": None, "environment": "production"},
    ]
    return Harness(settings, make_token, fake)


# ---------------------------------------------------------------------------
# The deletion
# ---------------------------------------------------------------------------


def test_the_right_password_deletes_the_callers_account_and_nothing_else(account):
    response = account.delete()
    assert response.status_code == 200, response.text
    assert response.json() == {"status": "deleted", "subscription_still_billing": True}

    fake = account.fake
    assert PARENT not in fake.users
    assert [s["parent_id"] for s in fake.subscriptions] == [OTHER]
    assert OTHER in fake.users
    assert fake.deletions[PARENT] == {"attempts": 1, "had_billing": True, "completed": True, "purged": True}
    assert OTHER not in fake.deletions

    # The password is checked before anything is deleted, and the audit
    # entries naming the account go after it.
    order = [c.split(" ", 1)[1].removeprefix("/rest/v1/rpc/").removeprefix("/auth/v1/") for c in fake.calls]
    assert order.index("token") < order.index("record_account_deletion_request") < order.index(f"admin/users/{PARENT}", 1)
    assert order.index(f"admin/users/{PARENT}", 1) < order.index("purge_auth_traces")
    assert not [e for e in fake.audit if PARENT in json.dumps(e) or "sara@anees.test" in json.dumps(e)]
    assert [e for e in fake.audit if e.get("actor_id") == OTHER]
    # The password check's own session is signed out.
    assert account.calls("POST /auth/v1/logout")


def test_a_wrong_password_deletes_nothing(account):
    response = account.delete("wrong-password")
    assert response.status_code == 403
    body = response.json()
    assert body["code"] == "wrong_password"
    assert body["message"] == "كلمة المرور غير صحيحة، ولم يُحذف شيء. بقيت لك 4 محاولات."
    assert body["details"] == {"remaining_attempts": 4}
    assert PARENT in account.fake.users
    assert not account.calls("DELETE")
    assert PARENT not in account.fake.deletions


def test_five_wrong_passwords_lock_deletion_even_for_the_right_one(account):
    for remaining in (4, 3, 2, 1):
        assert account.delete("nope").json()["details"]["remaining_attempts"] == remaining
    locked = account.delete("nope")
    assert locked.status_code == 429
    assert locked.json()["code"] == "password_attempts_exceeded"
    assert locked.json()["message"] == (
        "أُدخلت كلمة مرور غير صحيحة عدة مرات، ولم يُحذف شيء. حاول مرة أخرى بعد 15 دقيقةً.")
    assert locked.json()["details"]["retry_after_minutes"] == 15

    tokens_before = len(account.calls("POST /auth/v1/token"))
    again = account.delete(PASSWORD)
    assert again.status_code == 429
    # Locked means the password is not even tried.
    assert len(account.calls("POST /auth/v1/token")) == tokens_before
    assert PARENT in account.fake.users and not account.calls("DELETE")
    assert account.preview().json()["locked_until"] is not None


def test_the_lock_is_per_account(account):
    for _ in range(5):
        account.delete("nope")
    other = {"Authorization": f"Bearer {account.make_token(sub=OTHER)}"}
    response = account.delete(headers=other, password="nope")
    assert response.json()["details"]["remaining_attempts"] == 4


def test_the_right_password_clears_the_count(account):
    for _ in range(3):
        account.delete("nope")
    account.fake.delete_fails = "error"
    assert account.delete().status_code == 503
    account.fake.delete_fails = None
    assert account.delete("nope").json()["details"]["remaining_attempts"] == 4


def test_a_retry_after_a_lost_answer_is_deleted_again(account):
    assert account.delete().status_code == 200
    tokens = len(account.calls("POST /auth/v1/token"))
    retry = account.delete("whatever was typed")
    assert retry.status_code == 200
    assert retry.json() == {"status": "deleted", "subscription_still_billing": True}
    assert len(account.calls("POST /auth/v1/token")) == tokens
    assert OTHER in account.fake.users


def test_when_supabase_auth_fails_to_delete_nothing_is_deleted_and_the_parent_is_told(account):
    account.fake.delete_fails = "error"
    response = account.delete()
    assert response.status_code == 503
    assert response.json()["code"] == "account_deletion_failed"
    assert "لم يُحذف شيء" in response.json()["message"]
    assert PARENT in account.fake.users
    assert account.fake.deletions[PARENT]["completed"] is False
    # And a retry then succeeds.
    account.fake.delete_fails = None
    assert account.delete().status_code == 200
    assert account.fake.deletions[PARENT]["attempts"] == 2


def test_a_lost_answer_from_the_delete_is_resolved_by_looking_again(account):
    account.fake.delete_fails = "lost_after_commit"
    response = account.delete()
    assert response.status_code == 200 and response.json()["status"] == "deleted"
    assert account.fake.deletions[PARENT]["completed"] is True


def test_when_nothing_can_be_confirmed_the_parent_hears_that_retrying_is_safe(account):
    account.fake.delete_fails = "lost_after_commit"

    original = account.fake.handler

    # The delete goes through, its answer is lost, and Auth cannot be
    # reached to look again.
    def failing_get(request):
        if request.method == "GET" and "/admin/users/" in request.url.path and PARENT not in account.fake.users:
            raise httpx.ConnectError("auth down")
        return original(request)

    account.app.state.auth_admin._client = httpx.AsyncClient(transport=httpx.MockTransport(failing_get))
    response = account.delete()
    assert response.status_code == 503
    assert response.json()["code"] == "account_deletion_unknown"
    assert "إعادة المحاولة آمنة" in response.json()["message"]


def test_when_supabase_auth_is_unreachable_nothing_is_deleted(account):
    account.fake.get_user_fails = True
    response = account.delete()
    assert response.status_code == 503 and response.json()["code"] == "account_deletion_failed"
    assert PARENT in account.fake.users


def test_supabase_auth_throttling_is_not_counted_as_a_wrong_password(account):
    account.fake.token_status = 429
    response = account.delete()
    assert response.status_code == 429 and response.json()["code"] == "password_check_busy"
    assert PARENT not in account.fake.throttle
    assert PARENT in account.fake.users


def test_a_failed_purge_still_reports_the_deletion(account):
    account.fake.purge_fails = True
    response = account.delete()
    assert response.status_code == 200
    assert PARENT not in account.fake.users
    assert account.fake.deletions[PARENT]["completed"] is True
    assert account.fake.deletions[PARENT]["purged"] is None


def test_the_body_cannot_name_another_account(account):
    response = account.delete(parent_id=OTHER)
    assert response.status_code == 422
    assert OTHER in account.fake.users and PARENT in account.fake.users


def test_without_a_token_nothing_is_deleted(account):
    assert account.delete(headers={}).status_code == 401
    assert account.client.get("/api/v1/account/deletion").status_code == 401
    assert not account.calls("DELETE")


def test_without_the_service_key_nothing_is_deleted(make_token, primed_jwks):
    settings = Settings(environment="development", supabase_url="https://test-project.supabase.co",
                        supabase_anon_key=ANON_KEY, supabase_service_role_key="")
    fake = FakeSupabase()
    fake.add_user(PARENT, "sara@anees.test")
    harness = Harness(settings, make_token, fake)
    response = harness.delete()
    assert response.status_code == 503
    assert PARENT in fake.users and not fake.calls


def test_the_password_never_reaches_the_logs_or_an_error(account, caplog):
    caplog.set_level(logging.DEBUG)
    account.delete("my-secret-wrong-1")
    account.fake.delete_fails = "error"
    failed = account.delete(PASSWORD)
    assert "my-secret-wrong-1" not in caplog.text and PASSWORD not in caplog.text
    assert PASSWORD not in failed.text
    empty = account.delete("")
    assert empty.status_code == 422


# ---------------------------------------------------------------------------
# Before deleting
# ---------------------------------------------------------------------------


def test_the_preview_reports_a_subscription_apple_still_bills(account):
    body = account.preview().json()
    assert body["subscription_still_billing"] is True
    assert body["plan"] == "plus" and body["plan_name"] == "أنيس بلس"
    assert body["renews_at"].startswith("2026-12-18")
    assert body["locked_until"] is None


@pytest.mark.parametrize("status,auto_renew,billing", [
    ("active", False, False),
    ("expired", True, False),
    ("revoked", True, False),
    ("grace_period", True, True),
    ("billing_retry", True, True),
])
def test_only_a_renewing_subscription_counts_as_billing(account, status, auto_renew, billing):
    account.fake.subscriptions[0].update(status=status, auto_renew=auto_renew)
    assert account.preview().json()["subscription_still_billing"] is billing
    assert account.delete().json()["subscription_still_billing"] is billing


# ---------------------------------------------------------------------------
# Wording
# ---------------------------------------------------------------------------


@pytest.mark.parametrize("remaining,tail", [
    (1, "بقيت لك محاولة واحدة."),
    (2, "بقيت لك محاولتان."),
    (4, "بقيت لك 4 محاولات."),
])
def test_remaining_attempts_wording(remaining, tail):
    assert WrongPasswordError(remaining).message.endswith(tail)


def test_no_remaining_attempts_says_nothing_about_them():
    assert WrongPasswordError(0).message == "كلمة المرور غير صحيحة، ولم يُحذف شيء."


@pytest.mark.parametrize("minutes,tail", [
    (1, "بعد دقيقة واحدة."), (2, "بعد دقيقتين."), (5, "بعد 5 دقائق."), (15, "بعد 15 دقيقةً."),
])
def test_lock_wording(minutes, tail):
    until = datetime.now(timezone.utc) + timedelta(minutes=minutes, seconds=-1)
    assert PasswordAttemptsExceededError(until).message.endswith(tail)
