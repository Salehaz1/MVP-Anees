"""مقيم الخط — handwriting evaluation.

Wraps `app/ml/handwriting.py`: ownership, decoding, scoring off the event loop,
feedback, and persistence.

The feedback reuses the pedagogical knowledge already in
`Handwriting Enhancer/evaluator.py` — `LETTER_DOTS` (what dots each letter
takes) and `CONFUSION_GROUPS` (which letters share a skeleton). That pairing is
the useful part: when a child writes ب and the model reads ت, the two are the
same shape with different dots, so the advice is "check your dots" rather than
a generic "try again".
"""

from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass, replace

from app.core.errors import NotFoundError, UpstreamError, ValidationError
from app.ml.handwriting import (
    MAX_UPLOAD_BYTES,
    SUPPORTED_UPLOAD_HINT,
    HandwritingModel,
    HandwritingResult,
    ImageError,
)
from app.models.common import ActivityKind
from app.services.base import ServiceContext

logger = logging.getLogger(__name__)

# Arabic renderings of the dot descriptions in `evaluator.LETTER_DOTS`, which
# are written in English. Keyed by letter rather than index so the two lists
# cannot silently drift out of alignment.
DOTS_AR: dict[str, str] = {
    "ا": "بدون نقاط", "ب": "نقطة واحدة تحت", "ت": "نقطتان فوق",
    "ث": "ثلاث نقاط فوق", "ج": "نقطة واحدة بالداخل", "ح": "بدون نقاط",
    "خ": "نقطة واحدة فوق", "د": "بدون نقاط", "ذ": "نقطة واحدة فوق",
    "ر": "بدون نقاط", "ز": "نقطة واحدة فوق", "س": "بدون نقاط",
    "ش": "ثلاث نقاط فوق", "ص": "بدون نقاط", "ض": "نقطة واحدة فوق",
    "ط": "بدون نقاط", "ظ": "نقطة واحدة فوق", "ع": "بدون نقاط",
    "غ": "نقطة واحدة فوق", "ف": "نقطة واحدة فوق", "ق": "نقطتان فوق",
    "ك": "بدون نقاط", "ل": "بدون نقاط", "م": "بدون نقاط",
    "ن": "نقطة واحدة فوق", "ه": "بدون نقاط", "و": "بدون نقاط",
    "ي": "نقطتان تحت", "ء": "بدون نقاط",
}


@dataclass(frozen=True, slots=True)
class HandwritingFeedback:
    result: HandwritingResult
    message: str
    hint: str
    #: The stored attempt, so a retried request can be answered from it.
    attempt_id: str | None = None


