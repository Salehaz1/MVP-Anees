"""What a family may do: its plan, features, limits and quotas.

The one place the backend answers "is this available, and if not, why?".
Everything comes from the database — the plan from `subscriptions` through
`effective_subscription`, the limits, features, quotas and costs from the
configuration tables (migration 0007). Nothing is taken from the client and no
number is written here: change a row and the next request sees it.

Every feature endpoint checks, in this order:

    1. the child belongs to the caller          ServiceContext.owned_child
    2. the child is active on the plan          child_is_active
    3. the plan includes the feature            feature_configurations
    4. a free quota or credits cover it         CreditService (credit_service.py)

Local subscriptions
-------------------
Subscription rows with environment = local (supabase/seed-local) or xcode
(StoreKit testing in Xcode) are not purchases. They count only when both halves
of the rule agree:

    the database   feature_configurations.accept_local_subscriptions (false in the cloud)
    the backend    APP_ENV = local                      ← `accepts_local_subscriptions`

The database function `subscription_counts` combines the two, and every plan,
credit, quota and child-limit call below passes the backend's half to it. With
APP_ENV = cloud a family whose only subscription is a local row is on the free
plan, whatever the database flag says.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from enum import StrEnum
from typing import Any

from app.core.config import Settings
from app.core.errors import ChildPausedError, FeatureLockedError
from app.services.base import ServiceContext


class Feature(StrEnum):
    """Rows of feature_configurations. Mini-games, achievements, the library and
    the child's own dashboard are free for everyone and are not gated."""

    READING_COMPANION = "reading_companion"
    WORD_GAME = "word_game"
    PRONUNCIATION = "pronunciation"
    WRITING_CORRECTION = "writing_correction"
    HANDWRITING = "handwriting"
    STORY_CREATION = "story_creation"
    DASHBOARD_AI_SUMMARY = "dashboard_ai_summary"
    DASHBOARD_ADVANCED = "dashboard_advanced"
    WEEKLY_REPORT = "weekly_report"


class Operation(StrEnum):
    """Rows of credit_costs: what is metered. The cost lives in the table."""

    STORY_GENERATION = "story_generation"
    READING_PASSAGE = "reading_passage"
    STORY_QUESTIONS = "story_questions"
    PRONUNCIATION_ANALYSIS = "pronunciation_analysis"
    WRITING_CORRECTION = "writing_correction"
    HANDWRITING_EVALUATION = "handwriting_evaluation"
    WORD_GAME_ROUND = "word_game_round"
    DASHBOARD_SUMMARY = "dashboard_summary"


FREE_PLAN = "free"


def accepts_local_subscriptions(settings: Settings) -> bool:
    """The backend's half of the local-subscription rule. See the module doc."""
    return settings.app_env == "local"


@dataclass(frozen=True, slots=True)
class Quota:
    operation: str
    scope: str          # account | child
    window_days: int    # rolling: the last N days from now
    allowance: int


@dataclass(frozen=True, slots=True)
class Plan:
    plan: str
    rank: int
    display_name: str
    max_active_children: int
    monthly_credits: int
    trial_credits: int
    rollover_max_credits: int
    active_switch_days: int
    features: frozenset[str] = frozenset()
    quotas: dict[str, Quota] = field(default_factory=dict)

    def includes(self, feature: Feature | str) -> bool:
        return str(feature) in self.features


@dataclass(frozen=True, slots=True)
class Catalogue:
    """The configuration tables, read once per request."""

    plans: dict[str, Plan]
    costs: dict[str, int]
    labels: dict[str, str]
    products: list[dict[str, Any]] = field(default_factory=list)

    def ordered(self) -> list[Plan]:
        return sorted(self.plans.values(), key=lambda plan: plan.rank)

    def cheapest_with(self, feature: Feature | str) -> Plan | None:
        return next((plan for plan in self.ordered() if plan.includes(feature)), None)

    def cost(self, operation: Operation | str) -> int:
        return self.costs.get(str(operation), 0)


@dataclass(frozen=True, slots=True)
class Entitlements:
    plan: Plan
    #: The effective subscription row, or None on the free plan.
    subscription: dict[str, Any] | None
    catalogue: Catalogue

    @property
    def has_subscription(self) -> bool:
        return self.subscription is not None

    def includes(self, feature: Feature | str) -> bool:
        return self.plan.includes(feature)


