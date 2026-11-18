"""The single gateway to the model.

Every AI call in Anees goes through here. The build spec requires it, and the
reason is concrete: timeouts, retries, rate limiting, input screening, output
screening, and structured-output validation each have to happen on *every* call.
Spread the provider call across six feature services and each of those has to
reimplement all six concerns — and the one that forgets the output safety check
is the one that shows a child something it should not have.

The pipeline, in order:

    rate limit
      → input safety
        → provider (with timeout, retried on transient failure)
          → output safety
            → structured parse and schema validation
              → grounding, by the caller

Anything that fails is discarded rather than repaired. Patching up a response
that failed a safety check leaves text still shaped by whatever caused the
failure.
"""

from __future__ import annotations

import asyncio
from contextvars import ContextVar
import json
import logging
import re
import time
from dataclasses import dataclass
from typing import TypeVar

from pydantic import BaseModel, ValidationError as PydanticValidationError

from app.ai.provider import CompletionRequest, CompletionResponse, LLMProvider
from app.core.errors import AIUnavailableError, RateLimitError, ValidationError
from app.core.ratelimit import TokenBucketLimiter
from app.safety import SafetyVerdict, check_child_input, check_model_output

# Collects every successful model call made while it is set. The credit service
# sets it around a metered operation and writes ai_usage_logs from it, so this
# module never needs to know about plans, credits or children.
usage_recorder: ContextVar[list["AIOutcome"] | None] = ContextVar("usage_recorder", default=None)

logger = logging.getLogger(__name__)

TModel = TypeVar("TModel", bound=BaseModel)

# Models wrap JSON in prose or fences even when asked not to. Recovering the
# object is cheaper and more reliable than another round-trip.
_FENCE = re.compile(r"```(?:json)?\s*(.*?)```", re.DOTALL)


@dataclass(frozen=True, slots=True)
class AIOutcome:
    """What a call produced, plus what it cost.

    Token counts are returned rather than only logged so callers can attribute
    spend per feature, which is how the expensive module gets found before the
    bill arrives.
    """

    text: str
    model: str
    attempts: int
    duration_ms: int
    prompt_tokens: int = 0
    completion_tokens: int = 0


