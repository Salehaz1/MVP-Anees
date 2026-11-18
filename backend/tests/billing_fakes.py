"""A test double for the billing tables and functions (migrations 0007–0011).

The SQL functions themselves are tested against a real Postgres by
scripts/verify-sql.sh. What the backend tests need is something that answers
the same calls the same way, so they can check the backend's own logic: the
order of the checks, how each status becomes an error, that the local
subscription rule is passed through, idempotent replays, capture on success
and release on failure.

`FakeBilling` keeps rows in memory and answers the RPCs the backend makes. Its
rules are deliberately the same as the SQL's, simplified where time does not
matter here (one credit period, no anniversaries).
"""

from __future__ import annotations

import itertools
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from typing import Any

NOW = datetime(2026, 11, 18, 12, 0, tzinfo=timezone.utc)

# The values migration 0007 seeds. Tests may edit a copy to show that
# behaviour follows configuration.
PLAN_LIMITS = [
    {"plan": "free", "rank": 0, "display_name": "المجانية", "max_active_children": 1,
     "monthly_credits": 0, "trial_credits": 0, "rollover_max_credits": 0, "active_switch_days": 30},
    {"plan": "plus", "rank": 1, "display_name": "أنيس بلس", "max_active_children": 2,
     "monthly_credits": 400, "trial_credits": 80, "rollover_max_credits": 0, "active_switch_days": 30},
    {"plan": "family", "rank": 2, "display_name": "أنيس العائلة", "max_active_children": 4,
     "monthly_credits": 800, "trial_credits": 160, "rollover_max_credits": 0, "active_switch_days": 30},
]
FEATURES = [
    "reading_companion", "word_game", "pronunciation", "writing_correction", "handwriting",
    "story_creation", "dashboard_ai_summary", "dashboard_advanced", "weekly_report",
]
FREE_FEATURES = {"reading_companion", "word_game"}
CREDIT_COSTS = [
    {"operation": "story_generation", "cost": 10, "label": "تأليف قصة"},
    {"operation": "reading_passage", "cost": 5, "label": "نص قراءة جديد"},
    {"operation": "story_questions", "cost": 2, "label": "أسئلة الفهم"},
    {"operation": "pronunciation_analysis", "cost": 2, "label": "تحليل النطق"},
    {"operation": "writing_correction", "cost": 2, "label": "تصحيح الكتابة"},
    {"operation": "handwriting_evaluation", "cost": 3, "label": "تقييم الخط"},
    {"operation": "word_game_round", "cost": 0, "label": "جولة في لعبة الكلمات"},
    {"operation": "dashboard_summary", "cost": 0, "label": "ملخص لوحة التقدم"},
]
PLAN_QUOTAS = [
    {"plan": "free", "operation": "reading_passage", "scope": "account", "window_days": 7, "allowance": 3},
    {"plan": "free", "operation": "word_game_round", "scope": "child", "window_days": 1, "allowance": 3},
]
PLAN_PRODUCTS = [
    {"product_id": "com.anees.family.annual", "plan": "family", "period": "annual"},
    {"product_id": "com.anees.family.monthly", "plan": "family", "period": "monthly"},
    {"product_id": "com.anees.plus.annual", "plan": "plus", "period": "annual"},
    {"product_id": "com.anees.plus.monthly", "plan": "plus", "period": "monthly"},
]


def config_tables() -> dict[str, list[dict]]:
    return {
        "plan_limits": [dict(r) for r in PLAN_LIMITS],
        "feature_configurations": [
            {"feature": f, "plan": p["plan"],
             "enabled": p["plan"] != "free" or f in FREE_FEATURES}
            for p in PLAN_LIMITS for f in FEATURES
        ],
        "plan_quotas": [dict(r) for r in PLAN_QUOTAS],
        "credit_costs": [dict(r) for r in CREDIT_COSTS],
        "plan_products": [dict(r) for r in PLAN_PRODUCTS],
    }