class HandwritingService:
    """Scores a photograph of a handwritten Arabic letter."""

    def __init__(self, context: ServiceContext, model: HandwritingModel) -> None:
        self.context = context
        self.model = model

    async def evaluate(
        self, child_id: str, target_letter: str, image_bytes: bytes
    ) -> HandwritingFeedback:
        await self.context.owned_child(child_id)

        if not self.model.is_ready:
            raise UpstreamError(
                "تمرين الخط غير متاح حاليًا. حاول بعد قليل",
                code="handwriting_model_unavailable",
            )

        if not image_bytes:
            raise ValidationError("لم نستلم أي صورة", code="empty_image")

        if len(image_bytes) > MAX_UPLOAD_BYTES:
            raise ValidationError(
                "الصورة كبيرة جدًا. صوّر الحرف عن قرب",
                code="image_too_large",
                details={"expected": SUPPORTED_UPLOAD_HINT},
            )

        try:
            # Decoding and inference are both blocking and CPU-bound. Run inline
            # and every other request on this worker waits.
            image = await asyncio.to_thread(self.model.decode, image_bytes)
            result = await asyncio.to_thread(self.model.evaluate, image, target_letter)
        except ImageError as exc:
            raise ValidationError(
                str(exc),
                code="unusable_image",
                details={"expected": SUPPORTED_UPLOAD_HINT},
            ) from exc

        feedback = self._feedback(result)
        attempt_id = await self._persist(child_id, result)
        feedback = replace(feedback, attempt_id=attempt_id)

        logger.info(
            "handwriting: target=%s predicted=%s score=%s tier=%s",
            result.target_letter, result.predicted_letter, result.score, result.tier,
        )
        return feedback

    # -- Feedback ------------------------------------------------------------

    def _feedback(self, result: HandwritingResult) -> HandwritingFeedback:
        """Turns a score into coaching a child can act on.

        The tiers are the evaluator's own (`_grade`: 85 / 65). What is added is
        the distinction between two very different mistakes:

        - The model read a letter from the **same confusion group** — same
          skeleton, different dots. The shape was fine; the dots were not, and
          saying so is the whole lesson.
        - The model read something from a different group, so the shape itself
          needs work.

        Generic "try again" would collapse both into nothing useful.
        """
        letter = result.target_letter
        dots = DOTS_AR.get(letter, "")

        if result.tier == "excellent":
            return HandwritingFeedback(
                result=result,
                message=f"أحسنت! حرف {letter} واضح وجميل 🌟",
                hint="اكتبه ثلاث مرات بنفس الحجم",
            )

        if result.tier == "good":
            return HandwritingFeedback(
                result=result,
                message=f"جيد! حرف {letter} مقروء، يحتاج قليلًا من الترتيب 👍",
                hint=f"اجعل الحرف على السطر، وتأكد من النقاط: {letter} له {dots}",
            )

        # Needs work. Which advice depends on *how* it was misread.
        if result.predicted_letter != letter:
            if self._same_confusion_group(letter, result.predicted_letter):
                return HandwritingFeedback(
                    result=result,
                    message=f"شكل الحرف قريب، لكن قرأناه {result.predicted_letter} 🔄",
                    hint=f"راجع النقاط: {letter} له {dots}",
                )
            return HandwritingFeedback(
                result=result,
                message=f"لنتدرب على حرف {letter} مرة أخرى بهدوء ✏️",
                hint=f"ابدأ من اليمين، واكتب جسم الحرف بحركة واحدة، ثم أضف النقاط: {dots}",
            )

        return HandwritingFeedback(
            result=result,
            message=f"لنتدرب على حرف {letter} مرة أخرى بهدوء ✏️",
            hint="استخدم ورقة مسطرة وتتبّع الحرف خمس مرات قبل كتابته وحدك",
        )

    def _same_confusion_group(self, first: str, second: str) -> bool:
        """Do these two letters share a skeleton?

        Read from the evaluator's own `CONFUSION_GROUPS` so the app and the
        original agree on which letters are genuinely confusable.
        """
        evaluator = getattr(self.model, "_evaluator", None)
        groups = getattr(evaluator, "CONFUSION_GROUPS", []) if evaluator else []
        return any(first in group and second in group for group in groups)

    # -- Persistence ---------------------------------------------------------

    async def _persist(self, child_id: str, result: HandwritingResult) -> str | None:
        """Records the attempt.

        The photograph is not stored, for the same reason the pronunciation
        recording is not: it is an image a child took, possibly of more than
        their homework, and it is not needed to compute progress. `image_path`
        stays null until retention is a deliberate decision.
        """
        try:
            rows = await self.context.db.insert(
                "handwriting_attempts",
                {
                    "child_id": child_id,
                    "target_letter": result.target_letter,
                    "score": result.score,
                    "grade": result.tier,
                    "metrics": {
                        "predicted_letter": result.predicted_letter,
                        "ink_fraction": result.ink_fraction,
                        "top_alternatives": [
                            {"letter": letter, "probability": prob}
                            for letter, prob in result.top_alternatives
                        ],
                    },
                },
            )
            await self._record_activity(child_id, result)
            return rows[0]["id"] if rows else None
        except Exception:
            logger.exception("failed to persist handwriting attempt")
            return None

    async def replay(self, child_id: str, attempt_id: str) -> HandwritingFeedback:
        """A stored attempt, as `evaluate` returned it — for a retried request."""
        await self.context.owned_child(child_id)
        rows = await self.context.db.select(
            "handwriting_attempts",
            filters={"id": f"eq.{attempt_id}", "child_id": f"eq.{child_id}"},
            limit=1,
        )
        if not rows:
            raise NotFoundError("لم نجد هذه المحاولة")
        row = rows[0]
        metrics = row.get("metrics") or {}
        result = HandwritingResult(
            target_letter=row["target_letter"],
            predicted_letter=metrics.get("predicted_letter") or row["target_letter"],
            score=int(row["score"]),
            tier=row.get("grade") or "needs_work",
            top_alternatives=[
                (item.get("letter", ""), float(item.get("probability", 0)))
                for item in metrics.get("top_alternatives", [])
            ],
            ink_fraction=float(metrics.get("ink_fraction") or 0),
        )
        return replace(self._feedback(result), attempt_id=attempt_id)

    async def _record_activity(self, child_id: str, result: HandwritingResult) -> None:
        points = {"excellent": 10, "good": 7}.get(result.tier, 3)
        try:
            await self.context.supabase.request(
                "POST",
                "rpc/touch_child_activity",
                # Service role: the database no longer lets a parent's token
                # call this (0010). Ownership was checked above.
                token=self.context.service_token,
                json={
                    "target_child": child_id,
                    "kind": ActivityKind.HANDWRITING.value,
                    "earned_points": points,
                    # Time is no longer guessed here. The app times how long
                    # the activity was on screen and reports it once, through
                    # POST /progress/time — see ProgressService.record_time.
                    "spent_minutes": 0,
                },
            )
        except Exception:
            logger.warning("failed to record handwriting activity", exc_info=True)
