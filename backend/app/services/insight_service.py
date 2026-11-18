"""The dashboard's strengths-and-practice summary.

The one part of the dashboard a model writes. Everything else on that screen is
a number read from the database; this is two or three sentences saying what the
numbers mean, once for the child and once for the parent.

What keeps it honest:

- **The evidence is computed here, not by the model.** `_evidence` turns the
  child's records into a short list of plain statements — "تحسين النطق: 20
  محاولة، متوسط 82%" — and that list is the whole of what the model is told.
- **Too little data gets no summary.** Under `MIN_GRADED_ATTEMPTS` the answer is
  `not_enough`, and the screen says so. A model given three attempts will still
  write a confident paragraph.
- **One child at a time, by id.** Every read is filtered by `child_id` after
  `owned_child` has confirmed the caller owns it, and the stored summary is
  keyed on the same id. Nothing here is shared between siblings.
- **Written at most once a day.** The summary is stored with a fingerprint of
  its evidence. Unchanged evidence returns the stored text with no model call;
  changed evidence regenerates only if the stored one is a day old.
- **No name leaves the server.**
"""

from __future__ import annotations

import hashlib
import logging
from collections import defaultdict
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from enum import StrEnum

from pydantic import BaseModel, Field

from app.core.errors import AneesError
from app.prompts.insights import INSIGHTS_SYSTEM_PROMPT, insights_prompt
from app.services.base import ServiceContext
from app.verification.error_categories import summarise

logger = logging.getLogger(__name__)

#: Graded attempts, across every activity, before a summary is attempted.
MIN_GRADED_ATTEMPTS = 5
#: How long a stored summary stands once the evidence has moved on.
REFRESH_AFTER = timedelta(hours=24)
#: Attempts at one letter before it is called a strength or something to practise.
MIN_LETTER_ATTEMPTS = 2

#: Words a child never reads about themselves. The same rule the activity
#: screens follow: a mistake is something to try again, not a verdict.
_CHILD_FORBIDDEN = ("خطأ", "أخطاء", "فشل", "ضعيف", "ضعف", "سيئ", "سيء")
_DIGITS = set("0123456789٠١٢٣٤٥٦٧٨٩%٪")


class InsightStatus(StrEnum):
    READY = "ready"
    #: The child has not done enough for a summary to mean anything.
    NOT_ENOUGH = "not_enough"
    #: There is enough data, but no summary could be written right now.
    UNAVAILABLE = "unavailable"


class InsightsPayload(BaseModel):
    """What the model must return. Anything else is thrown away.

    No upper bounds on the lists: a fourth strength is not a reason to throw a
    good reply away and ask again, which is what an upper bound did on the
    first live run. The extras are trimmed where the reply is used.
    """

    child_strengths: list[str] = Field(min_length=1)
    child_practice: list[str] = Field(default_factory=list)
    parent_summary: str = Field(min_length=10, max_length=1200)
    parent_tips: list[str] = Field(default_factory=list)


@dataclass(frozen=True, slots=True)
class Insights:
    status: InsightStatus
    strengths: list[str] = field(default_factory=list)
    practice: list[str] = field(default_factory=list)
    parent_summary: str | None = None
    parent_tips: list[str] = field(default_factory=list)
    generated_at: datetime | None = None
    #: Graded attempts the child has, and how many a summary needs — so the
    #: screen can say how far there is to go rather than only "not yet".
    graded_attempts: int = 0
    attempts_needed: int = MIN_GRADED_ATTEMPTS


@dataclass(frozen=True, slots=True)
class Evidence:
    lines: list[str]
    graded_attempts: int

    @property
    def fingerprint(self) -> str:
        return hashlib.sha256("\n".join(self.lines).encode()).hexdigest()