@dataclass
class FakeBilling:
    #: The only parent the double answers for; None accepts the caller's id
    #: (route tests, whose token carries a random one).
    parent_id: str | None = "p1"
    #: feature_configurations.accept_local_subscriptions
    accept_local_flag: bool = False
    config: dict[str, list[dict]] = field(default_factory=config_tables)
    subscriptions: list[dict] = field(default_factory=list)
    children: list[dict] = field(default_factory=list)
    balance: int = 0
    granted: bool = False
    ledger: list[dict] = field(default_factory=list)
    quota_uses: list[dict] = field(default_factory=list)
    usage_logs: list[dict] = field(default_factory=list)
    #: parents.id → email, for the restore-on-another-account message.
    parents: dict[str, str] = field(default_factory=dict)
    events: list[dict] = field(default_factory=list)
    #: account_deletions: ids of accounts deleted (migration 0013).
    deleted_accounts: set[str] = field(default_factory=set)
    applied: list[dict] = field(default_factory=list)
    calls: list[tuple[str, dict]] = field(default_factory=list)
    _ids: Any = field(default_factory=lambda: itertools.count(1))

    # -- Setup helpers -------------------------------------------------------

    def subscribe(self, plan: str = "plus", *, environment: str = "production", trial: bool = False):
        self.subscriptions.append({
            "id": f"sub-{len(self.subscriptions) + 1}", "parent_id": self.parent_id,
            "original_transaction_id": f"orig-{len(self.subscriptions) + 1}", "last_signed_at": None,
            "plan": plan, "product_id": f"com.anees.{plan}.monthly", "period": "monthly",
            "status": "active", "environment": environment, "is_trial": trial,
            "expires_at": (NOW + timedelta(days=20)).isoformat(), "grace_until": None,
            "auto_renew": True, "auto_renew_product_id": None,
        })
        return self

    def add_child(self, child_id: str, *, minutes_ago: int, paused: bool = False):
        self.children.append({
            "id": child_id, "parent_id": self.parent_id, "name": f"طفل {child_id}",
            "child_number": 1000 + len(self.children) + 1, "level": "beginner",
            "created_at": NOW - timedelta(minutes=minutes_ago),
            "paused_at": NOW if paused else None,
            "paused_reason": "limit_reached" if paused else None,
            "active_changed_at": None,
        })
        return self

    def limit(self, plan: str, value: int) -> None:
        for row in self.config["plan_limits"]:
            if row["plan"] == plan:
                row["max_active_children"] = value

    # -- The rules (same as the SQL) -----------------------------------------

    def counts(self, environment: str, backend_accepts_local: bool) -> bool:
        if environment in ("production", "sandbox"):
            return True
        return environment in ("local", "xcode") and backend_accepts_local and self.accept_local_flag

    def effective(self, accepts: bool) -> dict | None:
        ranks = {r["plan"]: r["rank"] for r in self.config["plan_limits"]}
        rows = [s for s in self.subscriptions
                if s["status"] in ("active", "grace_period", "billing_retry")
                and self.counts(s["environment"], accepts)]
        return max(rows, key=lambda s: ranks[s["plan"]], default=None)

    def plan_of(self, accepts: bool) -> str:
        sub = self.effective(accepts)
        return sub["plan"] if sub else "free"

    def max_active(self, accepts: bool) -> int:
        plan = self.plan_of(accepts)
        return next(r["max_active_children"] for r in self.config["plan_limits"] if r["plan"] == plan)

    def ordered_children(self) -> list[dict]:
        return sorted(self.children, key=lambda c: (c["created_at"], c["id"]))

    def is_active(self, child_id: str, accepts: bool) -> bool:
        unpaused = [c for c in self.ordered_children() if c["paused_at"] is None]
        ids = [c["id"] for c in unpaused[: self.max_active(accepts)]]
        return child_id in ids

    def cost(self, operation: str) -> int:
        return next(r["cost"] for r in self.config["credit_costs"] if r["operation"] == operation)

    def monthly(self, plan: str, trial: bool) -> int:
        row = next(r for r in self.config["plan_limits"] if r["plan"] == plan)
        return row["trial_credits"] if trial else row["monthly_credits"]

    def _ledger(self, kind: str, key: str, delta: int, **extra) -> dict:
        entry = {"id": next(self._ids), "kind": kind, "idempotency_key": key, "delta": delta,
                 "balance_after": self.balance, "created_at": NOW, **extra}
        self.ledger.append(entry)
        return entry

    def _find(self, key: str, kind: str) -> dict | None:
        return next((e for e in self.ledger if e["idempotency_key"] == key and e["kind"] == kind), None)

    # -- RPCs ----------------------------------------------------------------

    def rpc(self, function: str, payload: dict) -> Any:
        self.calls.append((function, dict(payload)))
        if "target_parent" in payload and self.parent_id is not None:
            assert payload["target_parent"] == self.parent_id, "billing called for another parent"
        accepts = payload.get("backend_accepts_local", True)
        return getattr(self, f"_rpc_{function}")(payload, accepts)

    def _rpc_account_was_deleted(self, payload, accepts):
        return payload["p_parent"] in self.deleted_accounts

    def _rpc_effective_subscription(self, payload, accepts):
        sub = self.effective(accepts)
        return dict(sub) if sub else {k: None for k in ("id", "plan", "status")}

    def _rpc_child_is_active(self, payload, accepts):
        return self.is_active(payload["target_child"], accepts)

    def _rpc_ensure_period_grant(self, payload, accepts):
        sub = self.effective(accepts)
        if sub and not self.granted:
            self.granted = True
            amount = self.monthly(sub["plan"], sub["is_trial"])
            self.balance += amount
            self._ledger("grant", f"period:{sub['id']}", amount, reason="trial" if sub["is_trial"] else "period")
        return {"balance": self.balance, "period_start": NOW.isoformat() if sub else None,
                "period_end": (NOW + timedelta(days=30)).isoformat() if sub else None}

    def _rpc_reserve_credits(self, payload, accepts):
        self._rpc_ensure_period_grant(payload, accepts)
        key, op, child = payload["request_key"], payload["operation_name"], payload.get("target_child")
        if (capture := self._find(key, "capture")):
            return {"status": "captured", "result_ref": capture.get("result_ref"), "balance": self.balance}
        if self._find(key, "release"):
            return {"status": "released"}
        if self._find(key, "reserve"):
            return {"status": "in_progress"}
        if child and not self.is_active(child, accepts):
            return {"status": "child_paused"}
        if not self.effective(accepts):
            return {"status": "no_credits", "balance": self.balance}
        cost = self.cost(op)
        if self.balance < cost:
            return {"status": "insufficient_credits", "balance": self.balance, "cost": cost}
        self.balance -= cost
        self._ledger("reserve", key, -cost, operation=op, child_id=child)
        return {"status": "reserved", "cost": cost, "balance": self.balance}

    def _rpc_capture_credits(self, payload, accepts):
        key = payload["request_key"]
        if not self._find(key, "reserve"):
            return {"status": "not_reserved"}
        if (capture := self._find(key, "capture")):
            return {"status": "captured", "result_ref": capture.get("result_ref")}
        if self._find(key, "release"):
            return {"status": "released"}
        self._ledger("capture", key, 0, result_ref=payload.get("result_reference"))
        return {"status": "captured"}

    def _rpc_release_credits(self, payload, accepts):
        key = payload["request_key"]
        reserve = self._find(key, "reserve")
        if not reserve:
            return {"status": "not_reserved"}
        if self._find(key, "capture"):
            return {"status": "captured"}
        if not self._find(key, "release"):
            self.balance -= reserve["delta"]
            self._ledger("release", key, -reserve["delta"])
        return {"status": "released"}

    def _quota(self, plan: str, operation: str) -> dict | None:
        return next((q for q in self.config["plan_quotas"]
                     if q["plan"] == plan and q["operation"] == operation), None)

    def _rpc_consume_free_quota(self, payload, accepts):
        plan = self.plan_of(accepts)
        quota = self._quota(plan, payload["operation_name"])
        if quota is None:
            return {"status": "no_quota", "plan": plan}
        key = payload["request_key"]
        previous = next((u for u in self.quota_uses if u["key"] == key), None)
        if previous:
            status = ("released" if previous["released"] else
                      "completed" if previous["completed"] else "in_progress")
            return {"status": status, "result_ref": previous.get("result_ref"), "replay": True}
        used = [u for u in self.quota_uses
                if u["operation"] == payload["operation_name"] and not u["released"]
                and (quota["scope"] == "account" or u["child"] == payload.get("target_child"))]
        if len(used) >= quota["allowance"]:
            return {"status": "free_quota_reached", "used": len(used), "allowance": quota["allowance"],
                    "resets_at": (NOW + timedelta(days=quota["window_days"])).isoformat()}
        self.quota_uses.append({"key": key, "operation": payload["operation_name"],
                                "child": payload.get("target_child"), "released": False,
                                "completed": False})
        return {"status": "consumed"}

    def _rpc_complete_free_quota(self, payload, accepts):
        use = next(u for u in self.quota_uses if u["key"] == payload["request_key"])
        use["completed"], use["result_ref"] = True, payload.get("result_reference")
        return {"status": "completed"}

    def _rpc_release_free_quota(self, payload, accepts):
        use = next(u for u in self.quota_uses if u["key"] == payload["request_key"])
        if not use["completed"]:
            use["released"] = True
        return {"status": "released"}

    def _rpc_reconcile_active_children(self, payload, accepts):
        limit = self.max_active(accepts)
        active = [c for c in self.ordered_children() if c["paused_at"] is None]
        for child in active[limit:]:
            child["paused_at"], child["paused_reason"] = NOW, "plan_change"
        free = limit - min(len(active), limit)
        for child in [c for c in self.ordered_children() if c["paused_at"] is not None][:free]:
            child["paused_at"], child["paused_reason"] = None, None
        return {"limit": limit}

    def _rpc_active_switch_state(self, payload, accepts):
        limit = self.max_active(accepts)
        total = len(self.children)
        last = max((c["active_changed_at"] for c in self.children if c["active_changed_at"]), default=None)
        if total <= limit:
            return {"limit": limit, "total": total, "nothing_to_switch": True, "can_switch": False,
                    "next_allowed_at": None, "switch_days": 30}
        nxt = (last + timedelta(days=30)).isoformat() if last and last + timedelta(days=30) > NOW else None
        return {"limit": limit, "total": total, "nothing_to_switch": False,
                "can_switch": nxt is None, "next_allowed_at": nxt, "switch_days": 30}

    def _rpc_set_active_children(self, payload, accepts):
        self._rpc_reconcile_active_children(payload, accepts)
        state = self._rpc_active_switch_state(payload, accepts)
        if state["nothing_to_switch"]:
            return {"status": "nothing_to_switch", "limit": state["limit"]}
        wanted = set(payload["child_ids"])
        if not wanted or len(wanted) > state["limit"]:
            return {"status": "invalid_selection", "limit": state["limit"]}
        if not wanted <= {c["id"] for c in self.children}:
            return {"status": "not_your_child"}
        if not state["can_switch"]:
            return {"status": "switch_too_soon", "next_allowed_at": state["next_allowed_at"]}
        for child in self.children:
            active = child["id"] in wanted
            child["paused_at"] = None if active else NOW
            child["paused_reason"] = None if active else "parent_choice"
            child["active_changed_at"] = NOW
        return {"status": "switched", "limit": state["limit"]}

    def _rpc_apply_subscription_state(self, payload, accepts):
        original = payload["p_original_transaction_id"]
        existing = next((s for s in self.subscriptions if s["original_transaction_id"] == original), None)
        if existing and existing["parent_id"] != payload["target_parent"]:
            return {"status": "claimed_by_other", "owner_parent_id": existing["parent_id"]}
        product = next(p for p in self.config["plan_products"] if p["product_id"] == payload["p_product_id"])
        row = existing or {"id": f"sub-{len(self.subscriptions) + 1}", "last_signed_at": None}
        row.update({
            "parent_id": payload["target_parent"], "original_transaction_id": original,
            "product_id": payload["p_product_id"], "plan": product["plan"], "period": product["period"],
            "status": payload["p_status"], "environment": payload["p_environment"],
            "is_trial": payload["p_is_trial"], "expires_at": payload["p_expires_at"],
            "grace_until": payload["p_grace_until"], "auto_renew": payload["p_auto_renew"],
            "auto_renew_product_id": payload["p_auto_renew_product_id"],
        })
        if existing is None:
            self.subscriptions.append(row)
        self.applied.append(payload)
        self._rpc_reconcile_active_children(payload, accepts)
        return {"status": "applied", "plan": self.plan_of(accepts), "subscription_id": row["id"]}

    def _rpc_credit_history(self, payload, accepts):
        rows = []
        for entry in reversed(self.ledger):
            if entry["kind"] == "reserve":
                if self._find(entry["idempotency_key"], "release") or entry["delta"] == 0:
                    continue
                state = "captured" if self._find(entry["idempotency_key"], "capture") else "pending"
                rows.append({"entry_id": entry["id"], "kind": "spend", "operation": entry.get("operation"),
                             "child_id": entry.get("child_id"), "amount": entry["delta"],
                             "state": state, "reason": None, "created_at": NOW.isoformat()})
            elif entry["kind"] in ("grant", "expire", "revoke"):
                rows.append({"entry_id": entry["id"], "kind": entry["kind"], "operation": None,
                             "child_id": None, "amount": entry["delta"], "state": "done",
                             "reason": entry.get("reason"), "created_at": NOW.isoformat()})
        before = payload.get("before_id")
        rows = [r for r in rows if before is None or r["entry_id"] < before]
        return rows[: payload.get("page_size", 30)]


