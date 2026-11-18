"""Plans, the family's subscription, AI credits, and which children are active.

Parent-facing: the app shows all of this behind the parent gate. Everything is
read from the database for the signed-in parent; nothing here takes a plan, a
limit, a price or a balance from the client.

Prices are never sent from here — the app shows the App Store's localised
`displayPrice` for each product id in `/plans`.
"""

from __future__ import annotations

from datetime import datetime
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Depends, Query
from pydantic import Field

from app.core.errors import (
    ActiveSwitchTooSoonError,
    AuthorizationError,
    ChildLimitReachedError,
    ValidationError,
)
from app.models import AneesModel
from app.services.credit_service import FeatureGate, feature_gate, quota_description
from app.services.entitlement_service import EntitlementService

router = APIRouter(tags=["subscription"])


# ---------------------------------------------------------------------------
# GET /plans
# ---------------------------------------------------------------------------


class QuotaInfo(AneesModel):
    operation: str
    scope: Literal["account", "child"]
    #: Rolling: the last N days from now, not a calendar week.
    window_days: int
    allowance: int
    #: "٣ فقرات في آخر ٧ أيام"
    description: str


class ProductInfo(AneesModel):
    product_id: str
    period: Literal["monthly", "annual"]


class PlanInfo(AneesModel):
    plan: str
    rank: int
    display_name: str
    max_active_children: int
    monthly_credits: int
    trial_credits: int
    features: list[str]
    quotas: list[QuotaInfo] = []
    products: list[ProductInfo] = []


class CreditCost(AneesModel):
    operation: str
    cost: int
    label: str


class PlansResponse(AneesModel):
    plans: list[PlanInfo]
    credit_costs: list[CreditCost]


@router.get("/plans", response_model=PlansResponse, summary="What each plan includes")
async def plans(gate: FeatureGate = Depends(feature_gate)) -> PlansResponse:
    """The comparison screen's content, from the configuration tables."""
    catalogue = await gate.entitlements.catalogue()
    return PlansResponse(
        plans=[
            PlanInfo(
                plan=plan.plan,
                rank=plan.rank,
                display_name=plan.display_name,
                max_active_children=plan.max_active_children,
                monthly_credits=plan.monthly_credits,
                trial_credits=plan.trial_credits,
                features=sorted(plan.features),
                quotas=[
                    QuotaInfo(
                        operation=q.operation, scope=q.scope, window_days=q.window_days,
                        allowance=q.allowance, description=quota_description(q),
                    )
                    for q in plan.quotas.values()
                ],
                products=[
                    ProductInfo(product_id=p["product_id"], period=p["period"])
                    for p in catalogue.products
                    if p["plan"] == plan.plan
                ],
            )
            for plan in catalogue.ordered()
        ],
        credit_costs=[
            CreditCost(operation=op, cost=cost, label=catalogue.labels.get(op, op))
            for op, cost in sorted(catalogue.costs.items())
        ],
    )


# ---------------------------------------------------------------------------
# GET /subscription
# ---------------------------------------------------------------------------


class ChildState(AneesModel):
    id: str
    name: str
    child_number: int | None = None
    active: bool
    #: limit_reached | plan_change | parent_choice — null when active.
    paused_reason: str | None = None


class SubscriptionState(AneesModel):
    plan: str
    display_name: str
    #: none (free plan) | active | grace_period | billing_retry
    status: str
    product_id: str | None = None
    period: str | None = None
    is_trial: bool = False
    expires_at: datetime | None = None
    grace_until: datetime | None = None
    auto_renew: bool | None = None
    #: The plan the next renewal will be, when a downgrade is pending.
    renews_to_plan: str | None = None

    max_active_children: int
    children: list[ChildState]
    active_count: int
    #: More children than the plan's limit: some are paused, and the parent
    #: may choose which are active.
    choice_needed: bool
    can_switch_active: bool
    next_switch_allowed_at: datetime | None = None
    #: plan_limits.active_switch_days: how often the choice may change.
    active_switch_days: int


async def subscription_state(entitlements: EntitlementService) -> SubscriptionState:
    accepts = entitlements.accepts_local
    # A subscription can lapse with no notification yet processed; bring the
    # stored paused state in line before reporting it.
    await entitlements.call("reconcile_active_children", backend_accepts_local=accepts)
    switch = await entitlements.call("active_switch_state", backend_accepts_local=accepts)
    current = await entitlements.current()

    rows = await entitlements.context.db.select(
        "children",
        columns="id,name,child_number,paused_at,paused_reason,created_at",
        order="created_at.asc,id.asc",
    )
    children = [
        ChildState(
            id=row["id"], name=row["name"], child_number=row.get("child_number"),
            active=row.get("paused_at") is None, paused_reason=row.get("paused_reason"),
        )
        for row in rows
    ]

    sub = current.subscription or {}
    renews_to = None
    if sub.get("auto_renew_product_id"):
        renews_to = next(
            (p["plan"] for p in current.catalogue.products
             if p["product_id"] == sub["auto_renew_product_id"]),
            None,
        )

    return SubscriptionState(
        plan=current.plan.plan,
        display_name=current.plan.display_name,
        status=sub.get("status", "none") if sub else "none",
        product_id=sub.get("product_id"),
        period=sub.get("period"),
        is_trial=bool(sub.get("is_trial", False)),
        expires_at=sub.get("expires_at"),
        grace_until=sub.get("grace_until"),
        auto_renew=sub.get("auto_renew"),
        renews_to_plan=renews_to,
        max_active_children=current.plan.max_active_children,
        children=children,
        active_count=sum(1 for c in children if c.active),
        choice_needed=not switch.get("nothing_to_switch", True),
        can_switch_active=bool(switch.get("can_switch")),
        next_switch_allowed_at=switch.get("next_allowed_at"),
        active_switch_days=int(switch.get("switch_days") or current.plan.active_switch_days),
    )


