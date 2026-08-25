"""مصحح الكتابة — Arabic writing corrector."""

from __future__ import annotations

from fastapi import APIRouter, Depends, Request
from pydantic import Field

from app.core.security import CurrentUser, current_user
from app.models import AneesModel, ChildScopedRequest
from app.services.base import service_context
from app.services.writing_service import WritingService

router = APIRouter(prefix="/writing", tags=["writing"])


class WritingCheckRequest(ChildScopedRequest):
    text: str = Field(min_length=1, max_length=2000)


class WritingError(AneesModel):
    """One correction.

    Field names follow the build spec's API contract (`word`/`correction`),
    which differs from what `src/spell_checker.py` returns internally
    (`wrong`/`correct`). Phase 8's service layer translates between them — the
    published API should not leak an internal field name, and the existing
    Python should not be edited just to match one.
    """

    word: str
    correction: str
    explanation: str = ""


class WritingCheckResponse(AneesModel):
    """What the child sees back.

    No score. `spell_checker.py` returns a feedback line and a list of errors
    and nothing else, and a percentage on top of a child's sentence is a
    judgement it never makes. The stored attempt still carries a score, which
    is what لوحة الأهل averages and the تحسن في الكتابة achievement reads.

    No rewritten sentence either. `corrected_text` was assembled here by applying
    the corrections back onto the child's text; the corrector returns no such
    field, and handing a child the finished sentence invites copying it instead
    of reading why each word changed. It is still stored on the attempt.
    """

    original_text: str
    errors: list[WritingError] = []
    feedback: str = ""


@router.post("/check", response_model=WritingCheckResponse, summary="Correct Arabic writing")
async def check_writing(
    request: Request,
    payload: WritingCheckRequest,
    user: CurrentUser = Depends(current_user),
) -> WritingCheckResponse:
    """Corrects a child's sentence and records the attempt.

    Ownership of `child_id` is checked inside the service before anything else
    happens — it arrives from the client and is untrusted.
    """
    service = WritingService(service_context(request, user))
    result = await service.check(payload.child_id, payload.text)

    return WritingCheckResponse(
        original_text=result.original_text,
        errors=[
            WritingError(
                word=item.word,
                correction=item.correction,
                explanation=item.explanation,
            )
            for item in result.errors
        ],
        feedback=result.feedback,
    )
