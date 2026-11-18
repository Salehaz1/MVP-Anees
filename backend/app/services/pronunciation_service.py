"""محسن النطق — pronunciation practice.

Orchestrates the model in `app/ml/pronunciation.py`: ownership, audio decoding,
scoring off the event loop, feedback, and persistence.
"""

from __future__ import annotations

import asyncio
import io
import logging
from dataclasses import dataclass, replace

from app.core.errors import NotFoundError, UpstreamError, ValidationError
from app.ml.pronunciation import (
    ARABIC_LETTERS,
    MAX_AUDIO_SECONDS,
    AudioError,
    PronunciationModel,
    PronunciationResult,
)
from app.models.common import ActivityKind
from app.services.base import ServiceContext

logger = logging.getLogger(__name__)

# iOS records m4a/AAC by default, which `soundfile` cannot decode — it has no
# AAC support and the backend deliberately does not depend on ffmpeg. The client
# contract is therefore 16 kHz mono WAV, which is also the model's native format,
# so nothing is transcoded anywhere in the path. See docs/pronunciation.md.
SUPPORTED_UPLOAD_HINT = "WAV (PCM), 16 kHz mono"

# An uncompressed 10-second 16 kHz mono WAV is about 320 KB. This leaves room
# for a higher sample rate while still rejecting anything that is not a short
# recording of one letter.
MAX_UPLOAD_BYTES = 4 * 1024 * 1024


@dataclass(frozen=True, slots=True)
class PronunciationFeedback:
    result: PronunciationResult
    message: str
    hint: str
    #: The stored attempt, so a retried request can be answered from it.
    attempt_id: str | None = None


