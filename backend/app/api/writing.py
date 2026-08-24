"""مصحح الكتابة — Arabic writing corrector.

Contract is fixed here in Phase 6 so the iOS client can be built against it.
The implementation lands in Phase 8, wrapping the existing `src/spell_checker.py`.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends
from pydantic import Field

from app.core.errors import NotImplementedYetError
from app.core.security import CurrentUser, current_user
from app.models import AneesModel, ChildScopedRequest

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
    original_text: str
    corrected_text: str
    errors: list[WritingError] = []
    score: int = Field(ge=0, le=100)
    feedback: str = ""


@router.post("/check", response_model=WritingCheckResponse, summary="Correct Arabic writing")
async def check_writing(
    payload: WritingCheckRequest,
    user: CurrentUser = Depends(current_user),
) -> WritingCheckResponse:
    raise NotImplementedYetError()
