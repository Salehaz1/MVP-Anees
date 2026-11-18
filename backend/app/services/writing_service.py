"""مصحح الكتابة — Arabic writing corrector.

Wraps the existing `src/spell_checker.py`. What is reused and what is not:

**Reused** — the system prompt, verbatim (see `app/prompts/writing.py`), and the
self-consistency strategy of asking twice and merging. Both encode real work:
five scoped error categories with few-shot examples, and an empirically chosen
mitigation for the model's habit of missing an error on any single pass.

**Not reused** — the direct `openai.OpenAI` client. Phase 7 requires every model
call to go through `ai_service`, which is where the timeout, retry, rate limit,
and safety screening live.

**Added** — the verification the original never had. The spec's pipeline names
"dictionary verification" and "similarity verification"; the audit found neither
existed. What is implemented is grounding (does this word appear in the child's
text?) and similarity (is this a correction or a replacement?).
"""

from __future__ import annotations

import logging
from collections import Counter
from dataclasses import dataclass
from enum import StrEnum

from pydantic import BaseModel, Field

from app.core.errors import NotFoundError
from app.models.common import ActivityKind
from app.prompts import WRITING_SYSTEM_PROMPT
from app.services.base import ServiceContext
from app.verification.arabic import tokens
from app.verification.grounding import verify_writing_errors
from app.verification.similarity import is_arabic_word, is_plausible_correction

logger = logging.getLogger(__name__)


# --- What the model is asked to return -------------------------------------
# Mirrors the JSON shape the prompt specifies. Validated by `ai_service`, so a
# response that drifts from it is retried and then discarded rather than
# half-parsed.


class ModelError(BaseModel):
    wrong: str = ""
    correct: str = ""
    explanation: str = ""


class ModelWordCheck(BaseModel):
    word: str = ""
    status: str = ""


class ModelCorrection(BaseModel):
    # The prompt asks for a word-by-word pass before the error list. It is not
    # shown to the child — it exists to make the model actually walk the
    # sentence rather than pattern-match a few words — but it must be accepted
    # or validation fails on a correctly-formed response.
    word_check: list[ModelWordCheck] = Field(default_factory=list)
    overall_feedback: str = ""
    errors: list[ModelError] = Field(default_factory=list)


# --- What the service returns ----------------------------------------------


@dataclass(frozen=True, slots=True)
class CorrectionItem:
    word: str
    correction: str
    explanation: str


@dataclass(frozen=True, slots=True)
class WritingCorrection:
    original_text: str
    corrected_text: str
    errors: list[CorrectionItem]
    score: int
    feedback: str
    attempt_id: str | None = None


class MergeStrategy(StrEnum):
    """How findings from the self-consistency passes are combined."""

    #: Keep anything any pass reported. What `SpellChecker.correct` does.
    UNION = "union"
    #: Keep only what every pass reported.
    AGREEMENT = "agreement"


