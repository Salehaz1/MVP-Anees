"""مقيم الخط — handwriting evaluation.

Contract fixed in Phase 6; implemented in Phase 10 by adapting
`Handwriting Enhancer/evaluator.py` and its trained model.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends, File, Form, UploadFile
from pydantic import Field

from app.core.errors import NotImplementedYetError
from app.core.security import CurrentUser, current_user
from app.models import AneesModel

router = APIRouter(prefix="/handwriting", tags=["handwriting"])


class HandwritingResult(AneesModel):
    target_letter: str
    score: int = Field(ge=0, le=100)
    grade: str
    feedback: str
    # Per-metric detail (shape similarity, alignment, spacing, baseline). Left
    # open because the evaluator's metric set is still changing.
    metrics: dict[str, float] = {}


@router.post("/evaluate", response_model=HandwritingResult, summary="Score handwriting")
async def evaluate(
    child_id: str = Form(...),
    target_letter: str = Form(...),
    image: UploadFile = File(...),
    user: CurrentUser = Depends(current_user),
) -> HandwritingResult:
    raise NotImplementedYetError()
