"""مقيم الخط — handwriting evaluation."""

from __future__ import annotations

from fastapi import APIRouter, Depends, File, Form, Request, UploadFile
from pydantic import Field

from app.core.errors import ValidationError
from app.core.security import CurrentUser, current_user
from app.models import AneesModel
from app.services.base import service_context
from app.services.credit_service import FeatureGate, feature_gate, no_replay, ref, ref_id
from app.services.entitlement_service import Feature, Operation
from app.services.handwriting_service import HandwritingService

router = APIRouter(prefix="/handwriting", tags=["handwriting"])


class HandwritingResult(AneesModel):
    target_letter: str
    predicted_letter: str
    score: int = Field(ge=0, le=100)
    grade: str
    message: str
    hint: str
    #: The model's next-best readings, so the UI can show what it nearly saw.
    alternatives: list[str] = []


@router.get("/letters", response_model=list[str], summary="Practisable letters")
async def letters(
    request: Request,
    user: CurrentUser = Depends(current_user),
) -> list[str]:
    """The 29 classes the trained model covers — 28 letters plus hamza.

    Read from the loaded model rather than hardcoded, so the list cannot claim a
    letter the weights do not know.
    """
    model = request.app.state.handwriting
    if not model.is_ready:
        from app.core.errors import UpstreamError

        raise UpstreamError(
            "تمرين الخط غير متاح حاليًا", code="handwriting_model_unavailable"
        )
    return model.letters


@router.post("/evaluate", response_model=HandwritingResult, summary="Score handwriting")
async def evaluate(
    request: Request,
    child_id: str = Form(...),
    target_letter: str = Form(...),
    image: UploadFile = File(...),
    user: CurrentUser = Depends(current_user),
    gate: FeatureGate = Depends(feature_gate),
) -> HandwritingResult:
    """Scores a photograph of one handwritten letter.

    The image must be JPEG or PNG. iOS captures HEIC by default and OpenCV
    cannot decode it, so the client converts before upload — see
    docs/handwriting.md.
    """
    service = HandwritingService(
        service_context(request, user), request.app.state.handwriting
    )
    image_bytes = await image.read()
    feedback = await gate.run(
        child_id=child_id,
        feature=Feature.HANDWRITING,
        operation=Operation.HANDWRITING_EVALUATION,
        work=lambda: service.evaluate(child_id, target_letter, image_bytes),
        result_ref=lambda f: ref("handwriting_attempt", f.attempt_id),
        replay=lambda r: service.replay(child_id, ref_id(r, "handwriting_attempt")),
    )
    result = feedback.result

    return HandwritingResult(
        target_letter=result.target_letter,
        predicted_letter=result.predicted_letter,
        score=result.score,
        grade=result.tier,
        message=feedback.message,
        hint=feedback.hint,
        alternatives=[letter for letter, _ in result.top_alternatives],
    )