class WritingService:
    """Corrects a child's Arabic writing and records the attempt."""

    # Two passes, from `SpellChecker.correct`: a single pass at temperature 0
    # still misses errors at random, and a second call roughly halves that.
    PASSES = 2

    # Requiring agreement between passes, a change from the original's union
    # merge. Measured against the live model:
    #
    #   "ذهب محمد الى المدرسه"  → both real errors reported by 4/4 passes
    #   "لعبت هياء مع أخيها"    → a false correction ("أخيها" → "أخها")
    #                              reported by 1/4 passes in one sample, and by
    #                              both passes in a later run
    #
    # Real errors are stable at temperature 0; this hallucination is not, so
    # agreement suppresses it more often than union does — but **it does not
    # eliminate it**. When both passes happen to agree on the same false
    # correction, it still reaches the child. Raising PASSES lowers the odds
    # further at proportional cost and latency.
    #
    # The change is still worth making because the costs are asymmetric. A
    # missed error is neutral: the child gets no feedback on that word. A false
    # correction is harmful: it tells a child that correctly-spelled Arabic is
    # wrong and teaches them the wrong form. "أخيها" is correct — and it is the
    # sentence used as the prompt's third few-shot example precisely to prevent
    # this, which the model overrides anyway. The residual failure is a prompt
    # and model-quality problem, not something this merge can close; see
    # docs/writing.md.
    #
    # Set to UNION to restore the original behaviour.
    MERGE = MergeStrategy.AGREEMENT

    def __init__(self, context: ServiceContext) -> None:
        self.context = context

    async def check(self, child_id: str, text: str) -> WritingCorrection:
        child = await self.context.owned_child(child_id)

        merged = await self._collect_errors(text)
        feedback, raw_errors = merged

        errors = self._verify(text, raw_errors)
        corrected_text = self._apply(text, errors)
        score = self._score(text, errors)

        attempt_id = await self._persist(
            child_id=child_id,
            original_text=text,
            corrected_text=corrected_text,
            feedback=feedback,
            score=score,
            errors=errors,
        )

        logger.info(
            "writing checked: %s words, %s errors kept, score %s",
            len(tokens(text)), len(errors), score,
        )

        return WritingCorrection(
            original_text=text,
            corrected_text=corrected_text,
            errors=errors,
            score=score,
            feedback=feedback or self._fallback_feedback(len(errors)),
            attempt_id=attempt_id,
        )

    async def replay(self, child_id: str, attempt_id: str) -> WritingCorrection:
        """A stored attempt, as `check` returned it — for a retried request."""
        await self.context.owned_child(child_id)
        attempts = await self.context.db.select(
            "writing_attempts",
            filters={"id": f"eq.{attempt_id}", "child_id": f"eq.{child_id}"},
            limit=1,
        )
        if not attempts:
            raise NotFoundError("لم نجد هذه المحاولة")
        attempt = attempts[0]
        rows = await self.context.db.select(
            "writing_errors",
            filters={"attempt_id": f"eq.{attempt_id}"},
            order="position.asc",
        )
        errors = [
            CorrectionItem(word=r["wrong"], correction=r["correct"], explanation=r.get("explanation") or "")
            for r in rows
        ]
        return WritingCorrection(
            original_text=attempt["original_text"],
            corrected_text=attempt.get("corrected_text") or attempt["original_text"],
            errors=errors,
            score=int(attempt.get("score") or 0),
            feedback=attempt.get("overall_feedback") or self._fallback_feedback(len(errors)),
            attempt_id=attempt_id,
        )

    # -- Model interaction ---------------------------------------------------

    async def _collect_errors(self, text: str) -> tuple[str, list[dict]]:
        """Runs the self-consistency passes and combines their findings.

        Keyed by the `wrong` word, keeping the first explanation seen. Under
        `AGREEMENT` a word survives only if every pass reported it; see `MERGE`
        for the measurements behind that default.

        Feedback comes from whichever pass found the most, on the assumption
        that the more thorough pass also wrote the more apt message.
        """
        merged: dict[str, dict] = {}
        seen_in_passes: Counter[str] = Counter()
        best_feedback = ""
        best_count = -1

        for pass_number in range(self.PASSES):
            result, _ = await self.context.ai.complete_structured(
                ModelCorrection,
                system=WRITING_SYSTEM_PROMPT,
                user_content=text,
                actor_key=self.context.actor_key,
                temperature=0.0,
                # Do not lower this to "save quota". The gpt-oss models reason
                # before emitting, and a one-sentence correction measured 1464
                # completion tokens; capped at 800 or 1400 the JSON is cut off
                # mid-object and Groq rejects the whole call with
                # "Failed to validate JSON" — a hard 400, not a short answer.
                # Quota is saved by lowering PASSES, not this.
                max_tokens=2000,
            )

            for key in {e.wrong.strip() for e in result.errors if e.wrong.strip()}:
                seen_in_passes[key] += 1

            for error in result.errors:
                key = error.wrong.strip()
                if key and key not in merged:
                    merged[key] = {
                        "wrong": key,
                        "correct": error.correct.strip(),
                        "explanation": error.explanation.strip(),
                    }

            if len(result.errors) > best_count:
                best_count = len(result.errors)
                best_feedback = result.overall_feedback.strip()

            logger.debug("pass %s found %s errors", pass_number + 1, len(result.errors))

        if self.MERGE is MergeStrategy.AGREEMENT and self.PASSES > 1:
            agreed = [
                error for key, error in merged.items()
                if seen_in_passes[key] >= self.PASSES
            ]
            if len(agreed) != len(merged):
                logger.info(
                    "dropped %s correction(s) reported by only some passes",
                    len(merged) - len(agreed),
                )
            return best_feedback, agreed

        return best_feedback, list(merged.values())

    # -- Verification --------------------------------------------------------

    def _verify(self, text: str, raw_errors: list[dict]) -> list[CorrectionItem]:
        """Drops corrections the model should not have made.

        Three filters, each removing a different failure the original had no
        defence against:

        1. **Grounding** — the word must appear in what the child actually
           wrote. A child told they misspelled a word they never typed learns
           the tool is wrong.
        2. **Similarity** — the correction must be an edit, not a replacement.
           "ذهب" → "سافر" tells a child their correctly-spelled word is wrong
           and offers a synonym as the spelling.
        3. **Script** — the correction must be Arabic. A Latin-script
           "correction" is a malfunction, not a lesson.

        Items are dropped individually. Rejecting the whole response over one
        bad item would throw away the correct ones with it.
        """
        grounded = verify_writing_errors(text, raw_errors)

        kept: list[CorrectionItem] = []
        for error in grounded.kept:
            wrong = error["wrong"]
            correct = error["correct"]

            if not is_arabic_word(correct):
                logger.info("dropped correction: not Arabic script")
                continue

            if not is_plausible_correction(wrong, correct):
                logger.info("dropped correction: replacement rather than edit")
                continue

            kept.append(
                CorrectionItem(
                    word=wrong,
                    correction=correct,
                    explanation=error.get("explanation", ""),
                )
            )

        if grounded.dropped:
            logger.info("grounding dropped %s item(s)", len(grounded.dropped))

        return kept

    # -- Result assembly -----------------------------------------------------

    @staticmethod
    def _apply(text: str, errors: list[CorrectionItem]) -> str:
        """Builds the corrected sentence.

        Rebuilt here rather than asked of the model. A model asked for both a
        corrected sentence and an error list will sometimes produce a sentence
        containing changes the list does not mention — a child then sees a
        correction nobody explained. Applying only the verified edits keeps the
        two in step by construction.
        """
        corrected = text
        for error in errors:
            corrected = corrected.replace(error.word, error.correction)
        return corrected

    @staticmethod
    def _score(text: str, errors: list[CorrectionItem]) -> int:
        """Scores the attempt out of 100.

        Accuracy over words, with a floor of 40. The floor is a pedagogical
        choice, not a mathematical one: this is shown to a seven-year-old, and a
        single-digit score on a short sentence reads as "you failed" rather than
        "three words need work". The floor only engages on heavily corrected
        text, where the error list already carries the detail.
        """
        word_count = len(tokens(text))
        if word_count == 0:
            return 0
        if not errors:
            return 100

        accuracy = max(0.0, 1.0 - (len(errors) / word_count))
        return max(40, round(accuracy * 100))

    @staticmethod
    def _fallback_feedback(error_count: int) -> str:
        """Used when the model returns no feedback line.

        Tone is graded by error count, following the prompt's own instruction:
        celebrate a clean sentence, keep a couple of errors light, and normalise
        many errors rather than dwelling on them.
        """
        if error_count == 0:
            return "ممتاز! جملتك صحيحة بالكامل 🎉"
        if error_count <= 2:
            return "شبه ممتاز! بس فيه تصحيح بسيط:"
        return "التعلم بالتجربة! خلنا نراجع هذي الكلمات مع بعض:"

    # -- Persistence ---------------------------------------------------------

    async def _persist(
        self,
        *,
        child_id: str,
        original_text: str,
        corrected_text: str,
        feedback: str,
        score: int,
        errors: list[CorrectionItem],
    ) -> str | None:
        """Records the attempt.

        A storage failure is logged and swallowed. The child has their
        correction; refusing to show it because the history row did not save
        would turn a reporting problem into a broken lesson.
        """
        try:
            rows = await self.context.db.insert(
                "writing_attempts",
                {
                    "child_id": child_id,
                    "original_text": original_text,
                    "corrected_text": corrected_text,
                    "overall_feedback": feedback,
                    "score": score,
                },
            )
            if not rows:
                return None

            attempt_id = rows[0]["id"]

            if errors:
                await self.context.db.insert(
                    "writing_errors",
                    [
                        {
                            "attempt_id": attempt_id,
                            "wrong": error.word,
                            "correct": error.correction,
                            "explanation": error.explanation,
                            "position": index,
                        }
                        for index, error in enumerate(errors)
                    ],
                )

            await self._record_activity(child_id, score)
            return attempt_id

        except Exception:
            logger.exception("failed to persist writing attempt")
            return None

    async def _record_activity(self, child_id: str, score: int) -> None:
        """Updates the streak and daily rollup via `touch_child_activity`.

        Points scale with the score so a careful attempt is worth more than a
        rushed one, but every attempt earns something — a child who tried and
        scored poorly should not come away with nothing.
        """
        points = max(5, score // 10)
        try:
            await self.context.supabase.request(
                "POST",
                "rpc/touch_child_activity",
                # Service role: the database no longer lets a parent's token
                # call this (0010). Ownership was checked above.
                token=self.context.service_token,
                json={
                    "target_child": child_id,
                    "kind": ActivityKind.WRITING.value,
                    "earned_points": points,
                    # Time is no longer guessed here. The app times how long
                    # the activity was on screen and reports it once, through
                    # POST /progress/time — see ProgressService.record_time.
                    "spent_minutes": 0,
                },
            )
        except Exception:
            logger.warning("failed to record activity for streak", exc_info=True)
