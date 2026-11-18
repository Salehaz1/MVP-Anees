"""Application errors and their HTTP mapping.

Every error a client can see carries an Arabic message, because every client is
the Anees iOS app and every reader is a parent or a child. English text leaking
into the UI is a visible defect.

Internal detail — stack traces, database messages, provider responses — is
deliberately kept out of the payload. It goes to the logs instead.
"""

from __future__ import annotations

from typing import Any

from fastapi import Request, status
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse


class AneesError(Exception):
    """Base class for errors the API raises on purpose.

    ``code`` is a stable machine-readable string the iOS client switches on.
    ``message`` is Arabic prose shown to the user. The two are separate so
    wording can change without breaking client behaviour.
    """

    status_code: int = status.HTTP_500_INTERNAL_SERVER_ERROR
    code: str = "internal_error"
    message: str = "حدث خطأ غير متوقع. حاول مرة أخرى"

    def __init__(
        self,
        message: str | None = None,
        *,
        code: str | None = None,
        details: dict[str, Any] | None = None,
    ) -> None:
        self.message = message or self.message
        self.code = code or self.code
        self.details = details or {}
        super().__init__(self.message)

    def to_payload(self) -> dict[str, Any]:
        payload: dict[str, Any] = {"code": self.code, "message": self.message}
        if self.details:
            payload["details"] = self.details
        return payload


class AuthenticationError(AneesError):
    """No usable credentials. The client should sign in again."""

    status_code = status.HTTP_401_UNAUTHORIZED
    code = "unauthenticated"
    message = "انتهت الجلسة. الرجاء تسجيل الدخول مرة أخرى"


class AuthorizationError(AneesError):
    """Authenticated, but reaching for someone else's data.

    Raised whenever a parent references a child that is not theirs. The message
    is deliberately vague — confirming that a given child id exists would leak
    information about other families.
    """

    status_code = status.HTTP_403_FORBIDDEN
    code = "forbidden"
    message = "لا تملك صلاحية الوصول إلى هذا المحتوى"


class NotFoundError(AneesError):
    status_code = status.HTTP_404_NOT_FOUND
    code = "not_found"
    message = "لم نتمكن من العثور على المطلوب"


class ValidationError(AneesError):
    status_code = status.HTTP_422_UNPROCESSABLE_CONTENT
    code = "invalid_input"
    message = "البيانات المُرسلة غير صحيحة"


class RateLimitError(AneesError):
    """*This caller* is going too fast. The message asks them to slow down."""

    status_code = status.HTTP_429_TOO_MANY_REQUESTS
    code = "rate_limited"
    message = "محاولات كثيرة. انتظر قليلًا ثم حاول مرة أخرى"


class ProviderBusyError(RateLimitError):
    """The AI provider throttled *us* — the child did nothing wrong.

    A subclass of `RateLimitError` so the no-retry handling in
    `AIService._call_with_retries` still applies: retrying into a 429 is what
    turns being throttled into being blocked. Only the message differs, and that
    difference is the point. Telling a child who wrote one sentence "محاولات
    كثيرة" blames them for a shared quota they cannot see and cannot act on;
    the honest reading is that the service is busy.
    """

    code = "ai_provider_busy"
    message = "الخدمة مشغولة الآن. حاول بعد قليل"


class UpstreamError(AneesError):
    """A dependency failed — Supabase, or the AI provider.

    Reported as 503 rather than 500: the request was valid and retrying later
    may well work, which is different from a bug in our own code.
    """

    status_code = status.HTTP_503_SERVICE_UNAVAILABLE
    code = "upstream_unavailable"
    message = "الخدمة غير متاحة مؤقتًا. حاول بعد قليل"


class AIUnavailableError(UpstreamError):
    code = "ai_unavailable"
    message = "أنيس مشغول قليلًا. حاول مرة أخرى بعد لحظات"


class NotImplementedYetError(AneesError):
    """A route that exists but whose phase has not landed.

    Distinct from 404 on purpose: the endpoint is real and its contract is
    fixed, it simply has no implementation yet. A client seeing 501 knows to
    wait for a server release, not to fix its URL.
    """

    status_code = status.HTTP_501_NOT_IMPLEMENTED
    code = "not_implemented"
    message = "هذه الميزة قيد التطوير"


# ---------------------------------------------------------------------------
# Handlers
# ---------------------------------------------------------------------------


async def anees_error_handler(_: Request, exc: Exception) -> JSONResponse:
    assert isinstance(exc, AneesError)
    return JSONResponse(status_code=exc.status_code, content=exc.to_payload())


async def validation_error_handler(_: Request, exc: Exception) -> JSONResponse:
    """Rewrites FastAPI's validation errors into the app's own shape.

    FastAPI's default 422 body is a list of pydantic error dicts — useful to a
    developer, meaningless to a parent. The field paths are kept under
    ``details`` for debugging while the user-facing ``message`` stays Arabic.
    """
    assert isinstance(exc, RequestValidationError)
    fields = [
        ".".join(str(part) for part in error.get("loc", []) if part != "body")
        for error in exc.errors()
    ]
    error = ValidationError(details={"fields": [f for f in fields if f]})
    return JSONResponse(status_code=error.status_code, content=error.to_payload())


async def unhandled_error_handler(_: Request, exc: Exception) -> JSONResponse:
    """Last resort.

    Returns the generic Arabic message and nothing else. An unhandled exception
    means we do not know what went wrong, and guessing in the response body
    risks leaking internals to the client.
    """
    return JSONResponse(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
        content=AneesError().to_payload(),
    )
