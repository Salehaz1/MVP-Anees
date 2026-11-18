"""AI credits and free quotas, around each metered operation.

    reserve  →  run the feature service  →  capture   (it worked)
                                         →  release   (it failed)

Wrapped around the feature-service call by the endpoint, not inside
`ai_service`: what counts as "worked" is the feature's business. A story is
captured once it is saved, even if only its glossary failed; a reading passage
with too few usable questions, an AI failure, an invalid or unsafe model
output — anything that raises — is released.

Which meter applies, decided per request from the family's plan:

    the plan has a quota row for the operation   → free quota (plan_quotas)
    the operation costs credits and the family
    has an entitled subscription                 → credits (credit_costs)
    otherwise                                    → nothing to meter
      (a cost-0 operation, or a free-plan feature with no quota — such as
      comprehension questions for a free reading passage)

Idempotency
-----------
Every metered request carries an `Idempotency-Key` header, a UUID per user
action. The key is reserved once: a retry of a finished action gets the stored
result back (`result_ref`) and is not charged again; a retry while the first is
running gets 409 request_in_progress; a retry of a failed action needs a new key.
"""

from __future__ import annotations

import logging
import time
import uuid
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from typing import Any, TypeVar

from fastapi import Depends, Header, Request

from app.core.arabic_numbers import GAME_ROUND, PASSAGE, Noun, counted, rolling_window
from app.core.errors import (
    AlreadyProcessedError,
    AuthorizationError,
    ChildPausedError,
    FreeQuotaReachedError,
    IdempotencyKeyError,
    IdempotencyKeyReusedError,
    InsufficientCreditsError,
    RateLimitError,
    RequestInProgressError,
    ValidationError,
)
from app.core.security import CurrentUser, current_user
from app.services.ai_service import usage_recorder
from app.services.base import ServiceContext, service_context
from app.services.entitlement_service import (
    Entitlements,
    EntitlementService,
    Feature,
    Operation,
    Quota,
)

logger = logging.getLogger(__name__)

T = TypeVar("T")

# Nouns for the quota messages, so "٣ فقرات في آخر ٧ أيام" reads correctly
# whatever the allowance and window are configured to.
QUOTA_NOUNS: dict[str, tuple[Noun, str]] = {
    Operation.READING_PASSAGE: (PASSAGE, "يمكنك الآن إعادة قراءة الفقرات المحفوظة."),
    Operation.WORD_GAME_ROUND: (GAME_ROUND, "تعال نلعب مرة أخرى بعد قليل."),
}


def quota_description(quota: Quota) -> str:
    """"٣ فقرات في آخر ٧ أيام" / "٣ جولات لكل طفل في آخر ٢٤ ساعة" — for
    the plans screen. Rolling windows, so never "per week" or "per day"."""
    noun, _ = QUOTA_NOUNS.get(quota.operation, (None, ""))
    amount = counted(quota.allowance, noun) if noun else str(quota.allowance)
    per_child = " لكل طفل" if quota.scope == "child" else ""
    return f"{amount}{per_child} في {rolling_window(quota.window_days)}"


def quota_message(quota: Quota) -> str:
    """"استُخدمت ٣ فقرات في آخر ٧ أيام." — the window is rolling, so the
    message says "in the last N days", never "this week"."""
    noun, follow_up = QUOTA_NOUNS.get(quota.operation, (None, ""))
    window = rolling_window(quota.window_days)
    if noun is None:
        return f"استُخدم كل المتاح في {window}."
    return f"استُخدمت {counted(quota.allowance, noun)} في {window}. {follow_up}".strip()


@dataclass(slots=True)
class Charge:
    mode: str                 # quota | credits | none
    operation: str
    key: str | None
    cost: int = 0
    replay_ref: str | None = None
    replayed: bool = False


def _outcome(error: BaseException | None) -> str:
    """ai_usage_logs.outcome for how the operation ended."""
    if error is None:
        return "success"
    if isinstance(error, RateLimitError):
        return "rate_limited"
    code = str(getattr(error, "code", ""))
    if "unsafe" in code or code.startswith("input_"):
        return "safety_rejected"
    if code in ("ai_invalid_response", "insufficient_questions") or isinstance(error, ValidationError):
        return "invalid_output"
    return "failed"