class PronunciationService:
    """Scores a child's attempt at a single Arabic letter."""

    def __init__(self, context: ServiceContext, model: PronunciationModel) -> None:
        self.context = context
        self.model = model

    async def evaluate(
        self, child_id: str, target_letter: str, audio_bytes: bytes
    ) -> PronunciationFeedback:
        await self.context.owned_child(child_id)

        if not self.model.is_ready:
            # Honest 503 rather than blocking the request behind a 360 MB
            # download. /ready reports the same state.
            raise UpstreamError(
                "تمرين النطق غير متاح حاليًا. حاول بعد قليل",
                code="pronunciation_model_unavailable",
            )

        if target_letter not in ARABIC_LETTERS:
            raise ValidationError("هذا الحرف غير متاح للتدريب", code="unknown_letter")

        if not audio_bytes:
            raise ValidationError("لم نستلم أي تسجيل", code="empty_audio")

        if len(audio_bytes) > MAX_UPLOAD_BYTES:
            raise ValidationError("التسجيل كبير جدًا. سجّل الحرف فقط", code="audio_too_large")

        audio, sample_rate = await asyncio.to_thread(self._decode, audio_bytes)

        try:
            # Inference is CPU-bound and synchronous. Run inline and it stalls
            # every other request on this worker for its duration.
            result = await asyncio.to_thread(
                self.model.evaluate, audio, sample_rate, target_letter
            )
        except AudioError as exc:
            raise ValidationError(str(exc), code="unusable_audio") from exc

        feedback = self._feedback(result)
        attempt_id = await self._persist(child_id, result)
        feedback = replace(feedback, attempt_id=attempt_id)

        logger.info(
            "pronunciation: target=%s predicted=%s score=%s correct=%s",
            result.target_letter, result.predicted_letter,
            result.score, result.is_correct,
        )
        return feedback

    # -- Audio ---------------------------------------------------------------

    @staticmethod
    def _decode(audio_bytes: bytes) -> tuple["object", int]:
        """Decodes an upload into samples.

        Blocking (file parsing), so callers run it in a thread.
        """
        import soundfile

        try:
            audio, sample_rate = soundfile.read(io.BytesIO(audio_bytes), dtype="float32")
        except Exception as exc:
            logger.info("undecodable upload: %s", type(exc).__name__)
            raise ValidationError(
                "صيغة التسجيل غير مدعومة. أعد المحاولة",
                code="unsupported_audio_format",
                details={"expected": SUPPORTED_UPLOAD_HINT},
            ) from exc

        return audio, int(sample_rate)

    # -- Feedback ------------------------------------------------------------

    @staticmethod
    def _feedback(result: PronunciationResult) -> PronunciationFeedback:
        """Turns a score into something a child can act on.

        Three bands rather than pass/fail. A near miss and a completely wrong
        sound need different advice, and telling a child who was close that they
        simply failed teaches them nothing about what to change.

        Nothing here says "wrong". Per the design-system rule, mistakes are not
        failure states — a child gets an encouraging colour and a next step.
        """
        letter = result.target_letter

        if result.is_correct:
            return PronunciationFeedback(
                result=result,
                message=f"ممتاز! أتقنت حرف {letter} 🌟",
                hint="جرّب حرفًا جديدًا",
            )

        # Close: the model heard the right letter but was not confident enough.
        if result.predicted_letter == letter:
            return PronunciationFeedback(
                result=result,
                message=f"قريب جدًا من حرف {letter}! 👏",
                hint="انطق الحرف بصوت أوضح قليلًا وحاول مرة أخرى",
            )

        # Heard as a different letter — the most useful thing to say is which,
        # so the child can hear the difference.
        if result.predicted_letter != "Unknown":
            return PronunciationFeedback(
                result=result,
                message=f"سمعنا حرف {result.predicted_letter} بدل {letter} 🔄",
                hint=f"استمع إلى مثال حرف {letter} ثم جرّب مرة ثانية",
            )

        return PronunciationFeedback(
            result=result,
            message="لم نتمكن من تمييز الحرف 🔄",
            hint="سجّل في مكان هادئ وانطق الحرف بوضوح",
        )

    # -- Persistence ---------------------------------------------------------

    async def _persist(self, child_id: str, result: PronunciationResult) -> str | None:
        """Records the attempt.

        The recording itself is not stored. It is a child's voice, it is not
        needed to compute progress, and keeping audio of children raises a
        retention and consent question the product has not answered. The row
        keeps the scores only; `audio_path` stays null until that decision is
        made deliberately. See docs/pronunciation.md.
        """
        try:
            rows = await self.context.db.insert(
                "pronunciation_attempts",
                {
                    "child_id": child_id,
                    "target_letter": result.target_letter,
                    "predicted_letter": (
                        None if result.predicted_letter == "Unknown"
                        else result.predicted_letter
                    ),
                    "confidence": result.confidence,
                    "target_probability": result.target_probability,
                    "score": result.score,
                    "is_correct": result.is_correct,
                },
            )
            await self._record_activity(child_id, result)
            return rows[0]["id"] if rows else None
        except Exception:
            logger.exception("failed to persist pronunciation attempt")
            return None

    async def replay(self, child_id: str, attempt_id: str) -> PronunciationFeedback:
        """A stored attempt, as `evaluate` returned it — for a retried request."""
        await self.context.owned_child(child_id)
        rows = await self.context.db.select(
            "pronunciation_attempts",
            filters={"id": f"eq.{attempt_id}", "child_id": f"eq.{child_id}"},
            limit=1,
        )
        if not rows:
            raise NotFoundError("لم نجد هذه المحاولة")
        row = rows[0]
        result = PronunciationResult(
            target_letter=row["target_letter"],
            predicted_letter=row.get("predicted_letter") or "Unknown",
            confidence=float(row.get("confidence") or 0),
            target_probability=float(row.get("target_probability") or 0),
            score=int(row["score"]),
            is_correct=bool(row["is_correct"]),
        )
        return replace(self._feedback(result), attempt_id=attempt_id)

    async def _record_activity(self, child_id: str, result: PronunciationResult) -> None:
        points = 10 if result.is_correct else 3
        try:
            await self.context.supabase.request(
                "POST",
                "rpc/touch_child_activity",
                # Service role: the database no longer lets a parent's token
                # call this (0010). Ownership was checked above.
                token=self.context.service_token,
                json={
                    "target_child": child_id,
                    "kind": ActivityKind.PRONUNCIATION.value,
                    "earned_points": points,
                    # Time is no longer guessed here. The app times how long
                    # the activity was on screen and reports it once, through
                    # POST /progress/time — see ProgressService.record_time.
                    "spent_minutes": 0,
                },
            )
        except Exception:
            logger.warning("failed to record pronunciation activity", exc_info=True)