class AIService:
    """Orchestrates model calls. Feature services depend on this, not a provider."""

    def __init__(
        self,
        provider: LLMProvider,
        *,
        timeout_seconds: float = 30.0,
        max_attempts: int = 3,
        limiter: TokenBucketLimiter | None = None,
        backoff_base: float = 0.5,
    ) -> None:
        self._provider = provider
        self._timeout = timeout_seconds
        self._max_attempts = max_attempts
        # 20/min sustained with a burst of 8: a child moving briskly through
        # game questions bursts, but nothing legitimate sustains that rate.
        self._limiter = limiter or TokenBucketLimiter(rate_per_minute=20, burst=8)
        self._backoff_base = backoff_base

    # -- Public API ----------------------------------------------------------

    async def complete_text(
        self,
        *,
        system: str,
        user_content: str,
        actor_key: str,
        temperature: float = 0.3,
        max_tokens: int = 2000,
        screen_input: bool = True,
        require_arabic: bool = True,
    ) -> AIOutcome:
        """A free-text call, screened both ways."""
        self._enforce_rate_limit(actor_key)

        if screen_input:
            self._enforce_input_safety(user_content)

        outcome = await self._call_with_retries(
            CompletionRequest(
                system=system,
                user=user_content,
                temperature=temperature,
                max_tokens=max_tokens,
            )
        )

        self._enforce_output_safety(outcome.text, require_arabic=require_arabic)
        return outcome

    async def complete_structured(
        self,
        schema: type[TModel],
        *,
        system: str,
        user_content: str,
        actor_key: str,
        temperature: float = 0.0,
        max_tokens: int = 2000,
        screen_input: bool = True,
        require_arabic: bool = True,
    ) -> tuple[TModel, AIOutcome]:
        """A call whose response must satisfy `schema`.

        This is the strongest defence the app has against prompt injection, and
        it is worth being explicit about why. Detecting an injection in the input
        is best-effort — phrasings are unbounded. But an injection only matters
        if it changes what the model does, and a model that has been redirected
        stops emitting the exact JSON shape the schema demands. The response then
        fails validation and is thrown away, whether or not anyone recognised the
        attack going in.

        Temperature defaults to 0: structured extraction has a right answer, and
        sampling variance only produces malformed JSON.
        """
        self._enforce_rate_limit(actor_key)

        if screen_input:
            self._enforce_input_safety(user_content)

        last_error: str | None = None

        for attempt in range(1, self._max_attempts + 1):
            outcome = await self._call_with_retries(
                CompletionRequest(
                    system=system,
                    user=user_content,
                    temperature=temperature,
                    max_tokens=max_tokens,
                    json_mode=True,
                )
            )

            # The Arabic check is deliberately *not* applied to the raw
            # response here. A JSON envelope is Latin by construction — keys
            # like "overall_feedback" and "errors" are part of the contract —
            # so measuring the script ratio over the serialised form rejects
            # every well-formed structured response. Content checks (unsafe
            # terms, links, contact details, injection echo) still apply to the
            # raw text, and the Arabic requirement is enforced below against the
            # human-readable values once they have been parsed out.
            self._enforce_output_safety(outcome.text, require_arabic=False)

            try:
                payload = self._extract_json(outcome.text)
                validated = schema.model_validate(payload)
            except (ValueError, PydanticValidationError) as exc:
                last_error = type(exc).__name__
                logger.info(
                    "structured response failed validation (attempt %s/%s): %s",
                    attempt, self._max_attempts, last_error,
                )
                continue

            if require_arabic:
                prose = self._prose_of(validated)
                if prose:
                    self._enforce_output_safety(prose, require_arabic=True)

            return validated, outcome

        # Every attempt produced something unusable. Returning a partial object
        # would push malformed data into the database and onto a child's screen.
        logger.warning("structured output unusable after %s attempts", self._max_attempts)
        raise AIUnavailableError(code="ai_invalid_response")

    # -- Pipeline stages -----------------------------------------------------

    def _enforce_rate_limit(self, actor_key: str) -> None:
        if not self._limiter.allow(actor_key):
            logger.info("rate limit hit")
            raise RateLimitError()

    def _enforce_input_safety(self, text: str) -> None:
        verdict = check_child_input(text)
        if verdict.blocked:
            raise self._input_error(verdict)

    def _enforce_output_safety(self, text: str, *, require_arabic: bool) -> None:
        verdict = check_model_output(text, require_arabic=require_arabic)
        if verdict.blocked:
            # Never surfaced to the child as "the AI said something unsafe" —
            # that invites them to find out what. It reads as a transient hiccup.
            logger.warning("model output rejected: %s", ",".join(verdict.reasons))
            raise AIUnavailableError(code="ai_unsafe_output")

    @staticmethod
    def _input_error(verdict: SafetyVerdict) -> Exception:
        reason = verdict.reasons[0] if verdict.reasons else "invalid"
        messages = {
            "empty": "الرجاء كتابة نص أولًا",
            "too_long": "النص طويل جدًا. جرّب نصًا أقصر",
            "prompt_injection": "لم نفهم هذا الطلب. جرّب كتابة جملة عادية",
            "unsafe_content": "هذا المحتوى غير مناسب. جرّب شيئًا آخر",
        }
        return ValidationError(
            messages.get(reason, "النص غير صالح"), code=f"input_{reason}"
        )

    async def _call_with_retries(self, request: CompletionRequest) -> AIOutcome:
        """Calls the provider, retrying transient failures with backoff.

        Only `AIUnavailableError` is retried. A rate-limit response is *not*:
        retrying immediately is what turns being throttled into being blocked.
        """
        started = time.monotonic()
        last: Exception | None = None

        for attempt in range(1, self._max_attempts + 1):
            try:
                response: CompletionResponse = await asyncio.wait_for(
                    self._provider.complete(request, timeout=self._timeout),
                    timeout=self._timeout + 1,
                )
                outcome = AIOutcome(
                    text=response.text,
                    model=response.model,
                    attempts=attempt,
                    duration_ms=int((time.monotonic() - started) * 1000),
                    prompt_tokens=response.prompt_tokens,
                    completion_tokens=response.completion_tokens,
                )
                recorder = usage_recorder.get()
                if recorder is not None:
                    recorder.append(outcome)
                return outcome
            except RateLimitError:
                raise
            except (AIUnavailableError, asyncio.TimeoutError) as exc:
                last = exc if isinstance(exc, Exception) else AIUnavailableError()
                if attempt < self._max_attempts:
                    # Exponential backoff. Retrying instantly against a struggling
                    # provider adds load to the thing that is already failing.
                    await asyncio.sleep(self._backoff_base * (2 ** (attempt - 1)))

        logger.warning("provider failed after %s attempts", self._max_attempts)
        raise AIUnavailableError() from last

    @staticmethod
    def _prose_of(model: BaseModel) -> str:
        """Concatenates every string a child could actually read.

        Walks the validated model rather than the raw JSON so that field names,
        enum values, and identifiers are excluded — only the human-facing text
        is measured for the Arabic requirement.
        """
        collected: list[str] = []

        def walk(value: object) -> None:
            if isinstance(value, str):
                collected.append(value)
            elif isinstance(value, dict):
                for item in value.values():
                    walk(item)
            elif isinstance(value, (list, tuple)):
                for item in value:
                    walk(item)

        walk(model.model_dump())
        return " ".join(collected)

    @staticmethod
    def _extract_json(text: str) -> object:
        """Pulls a JSON object out of a model response.

        Tries the whole string, then a fenced block, then the outermost braces.
        Models add "Here is the JSON:" preambles even under an explicit
        instruction not to.
        """
        candidate = text.strip()
        if not candidate:
            raise ValueError("empty response")

        try:
            return json.loads(candidate)
        except json.JSONDecodeError:
            pass

        fenced = _FENCE.search(candidate)
        if fenced:
            try:
                return json.loads(fenced.group(1).strip())
            except json.JSONDecodeError:
                pass

        start = candidate.find("{")
        end = candidate.rfind("}")
        if start != -1 and end > start:
            return json.loads(candidate[start : end + 1])

        raise ValueError("no JSON object found")