class CreditService:
    """The meter. One instance per request."""

    def __init__(self, entitlements: EntitlementService) -> None:
        self.entitlements = entitlements
        self.context: ServiceContext = entitlements.context

    # -- Begin ---------------------------------------------------------------

    async def begin(
        self, *, child_id: str | None, operation: Operation, key: str, plan: Entitlements
    ) -> Charge:
        quota = plan.plan.quotas.get(str(operation))
        if quota is not None:
            charge = await self._consume_quota(child_id, operation, key, quota)
            if charge is not None:
                return charge

        cost = plan.catalogue.cost(operation)
        if cost > 0 and plan.has_subscription:
            return await self._reserve(child_id, operation, key, cost)

        return Charge(mode="none", operation=str(operation), key=key)

    async def _consume_quota(
        self, child_id: str | None, operation: Operation, key: str, quota: Quota
    ) -> Charge | None:
        result = await self.entitlements.call(
            "consume_free_quota",
            target_child=child_id,
            operation_name=str(operation),
            request_key=key,
            backend_accepts_local=self.entitlements.accepts_local,
        )
        status = result.get("status")
        if status == "consumed":
            return Charge(mode="quota", operation=str(operation), key=key)
        if status == "completed":
            return Charge(mode="quota", operation=str(operation), key=key,
                          replay_ref=result.get("result_ref"), replayed=True)
        if status == "in_progress":
            raise RequestInProgressError()
        if status == "released":
            raise IdempotencyKeyReusedError()
        if status == "free_quota_reached":
            raise FreeQuotaReachedError(
                quota_message(quota),
                details={
                    "operation": str(operation),
                    "allowance": quota.allowance,
                    "window_days": quota.window_days,
                    "scope": quota.scope,
                    "resets_at": result.get("resets_at"),
                },
            )
        if status == "not_your_child":
            raise AuthorizationError()
        # no_quota: the plan changed between reading the catalogue and now.
        return None

    async def _reserve(
        self, child_id: str | None, operation: Operation, key: str, cost: int
    ) -> Charge:
        result = await self.entitlements.call(
            "reserve_credits",
            target_child=child_id,
            operation_name=str(operation),
            request_key=key,
            backend_accepts_local=self.entitlements.accepts_local,
        )
        status = result.get("status")
        if status == "reserved":
            return Charge(mode="credits", operation=str(operation), key=key, cost=int(result.get("cost", cost)))
        if status == "captured":
            return Charge(mode="credits", operation=str(operation), key=key,
                          replay_ref=result.get("result_ref"), replayed=True)
        if status == "in_progress":
            raise RequestInProgressError()
        if status == "released":
            raise IdempotencyKeyReusedError()
        if status == "insufficient_credits":
            raise InsufficientCreditsError(details={
                "operation": str(operation),
                "cost": result.get("cost", cost),
                "balance": result.get("balance", 0),
            })
        if status == "child_paused":
            raise ChildPausedError(details={"child_id": child_id})
        if status == "not_your_child":
            raise AuthorizationError()
        # no_credits: the subscription ended between the plan check and now.
        plan = await self.entitlements.current()
        raise InsufficientCreditsError(details={"operation": str(operation), "cost": cost,
                                                "balance": 0, "plan": plan.plan.plan})

    # -- Finish --------------------------------------------------------------

    async def finish(self, charge: Charge, result_ref: str | None) -> None:
        """The work succeeded. A failure to record that is logged, not raised:
        the child has their result, and a stuck reservation shows as pending."""
        try:
            if charge.mode == "credits":
                await self.entitlements.call(
                    "capture_credits", request_key=charge.key, result_reference=result_ref
                )
            elif charge.mode == "quota":
                await self.entitlements.call(
                    "complete_free_quota", request_key=charge.key, result_reference=result_ref
                )
        except Exception:
            logger.exception("could not record the outcome of %s", charge.operation)

    async def undo(self, charge: Charge, reason: str) -> None:
        """The work failed: give the credits or the quota use back."""
        try:
            if charge.mode == "credits":
                await self.entitlements.call(
                    "release_credits", request_key=charge.key, release_reason=reason
                )
            elif charge.mode == "quota":
                await self.entitlements.call("release_free_quota", request_key=charge.key)
        except Exception:
            logger.exception("could not give back %s", charge.operation)

    # -- Usage log -----------------------------------------------------------

    async def log_usage(
        self,
        *,
        operation: str,
        child_id: str | None,
        key: str | None,
        calls: list[Any],
        duration_ms: int,
        error: BaseException | None,
    ) -> None:
        """One ai_usage_logs row per metered operation, with the model calls it
        made summed. Never shown in the app; never allowed to fail a request."""
        try:
            prompt = sum(getattr(c, "prompt_tokens", 0) or 0 for c in calls)
            completion = sum(getattr(c, "completion_tokens", 0) or 0 for c in calls)
            await self.context.supabase.as_service().insert("ai_usage_logs", {
                "parent_id": self.context.user.id,
                "child_id": child_id,
                "operation": operation,
                "model": calls[-1].model if calls else None,
                "prompt_tokens": prompt,
                "completion_tokens": completion,
                "total_tokens": prompt + completion,
                "duration_ms": duration_ms,
                "outcome": _outcome(error),
                "idempotency_key": key,
            })
        except Exception:
            logger.warning("could not write ai_usage_logs", exc_info=True)


