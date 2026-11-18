"""محسن النطق — pronunciation practice."""

from __future__ import annotations

from fastapi import APIRouter, Depends, File, Form, Request, UploadFile
from pydantic import Field

from app.core.security import CurrentUser, current_user
from app.ml.pronunciation import ARABIC_LETTERS
from app.models import AneesModel
from app.services.base import service_context
from app.services.credit_service import FeatureGate, feature_gate, no_replay, ref, ref_id
from app.services.entitlement_service import Feature, Operation
from app.services.pronunciation_service import PronunciationService

router = APIRouter(prefix="/pronunciation", tags=["pronunciation"])


class LetterReference(AneesModel):
    """How the client should play the example pronunciation.

    Two sources, because the curated recordings are gated on a licensing
    decision that has not been made (see
    scripts/build-pronunciation-references.py). Until then the client speaks the
    letter with an on-device `ar-SA` voice, which needs no assets and no
    permission from anyone.
    """

    letter: str
    #: "recording" when a curated clip exists, "device_tts" otherwise.
    source: str
    audio_url: str | None = None
    #: Text for the client to speak when `source` is "device_tts". Vowelled so
    #: the synthesiser says the letter's sound rather than its alphabet name.
    speech_text: str | None = None


class PronunciationResult(AneesModel):
    target_letter: str
    predicted_letter: str | None
    score: int = Field(ge=0, le=100)
    is_correct: bool
    message: str
    hint: str


@router.get("/letters", response_model=list[str], summary="Practisable letters")
async def letters(user: CurrentUser = Depends(current_user)) -> list[str]:
    """Static, so it answers instantly and needs no model loaded."""
    return ARABIC_LETTERS


@router.get(
    "/reference/{letter}",
    response_model=LetterReference,
    summary="Example pronunciation",
)
async def reference(
    request: Request,
    letter: str,
    user: CurrentUser = Depends(current_user),
) -> LetterReference:
    from app.core.errors import ValidationError

    if letter not in ARABIC_LETTERS:
        raise ValidationError("هذا الحرف غير متاح للتدريب", code="unknown_letter")

    stored = getattr(request.app.state, "pronunciation_assets", None)
    if stored:
        return LetterReference(
            letter=letter, source="recording", audio_url=f"{stored}/{letter}.wav"
        )

    # A fatḥa is added so the synthesiser produces the letter's *sound* ("ba")
    # rather than reading its name ("bāʾ"). A child imitating the alphabet name
    # learns the wrong thing.
    return LetterReference(
        letter=letter, source="device_tts", speech_text=f"{letter}\u064e"
    )


@router.post("/evaluate", response_model=PronunciationResult, summary="Score a recording")
async def evaluate(
    request: Request,
    child_id: str = Form(...),
    target_letter: str = Form(...),
    audio: UploadFile = File(...),
    user: CurrentUser = Depends(current_user),
    gate: FeatureGate = Depends(feature_gate),
) -> PronunciationResult:
    """Scores a recording of a single letter.

    Multipart rather than JSON: base64 inflates audio by a third and forces the
    whole clip through memory as a string before it can be decoded.
    """
    service = PronunciationService(
        service_context(request, user), request.app.state.pronunciation
    )
    audio_bytes = await audio.read()
    feedback = await gate.run(
        child_id=child_id,
        feature=Feature.PRONUNCIATION,
        operation=Operation.PRONUNCIATION_ANALYSIS,
        work=lambda: service.evaluate(child_id, target_letter, audio_bytes),
        result_ref=lambda f: ref("pronunciation_attempt", f.attempt_id),
        replay=lambda r: service.replay(child_id, ref_id(r, "pronunciation_attempt")),
    )
    result = feedback.result

    return PronunciationResult(
        target_letter=result.target_letter,
        predicted_letter=(
            None if result.predicted_letter == "Unknown" else result.predicted_letter
        ),
        score=result.score,
        is_correct=result.is_correct,
        message=feedback.message,
        hint=feedback.hint,
    )