class InsightService:
    def __init__(self, context: ServiceContext) -> None:
        self.context = context

    async def insights(self, child_id: str, *, now: datetime | None = None) -> Insights:
        await self.context.owned_child(child_id)
        now = now or datetime.now(timezone.utc)

        evidence = await self._evidence(child_id)
        if evidence.graded_attempts < MIN_GRADED_ATTEMPTS:
            return Insights(
                status=InsightStatus.NOT_ENOUGH,
                graded_attempts=evidence.graded_attempts,
            )

        stored = await self._stored(child_id)
        if stored and self._still_good(stored, evidence, now):
            return self._present(stored, evidence)

        try:
            payload = await self._generate(evidence)
        except AneesError as exc:
            # The provider is busy, or what it wrote was unusable. Yesterday's
            # summary is better than none; with none, say so plainly.
            logger.info("insights not generated: %s", exc.code)
            if stored:
                return self._present(stored, evidence)
            return Insights(
                status=InsightStatus.UNAVAILABLE,
                graded_attempts=evidence.graded_attempts,
            )

        if payload is None:
            if stored:
                return self._present(stored, evidence)
            return Insights(
                status=InsightStatus.UNAVAILABLE,
                graded_attempts=evidence.graded_attempts,
            )

        row = {
            "child_id": child_id,
            "payload": payload,
            "evidence_hash": evidence.fingerprint,
            "generated_at": now.isoformat(),
        }
        await self._store(child_id, row, exists=stored is not None)
        return self._present(row, evidence)

    # -- Evidence ------------------------------------------------------------

    async def _evidence(self, child_id: str) -> Evidence:
        """The child's records as plain statements.

        Every query carries the child's id. The statements carry no name.
        """
        only_this_child = {"child_id": f"eq.{child_id}"}
        db = self.context.db

        rows = await db.select("child_progress", filters=only_this_child, limit=1)
        progress = rows[0] if rows else {}

        def number(key: str) -> int:
            return int(progress.get(key) or 0)

        lines: list[str] = []
        graded = 0

        # رفيق القراءة
        sessions = number("reading_sessions")
        if sessions:
            graded += sessions
            lines.append(
                f"رفيق القراءة: {sessions} جلسة، متوسط الإجابات الصحيحة "
                f"{number('reading_average')}%"
            )

        # تحسين النطق
        attempts = number("pronunciation_attempts")
        if attempts:
            graded += attempts
            line = f"تحسين النطق: {attempts} محاولة، متوسط {number('pronunciation_average')}%"
            letters = await db.select(
                "pronunciation_attempts",
                columns="target_letter,is_correct",
                filters=only_this_child,
                order="created_at.desc",
                limit=200,
            )
            strong, practise = self._letters(
                letters, score=lambda row: 100 if row.get("is_correct") else 0
            )
            lines.append(line + self._letter_note(strong, practise, verb="ينطقها"))

        # تصحيح الكتابة
        attempts = number("writing_attempts")
        if attempts:
            graded += attempts
            lines.append(
                f"تصحيح الكتابة: {attempts} محاولة، متوسط الدقة {number('writing_average')}%"
            )
            errors = summarise(
                await db.select(
                    "common_writing_errors",
                    filters=only_this_child,
                    order="occurrences.desc",
                    limit=50,
                ),
                limit=3,
            )
            if errors:
                listed = "، ".join(
                    f"{item['title']} ({item['occurrences']} مرة)" for item in errors
                )
                lines.append(f"قواعد الإملاء التي تتكرر فيها الملاحظات: {listed}")

        # تقييم الخط
        attempts = number("handwriting_attempts")
        if attempts:
            graded += attempts
            line = f"تقييم الخط: {attempts} محاولة، متوسط {number('handwriting_average')}%"
            letters = await db.select(
                "handwriting_attempts",
                columns="target_letter,score",
                filters=only_this_child,
                order="created_at.desc",
                limit=200,
            )
            strong, practise = self._letters(
                letters, score=lambda row: int(row.get("score") or 0)
            )
            lines.append(line + self._letter_note(strong, practise, verb="يكتبها"))

        # لعبة الكلمات
        games = number("games_played")
        if games:
            graded += games
            lines.append(
                f"لعبة الكلمات: {games} جولة، أفضل نتيجة {number('best_game_accuracy')}%"
            )

        # اصنع قصتك — made, not graded, so it is evidence but not an "attempt".
        stories = number("stories_created")
        if stories:
            lines.append(f"اصنع قصتك: {stories} قصة")

        streak = number("streak_days")
        if streak > 1:
            lines.append(f"يتعلّم منذ {streak} أيام متتالية")

        return Evidence(lines=lines, graded_attempts=graded)

    @staticmethod
    def _letters(rows: list[dict], *, score) -> tuple[list[str], list[str]]:
        """Letters done well, and letters to practise, from recent attempts.

        A letter needs `MIN_LETTER_ATTEMPTS` before it is named either way: one
        slip at ض is not a pattern, and one lucky ظ is not a strength.
        """
        by_letter: dict[str, list[int]] = defaultdict(list)
        for row in rows:
            letter = (row.get("target_letter") or "").strip()
            if letter:
                by_letter[letter].append(score(row))

        averages = {
            letter: sum(values) / len(values)
            for letter, values in by_letter.items()
            if len(values) >= MIN_LETTER_ATTEMPTS
        }
        # Sorted by score, then by the letter itself, so the same records always
        # produce the same evidence — and the same fingerprint.
        ranked = sorted(averages.items(), key=lambda item: (-item[1], item[0]))
        strong = [letter for letter, average in ranked if average >= 85][:3]
        practise = [letter for letter, average in reversed(ranked) if average < 60][:3]
        return strong, practise

    @staticmethod
    def _letter_note(strong: list[str], practise: list[str], *, verb: str) -> str:
        note = ""
        if strong:
            note += f". حروف {verb} جيدًا: {'، '.join(strong)}"
        if practise:
            note += f". حروف تحتاج إلى تمرين: {'، '.join(practise)}"
        return note

    # -- Generation ----------------------------------------------------------

    async def _generate(self, evidence: Evidence) -> dict | None:
        """Asks the model to word the evidence. Returns `None` if what came
        back cannot be shown to a child."""
        payload, _ = await self.context.ai.complete_structured(
            InsightsPayload,
            system=INSIGHTS_SYSTEM_PROMPT,
            user_content=insights_prompt(evidence.lines),
            actor_key=self.context.actor_key,
            temperature=0.3,
            # Arabic costs several tokens a word with this model's tokenizer.
            # At 900 the reply was cut off mid-sentence and the provider
            # rejected it as invalid JSON, three times over, every time.
            max_tokens=2000,
            # The input is figures this service computed, not text a child typed.
            screen_input=False,
        )

        strengths = self._for_child(payload.child_strengths)
        if not strengths:
            # Every sentence for the child was unusable. There is no summary
            # without something they are good at.
            return None

        return {
            "child_strengths": strengths,
            "child_practice": self._for_child(payload.child_practice),
            "parent_summary": payload.parent_summary.strip(),
            "parent_tips": [tip.strip() for tip in payload.parent_tips if tip.strip()][:3],
        }

    @staticmethod
    def _for_child(sentences: list[str]) -> list[str]:
        """Keeps only sentences a child may read.

        The prompt asks for no numbers and none of the forbidden words. This is
        the check that it listened — an instruction to a model is a request.
        """
        kept: list[str] = []
        for sentence in sentences:
            text = sentence.strip()
            if not text or len(text) > 200:
                continue
            if any(word in text for word in _CHILD_FORBIDDEN):
                continue
            if any(char in _DIGITS for char in text):
                continue
            kept.append(text)
        return kept[:2]

    # -- Storage -------------------------------------------------------------

    async def _stored(self, child_id: str) -> dict | None:
        try:
            rows = await self.context.db.select(
                "child_insights", filters={"child_id": f"eq.{child_id}"}, limit=1
            )
        except Exception:
            # A database without migration 0006 has no such table. The summary
            # still works; it is simply written fresh each time.
            logger.warning("could not read stored insights", exc_info=True)
            return None
        return rows[0] if rows else None

    async def _store(self, child_id: str, row: dict, *, exists: bool) -> None:
        try:
            if exists:
                await self.context.db.update(
                    "child_insights",
                    filters={"child_id": f"eq.{child_id}"},
                    payload={key: value for key, value in row.items() if key != "child_id"},
                )
            else:
                await self.context.db.insert("child_insights", row)
        except Exception:
            # Losing the cache costs a model call tomorrow. It must not cost the
            # parent the summary that was just written.
            logger.warning("could not store insights", exc_info=True)

    @staticmethod
    def _still_good(stored: dict, evidence: Evidence, now: datetime) -> bool:
        if stored.get("evidence_hash") == evidence.fingerprint:
            return True
        generated = InsightService._parse_time(stored.get("generated_at"))
        return generated is not None and now - generated < REFRESH_AFTER

    @staticmethod
    def _present(row: dict, evidence: Evidence) -> Insights:
        payload = row.get("payload") or {}
        return Insights(
            status=InsightStatus.READY,
            strengths=list(payload.get("child_strengths") or []),
            practice=list(payload.get("child_practice") or []),
            parent_summary=payload.get("parent_summary"),
            parent_tips=list(payload.get("parent_tips") or []),
            generated_at=InsightService._parse_time(row.get("generated_at")),
            graded_attempts=evidence.graded_attempts,
        )

    @staticmethod
    def _parse_time(value) -> datetime | None:
        if isinstance(value, datetime):
            return value if value.tzinfo else value.replace(tzinfo=timezone.utc)
        if isinstance(value, str):
            try:
                parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
            except ValueError:
                return None
            return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)
        return None