class FeatureGate:
    """What a feature endpoint receives: the checks, in order, and the meter.

        gate.check(child_id, feature)            owned → active → plan
        gate.run(child_id, feature, operation,   … then quota or credits,
                 work=…, result_ref=…, replay=…)   around the work
    """

    def __init__(self, context: ServiceContext, idempotency_key: str | None) -> None:
        self.context = context
        self.entitlements = EntitlementService(context)
        self.credits = CreditService(self.entitlements)
        self._key = idempotency_key

    def require_key(self) -> str:
        """The Idempotency-Key header, which must be a UUID."""
        raw = (self._key or "").strip()
        try:
            return str(uuid.UUID(raw))
        except ValueError:
            raise IdempotencyKeyError(details={"header": "Idempotency-Key"}) from None

    async def check(self, child_id: str, feature: Feature) -> Entitlements:
        return await self.entitlements.guard(child_id, feature)

    async def run(
        self,
        *,
        child_id: str,
        feature: Feature,
        operation: Operation,
        work: Callable[[], Awaitable[T]],
        result_ref: Callable[[T], str | None],
        replay: Callable[[str], Awaitable[T]],
    ) -> T:
        key = self.require_key()
        plan = await self.check(child_id, feature)
        charge = await self.credits.begin(
            child_id=child_id, operation=operation, key=key, plan=plan
        )

        if charge.replayed:
            if not charge.replay_ref:
                raise AlreadyProcessedError()
            return await replay(charge.replay_ref)

        return await self.metered(charge, child_id=child_id, work=work, result_ref=result_ref)

    async def metered(
        self,
        charge: Charge,
        *,
        child_id: str | None,
        work: Callable[[], Awaitable[T]],
        result_ref: Callable[[T], str | None] = lambda _: None,
    ) -> T:
        calls: list[Any] = []
        token = usage_recorder.set(calls)
        started = time.monotonic()
        error: BaseException | None = None
        try:
            result = await work()
        except BaseException as exc:
            error = exc
            await self.credits.undo(charge, reason=str(getattr(exc, "code", type(exc).__name__)))
            raise
        finally:
            usage_recorder.reset(token)
            # Nothing metered and no model called (a cached summary): no row.
            if calls or charge.mode != "none":
                await self.credits.log_usage(
                    operation=charge.operation, child_id=child_id, key=charge.key, calls=calls,
                    duration_ms=int((time.monotonic() - started) * 1000), error=error,
                )

        await self.credits.finish(charge, result_ref(result))
        return result


def feature_gate(
    request: Request,
    user: CurrentUser = Depends(current_user),
    idempotency_key: str | None = Header(
        default=None,
        alias="Idempotency-Key",
        description="A new UUID per user action. Required on metered endpoints; "
                    "a retry with the same key is never charged twice.",
    ),
) -> FeatureGate:
    """The guard every feature endpoint depends on."""
    return FeatureGate(service_context(request, user), idempotency_key)


def ref(kind: str, value: str | None) -> str | None:
    """A result_ref: what a finished action produced, e.g. "story:<uuid>"."""
    return f"{kind}:{value}" if value else None


def ref_id(result_ref: str, kind: str) -> str:
    """The id inside a result_ref of the expected kind."""
    prefix = f"{kind}:"
    if not result_ref.startswith(prefix):
        raise AlreadyProcessedError()
    return result_ref[len(prefix):]


async def no_replay(_: str) -> Any:
    """For an action whose result cannot be rebuilt (a game round's options are
    not stored): the retry is refused rather than run again for free."""
    raise AlreadyProcessedError()