class EntitlementService:
    def __init__(self, context: ServiceContext) -> None:
        self.context = context
        self._catalogue: Catalogue | None = None
        self._current: Entitlements | None = None

    # -- Plumbing ------------------------------------------------------------

    @property
    def accepts_local(self) -> bool:
        return accepts_local_subscriptions(self.context.settings)

    @property
    def parent_id(self) -> str:
        return self.context.user.id

    async def call(self, function: str, **arguments: Any) -> Any:
        """A billing function, as the service role. Each takes the parent
        explicitly, and the parent is always the caller — never a client value."""
        payload = {"target_parent": self.parent_id, **arguments}
        return await self.context.supabase.as_service().rpc(function, payload)

    # -- Configuration -------------------------------------------------------

    async def catalogue(self) -> Catalogue:
        if self._catalogue is not None:
            return self._catalogue

        db = self.context.db
        limits = await db.select("plan_limits", order="rank.asc")
        features = await db.select("feature_configurations", filters={"plan": "not.is.null"})
        quotas = await db.select("plan_quotas")
        costs = await db.select("credit_costs")
        products = await db.select("plan_products", order="product_id.asc")

        enabled: dict[str, set[str]] = {}
        for row in features:
            if row.get("enabled"):
                enabled.setdefault(row["plan"], set()).add(row["feature"])

        by_plan: dict[str, dict[str, Quota]] = {}
        for row in quotas:
            by_plan.setdefault(row["plan"], {})[row["operation"]] = Quota(
                operation=row["operation"],
                scope=row["scope"],
                window_days=int(row["window_days"]),
                allowance=int(row["allowance"]),
            )

        plans = {
            row["plan"]: Plan(
                plan=row["plan"],
                rank=int(row["rank"]),
                display_name=row["display_name"],
                max_active_children=int(row["max_active_children"]),
                monthly_credits=int(row["monthly_credits"]),
                trial_credits=int(row["trial_credits"]),
                rollover_max_credits=int(row.get("rollover_max_credits") or 0),
                active_switch_days=int(row["active_switch_days"]),
                features=frozenset(enabled.get(row["plan"], set())),
                quotas=by_plan.get(row["plan"], {}),
            )
            for row in limits
        }

        self._catalogue = Catalogue(
            plans=plans,
            costs={row["operation"]: int(row["cost"]) for row in costs},
            labels={row["operation"]: row["label"] for row in costs},
            products=products,
        )
        return self._catalogue

    # -- The family's plan ---------------------------------------------------

    async def current(self) -> Entitlements:
        if self._current is not None:
            return self._current

        catalogue = await self.catalogue()
        row = await self.call(
            "effective_subscription", backend_accepts_local=self.accepts_local
        )
        # A composite-returning function comes back as one object; with no
        # subscription, every field is null.
        if isinstance(row, list):
            row = row[0] if row else None
        subscription = row if row and row.get("id") else None

        plan_name = subscription["plan"] if subscription else FREE_PLAN
        plan = catalogue.plans.get(plan_name)
        if plan is None:
            # A subscription for a plan the configuration no longer has.
            # Fail closed onto the free plan rather than guessing.
            plan = catalogue.plans[FREE_PLAN]
            subscription = None

        self._current = Entitlements(plan=plan, subscription=subscription, catalogue=catalogue)
        return self._current

    # -- Checks --------------------------------------------------------------

    async def require_active_child(self, child_id: str) -> dict:
        """Steps 1 and 2: the caller's child, and active on the plan."""
        child = await self.context.owned_child(child_id)
        active = await self.context.supabase.as_service().rpc(
            "child_is_active",
            {"target_child": child_id, "backend_accepts_local": self.accepts_local},
        )
        if not active:
            raise ChildPausedError(details={"child_id": child_id})
        return child

    async def require_feature(self, feature: Feature) -> Entitlements:
        """Step 3: the plan includes the feature."""
        entitlements = await self.current()
        if not entitlements.includes(feature):
            raise self.locked(entitlements.catalogue, feature)
        return entitlements

    async def guard(self, child_id: str, feature: Feature) -> Entitlements:
        """Steps 1–3, in order."""
        await self.require_active_child(child_id)
        return await self.require_feature(feature)

    @staticmethod
    def locked(catalogue: Catalogue, feature: Feature) -> FeatureLockedError:
        """Names the plan that unlocks it, from configuration. No price: this
        message can reach a child."""
        needed = catalogue.cheapest_with(feature)
        if needed is None:
            return FeatureLockedError(details={"feature": str(feature)})
        return FeatureLockedError(
            f"هذا النشاط متاح في {needed.display_name}. اطلب من وليّ أمرك.",
            details={"feature": str(feature), "required_plan": needed.plan},
        )