class ServiceScope:
    def __init__(self, billing: FakeBilling) -> None:
        self.billing = billing

    async def rpc(self, function, payload=None):
        return self.billing.rpc(function, payload or {})

    async def insert(self, table, payload):
        if table == "ai_usage_logs":
            self.billing.usage_logs.append(payload)
        if table == "subscription_events":
            row = {"id": len(self.billing.events) + 1, "processed_at": None, "outcome": None, **payload}
            self.billing.events.append(row)
            return [row]
        return [payload]

    async def select(self, table, **kwargs):
        filters = {k: v.removeprefix("eq.") for k, v in (kwargs.get("filters") or {}).items()}
        b = self.billing
        if table == "subscriptions":
            return [dict(s) for s in b.subscriptions
                    if s.get("original_transaction_id") == filters.get("original_transaction_id")]
        if table == "parents":
            pid = filters.get("id")
            return [{"id": pid, "email": b.parents[pid]}] if pid in b.parents else []
        if table == "plan_products":
            return [p for p in b.config["plan_products"] if p["product_id"] == filters.get("product_id")]
        if table == "subscription_events":
            return [dict(e) for e in b.events if e["notification_uuid"] == filters.get("notification_uuid")]
        return []

    async def update(self, table, *, filters, payload):
        filters = {k: v.removeprefix("eq.") for k, v in filters.items()}
        b = self.billing
        rows = []
        if table == "subscription_events":
            rows = [e for e in b.events if str(e["id"]) == filters["id"]]
        if table == "subscriptions":
            rows = [s for s in b.subscriptions
                    if s["original_transaction_id"] == filters["original_transaction_id"]]
        for row in rows:
            row.update(payload)
        return rows


