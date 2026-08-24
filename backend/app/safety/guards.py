"""Input and output safety checks.

Where these sit in the request path, per the build spec:

    iOS → auth → input validation → child-safety input check
        → AI
        → output validation → child-safety output check → response

`ai_service` runs both automatically, so an endpoint cannot skip one by
forgetting to call it.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass, field

from app.safety import policy

logger = logging.getLogger(__name__)


@dataclass(frozen=True, slots=True)
class SafetyVerdict:
    allowed: bool
    reasons: list[str] = field(default_factory=list)

    @property
    def blocked(self) -> bool:
        return not self.allowed


ALLOWED = SafetyVerdict(allowed=True)


def _blocked(*reasons: str) -> SafetyVerdict:
    return SafetyVerdict(allowed=False, reasons=list(reasons))


# ---------------------------------------------------------------------------
# Input
# ---------------------------------------------------------------------------


def check_child_input(text: str, *, max_length: int = 2000) -> SafetyVerdict:
    """Screens text a child submitted before it reaches a model.

    Length is checked first and cheaply: an enormous input is both a cost
    problem and the usual vehicle for burying an injection far enough down that
    a human reviewer skims past it.
    """
    stripped = text.strip()

    if not stripped:
        return _blocked("empty")
    if len(stripped) > max_length:
        return _blocked("too_long")

    for pattern in policy.INJECTION_PATTERNS:
        if pattern.search(stripped):
            # Logged without the text itself — it is a child's writing, and the
            # pattern name is what a reviewer needs.
            logger.info("input blocked: injection pattern %s", pattern.pattern[:40])
            return _blocked("prompt_injection")

    lowered = stripped.lower()
    for term in policy.UNSAFE_TERMS_AR + policy.UNSAFE_TERMS_EN:
        if term in lowered:
            logger.info("input blocked: unsafe term")
            return _blocked("unsafe_content")

    return ALLOWED


# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------


def check_model_output(
    text: str,
    *,
    require_arabic: bool = True,
    minimum_arabic_ratio: float = 0.6,
) -> SafetyVerdict:
    """Screens model output before a child sees it.

    Every failure here is fatal to the response rather than something to patch
    up. Redacting a URL out of an otherwise-fine story would leave text that
    still reflects whatever made the model produce a link — the safe move is to
    discard and retry.
    """
    if not text.strip():
        return _blocked("empty")

    lowered = text.lower()

    for term in policy.UNSAFE_TERMS_AR + policy.UNSAFE_TERMS_EN:
        if term in lowered:
            logger.warning("output blocked: unsafe term")
            return _blocked("unsafe_content")

    # Contact details are checked before URLs: an email address contains a
    # domain, so the URL pattern would match it first and report the less
    # specific reason. Both block, but the reason is what a reviewer reads.
    if policy.EMAIL_PATTERN.search(text) or policy.PHONE_PATTERN.search(text):
        logger.warning("output blocked: contains contact details")
        return _blocked("contains_contact_details")

    if policy.URL_PATTERN.search(text):
        logger.warning("output blocked: contains a link")
        return _blocked("contains_url")

    for pattern in policy.INJECTION_PATTERNS:
        if pattern.search(text):
            # The model echoing injection phrasing back means the attempt got
            # through far enough to shape the response.
            logger.warning("output blocked: echoes injection phrasing")
            return _blocked("injection_echo")

    if require_arabic and policy.arabic_ratio(text) < minimum_arabic_ratio:
        # A child learning Arabic cannot use an English answer. Treated as a
        # failure rather than a warning because the response is useless to them.
        logger.warning("output blocked: not Arabic enough")
        return _blocked("not_arabic")

    return ALLOWED
