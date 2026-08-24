"""محسن النطق — pronunciation.

Contract fixed in Phase 6; implemented in Phase 9 by extracting the wav2vec2
pipeline currently living in `notebooks/improve_pronounciation.ipynb`.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends, File, Form, UploadFile
from pydantic import Field

from app.core.errors import NotImplementedYetError
from app.core.security import CurrentUser, current_user
from app.models import AneesModel

router = APIRouter(prefix="/pronunciation", tags=["pronunciation"])

# The 28 letters the reference dataset covers.
ARABIC_LETTERS = list("ابتثجحخدذرزسشصضطظعغفقكلمنهوي")


class LetterReference(AneesModel):
    letter: str
    audio_url: str


class PronunciationResult(AneesModel):
    target_letter: str
    predicted_letter: str | None
    score: int = Field(ge=0, le=100)
    is_correct: bool
    feedback: str


@router.get("/letters", response_model=list[str], summary="Practisable letters")
async def letters(user: CurrentUser = Depends(current_user)) -> list[str]:
    """Static list, so it needs no model loaded and answers instantly."""
    return ARABIC_LETTERS


@router.get("/reference/{letter}", response_model=LetterReference, summary="Example pronunciation")
async def reference(
    letter: str,
    user: CurrentUser = Depends(current_user),
) -> LetterReference:
    raise NotImplementedYetError()


@router.post("/evaluate", response_model=PronunciationResult, summary="Score a recording")
async def evaluate(
    child_id: str = Form(...),
    target_letter: str = Form(...),
    audio: UploadFile = File(...),
    user: CurrentUser = Depends(current_user),
) -> PronunciationResult:
    """Multipart rather than JSON: base64-encoding audio inflates it by a third
    and forces the whole clip into memory as a string before decoding."""
    raise NotImplementedYetError()