class UserScope:
    """What a parent's token reads: the configuration tables and their
    children from the billing double, everything else from `inner`."""

    def __init__(self, billing: FakeBilling, inner=None) -> None:
        self.billing = billing
        self.inner = inner

    async def select(self, table, **kwargs):
        if table in self.billing.config:
            rows = self.billing.config[table]
            if table == "feature_configurations":
                rows = [r for r in rows if r.get("plan")]
            return [dict(r) for r in rows]
        if table == "children" and (self.inner is None or kwargs.get("columns", "*") != "*"):
            filters = kwargs.get("filters") or {}
            rows = self.billing.ordered_children()
            if "id" in filters:
                rows = [c for c in rows if c["id"] == filters["id"].removeprefix("eq.")]
            return [dict(c) for c in rows]
        if self.inner is not None:
            return await self.inner.select(table, **kwargs)
        return []

    def __getattr__(self, name):
        return getattr(self.inner, name)


class BillingSupabase:
    """Wraps a test's own FakeSupabase (or none) with the billing double."""

    def __init__(self, billing: FakeBilling, inner=None) -> None:
        self.billing = billing
        self.inner = inner
        self.requests: list[dict] = []

    def as_user(self, token):
        return UserScope(self.billing, self.inner.as_user(token) if self.inner else None)

    def as_service(self):
        return ServiceScope(self.billing)

    async def request(self, method, path, **kwargs):
        self.requests.append({"method": method, "path": path, **kwargs})
        if self.inner is not None:
            return await self.inner.request(method, path, **kwargs)
        return None