@router.get("/subscription", response_model=SubscriptionState, summary="The family's plan")
async def subscription(gate: FeatureGate = Depends(feature_gate)) -> SubscriptionState:
    """Plan, status and dates, and which children are active against the limit."""
    return await subscription_state(gate.entitlements)


# ---------------------------------------------------------------------------
# GET /credits, GET /credits/history
# ---------------------------------------------------------------------------


class CreditsState(AneesModel):
    balance: int = Field(ge=0)
    #: False on the free plan, or after expiry — a kept balance cannot be spent.
    usable: bool
    plan: str
    monthly_credits: int
    period_start: datetime | None = None
    period_end: datetime | None = None


@router.get("/credits", response_model=CreditsState, summary="The family's AI credits")
async def credits(gate: FeatureGate = Depends(feature_gate)) -> CreditsState:
    """One balance shared by every child on the account.

    Reading it also grants the current period's credits if they are due — an
    annual plan's monthly grant arrives on the first use or look after its
    anniversary.
    """
    entitlements = gate.entitlements
    account = await entitlements.call(
        "ensure_period_grant", backend_accepts_local=entitlements.accepts_local
    )
    if isinstance(account, list):
        account = account[0] if account else {}
    current = await entitlements.current()
    return CreditsState(
        balance=int(account.get("balance") or 0),
        usable=current.has_subscription,
        plan=current.plan.plan,
        monthly_credits=current.plan.monthly_credits,
        period_start=account.get("period_start") if current.has_subscription else None,
        period_end=account.get("period_end") if current.has_subscription else None,
    )


class HistoryItem(AneesModel):
    id: int
    #: spend | grant | expire | revoke
    kind: str
    #: What a parent reads: "تأليف قصة"، "رصيد الشهر"، …
    title: str
    child_name: str | None = None
    #: Negative for spending and expiry, positive for grants.
    amount: int
    #: A spend whose operation is still running.
    pending: bool = False
    created_at: datetime


class HistoryPage(AneesModel):
    items: list[HistoryItem]
    #: Pass as `before_id` for the next page; null on the last page.
    next_before_id: int | None = None


GRANT_TITLES = {
    "period": "رصيد الشهر",
    "trial": "رصيد الفترة التجريبية",
    "upgrade": "إضافة عند ترقية الخطة",
}
OTHER_TITLES = {
    "expire": "انتهاء رصيد الفترة السابقة",
    "revoke": "إلغاء الرصيد بعد استرداد الاشتراك",
}


@router.get("/credits/history", response_model=HistoryPage, summary="Where the credits went")
async def credit_history(
    limit: int = Query(30, ge=1, le=100),
    before_id: int | None = Query(None, ge=1),
    gate: FeatureGate = Depends(feature_gate),
) -> HistoryPage:
    """Newest first. Failed actions that were given back are not listed."""
    entitlements = gate.entitlements
    rows = await entitlements.call("credit_history", page_size=limit, before_id=before_id) or []
    catalogue = await entitlements.catalogue()

    names = {
        row["id"]: row["name"]
        for row in await entitlements.context.db.select("children", columns="id,name")
    }

    def title(row: dict) -> str:
        if row["kind"] == "spend":
            return catalogue.labels.get(row.get("operation") or "", "نشاط")
        if row["kind"] == "grant":
            return GRANT_TITLES.get(row.get("reason") or "", "رصيد")
        return OTHER_TITLES.get(row["kind"], "تعديل الرصيد")

    items = [
        HistoryItem(
            id=row["entry_id"], kind=row["kind"], title=title(row),
            child_name=names.get(row.get("child_id")), amount=row["amount"],
            pending=row.get("state") == "pending", created_at=row["created_at"],
        )
        for row in rows
    ]
    return HistoryPage(
        items=items,
        next_before_id=items[-1].id if len(items) == limit else None,
    )


# ---------------------------------------------------------------------------
# POST /children/active
# ---------------------------------------------------------------------------


class ActiveChildrenRequest(AneesModel):
    child_ids: list[UUID] = Field(min_length=1, max_length=20)


@router.post("/children/active", response_model=SubscriptionState, summary="Choose active children")
async def choose_active_children(
    payload: ActiveChildrenRequest,
    gate: FeatureGate = Depends(feature_gate),
) -> SubscriptionState:
    """Which children stay active when the family has more than the plan allows.

    At most once per `active_switch_days` (30), except right after a
    downgrade, expiry or refund paused someone. Returns the new state.
    """
    entitlements = gate.entitlements
    result = await entitlements.call(
        "set_active_children",
        child_ids=[str(child) for child in payload.child_ids],
        backend_accepts_local=entitlements.accepts_local,
    )
    status = result.get("status")

    if status in ("switched", "unchanged", "nothing_to_switch"):
        return await subscription_state(entitlements)
    if status == "switch_too_soon":
        raise ActiveSwitchTooSoonError(details={"next_allowed_at": result.get("next_allowed_at")})
    if status == "not_your_child":
        raise AuthorizationError()
    if status == "invalid_selection" and len(payload.child_ids) > int(result.get("limit") or 0):
        raise ChildLimitReachedError(details={"limit": result.get("limit")})
    raise ValidationError("اختيار غير صالح", code="invalid_selection",
                          details={"limit": result.get("limit")})
