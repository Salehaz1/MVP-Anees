"""رفيق القراءة — reading companion.

Generates a levelled passage, its glossary, and comprehension questions, then
grades the child's answers.

Built on `src/rag.py`'s prompts and retrieval strategy. What changed and why is
recorded in `app/prompts/reading.py` and `app/ml/retrieval.py`.
"""

from __future__ import annotations

import asyncio
import logging
import random
from dataclasses import dataclass, field

from pydantic import BaseModel, Field

from app.core.errors import NotFoundError, UpstreamError, ValidationError
from app.ml.retrieval import StoryRetriever
from app.models.common import ActivityKind, LearningLevel
from app.prompts.reading import (
    READING_SYSTEM_PROMPT,
    TOPIC_QUERIES,
    questions_prompt,
    story_prompt,
    vocabulary_prompt,
)
from app.services.base import ServiceContext
from app.verification.grounding import verify_question, verify_story_vocabulary

logger = logging.getLogger(__name__)

# Characters offered when the caller does not name one. Kept to animals a child
# recognises, and deliberately excluding names the original prompt warns about
# (فهد reads as both a boy's name and a leopard).
DEFAULT_CHARACTERS = ["أرنب", "أسد", "غزال", "نمر", "قطة", "فيل", "بومة"]

MIN_QUESTIONS = 3

# A glossary longer than this stops being a reference and becomes a second
# reading task. A live beginner passage of six sentences came back with fourteen
# entries; a child does not look up fourteen words.
MAX_GLOSSARY_ENTRIES = 6


# --- What the model is asked to return -------------------------------------


class StoryPayload(BaseModel):
    title: str = ""
    content: str = Field(min_length=1)


class QuestionPayload(BaseModel):
    id: int = 0
    question: str = ""
    c_answer: str = ""
    w_answer: list[str] = Field(default_factory=list)


class QuestionsPayload(BaseModel):
    questions: list[QuestionPayload] = Field(default_factory=list)


class VocabularyEntry(BaseModel):
    word: str = ""
    meaning: str = ""


class VocabularyPayload(BaseModel):
    words: list[VocabularyEntry] = Field(default_factory=list)


# --- What the service returns ----------------------------------------------


@dataclass(frozen=True, slots=True)
class Passage:
    story_id: str
    title: str
    content: str
    level: LearningLevel
    vocabulary: list[dict] = field(default_factory=list)


@dataclass(frozen=True, slots=True)
class Question:
    id: str
    question: str
    options: list[str]


@dataclass(frozen=True, slots=True)
class Grading:
    score: int
    questions_total: int
    questions_correct: int
    feedback: str
    review: list[dict]


class ReadingService:
    """Generates and grades reading practice."""

    def __init__(self, context: ServiceContext, retriever: StoryRetriever) -> None:
        self.context = context
        self.retriever = retriever

    # -- Generation ----------------------------------------------------------

    async def generate(
        self,
        child_id: str,
        *,
        topic: str | None = None,
        level: LearningLevel | None = None,
    ) -> Passage:
        child = await self.context.owned_child(child_id)

        # The child's stored level is the default. A caller may override it —
        # a parent stepping difficulty up or down — but the profile decides
        # unless they do.
        resolved_level = level or LearningLevel(child.get("level", "beginner"))
        resolved_topic = topic or random.choice(list(TOPIC_QUERIES))

        if resolved_topic not in TOPIC_QUERIES:
            raise ValidationError("هذا الموضوع غير متاح", code="unknown_topic")

        query = TOPIC_QUERIES[resolved_topic]

        # Retrieval is CPU-bound (BM25 scoring over ~1,000 documents), so it
        # goes off the event loop like the model calls do.
        references = await asyncio.to_thread(self.retriever.search, query, limit=5)
        context_block = self.retriever.build_context(references)

        payload, _ = await self.context.ai.complete_structured(
            StoryPayload,
            system=READING_SYSTEM_PROMPT,
            user_content=story_prompt(
                topic=resolved_topic,
                query=query,
                character=random.choice(DEFAULT_CHARACTERS),
                context=context_block,
                level=resolved_level.value,
            ),
            actor_key=self.context.actor_key,
            temperature=0.7,
            max_tokens=1600,
            # Server-authored, not child input: the prompt legitimately contains
            # instruction phrasing that the injection screen would flag.
            screen_input=False,
        )

        vocabulary = await self._vocabulary(payload.content)

        story_id = await self._save_story(
            child_id=child_id,
            title=payload.title,
            content=payload.content,
            topic=resolved_topic,
            level=resolved_level,
            vocabulary=vocabulary,
        )

        return Passage(
            story_id=story_id,
            title=payload.title,
            content=payload.content,
            level=resolved_level,
            vocabulary=vocabulary,
        )

    async def _vocabulary(self, story: str) -> list[dict]:
        """Builds the glossary, keeping only words the story contains.

        `explain_words` is instructed to pick words from the story, but
        instruction is not enforcement — a model will occasionally gloss a word
        it expected to be there. A child looking that word up and not finding it
        learns the glossary is unreliable.
        """
        try:
            payload, _ = await self.context.ai.complete_structured(
                VocabularyPayload,
                system=READING_SYSTEM_PROMPT,
                user_content=vocabulary_prompt(story),
                actor_key=self.context.actor_key,
                temperature=0.0,
                screen_input=False,
            )
        except UpstreamError:
            # A missing glossary is a smaller loss than a missing story.
            logger.warning("glossary generation failed; returning the story without it")
            return []

        raw = [{"word": w.word, "meaning": w.meaning} for w in payload.words]

        verdict = verify_story_vocabulary(story, raw)
        if verdict.dropped:
            logger.info("dropped %s glossary entries not in the story", len(verdict.dropped))

        # Drop words the corpus says a child already meets constantly. The
        # prompt asks for this and the model does not reliably comply.
        uncommon = [
            entry for entry in verdict.kept
            if not self.retriever.is_common_word(entry["word"])
        ]
        if len(uncommon) < len(verdict.kept):
            logger.info(
                "dropped %s common words from the glossary",
                len(verdict.kept) - len(uncommon),
            )

        return uncommon[:MAX_GLOSSARY_ENTRIES]

    # -- Questions -----------------------------------------------------------

    async def questions(self, child_id: str, story_id: str) -> list[Question]:
        await self.context.owned_child(child_id)
        story = await self._load_story(child_id, story_id)

        existing = await self.context.db.select(
            "story_questions",
            filters={"story_id": f"eq.{story_id}"},
            order="position.asc",
        )
        if existing:
            return [self._present(row) for row in existing]

        payload, _ = await self.context.ai.complete_structured(
            QuestionsPayload,
            system=READING_SYSTEM_PROMPT,
            user_content=questions_prompt(story["content"]),
            actor_key=self.context.actor_key,
            temperature=0.3,
            max_tokens=1600,
            screen_input=False,
        )

        usable = self._verify(payload)
        if len(usable) < MIN_QUESTIONS:
            # Fewer than three questions is not a comprehension exercise. Better
            # to fail than to hand a child a one-question quiz and record a
            # score against it.
            raise UpstreamError(
                "لم نتمكن من تجهيز الأسئلة. حاول مرة أخرى",
                code="insufficient_questions",
            )

        rows = await self._save_questions(story_id, usable)
        return [self._present(row) for row in rows]

    def _verify(self, payload: QuestionsPayload) -> list[QuestionPayload]:
        """Drops questions a child could not fairly answer.

        `verify_question` catches an answer duplicated among the distractors,
        duplicate distractors, the wrong distractor count, and a question that
        contains its own answer — the same leak `aneeswordgame.py` guards
        against for the word game.
        """
        usable: list[QuestionPayload] = []
        for question in payload.questions:
            verdict = verify_question(
                question.question, question.c_answer, question.w_answer
            )
            if verdict.ok:
                usable.append(question)
            else:
                logger.info("dropped question: %s", ",".join(verdict.reasons))
        return usable

    @staticmethod
    def _present(row: dict) -> Question:
        """Shapes a stored question for the client.

        The correct answer is **not** included, and the options are shuffled
        deterministically per question so the ordering is stable across a
        refresh. Sending the answer key would put it one network inspection
        away; leaving the correct answer always first would be worse.
        """
        options = [row["correct_answer"], *row.get("wrong_answers", [])]
        random.Random(row["id"]).shuffle(options)
        return Question(id=row["id"], question=row["question"], options=options)

    # -- Grading -------------------------------------------------------------

    async def complete(
        self,
        child_id: str,
        story_id: str,
        answers: list[dict],
        *,
        duration_seconds: int | None = None,
    ) -> Grading:
        await self.context.owned_child(child_id)
        await self._load_story(child_id, story_id)

        stored = await self.context.db.select(
            "story_questions",
            filters={"story_id": f"eq.{story_id}"},
            order="position.asc",
        )
        if not stored:
            raise NotFoundError("لم نجد أسئلة لهذه القصة")

        # Graded against what the server stored, never against anything the
        # client sent about correctness.
        by_id = {row["id"]: row for row in stored}
        submitted = {a["question_id"]: a.get("selected", "") for a in answers}

        review: list[dict] = []
        correct_count = 0

        for row in stored:
            chosen = submitted.get(row["id"], "")
            is_correct = chosen.strip() == row["correct_answer"].strip()
            correct_count += is_correct
            review.append({
                "question_id": row["id"],
                "question": row["question"],
                "selected": chosen,
                "correct_answer": row["correct_answer"],
                "is_correct": is_correct,
            })

        total = len(stored)
        score = round(correct_count / total * 100) if total else 0

        await self._save_attempt(
            child_id=child_id, story_id=story_id, total=total,
            correct=correct_count, score=score, duration_seconds=duration_seconds,
        )

        return Grading(
            score=score,
            questions_total=total,
            questions_correct=correct_count,
            feedback=self._feedback(correct_count, total),
            review=review,
        )

    @staticmethod
    def _feedback(correct: int, total: int) -> str:
        if total == 0:
            return ""
        ratio = correct / total
        if ratio == 1:
            return "ممتاز! أجبت على كل الأسئلة إجابة صحيحة 🎉"
        if ratio >= 0.6:
            return f"أحسنت! أجبت على {correct} من {total} 👏"
        # Never framed as failure. Rereading is the next step, not a punishment.
        return "لا بأس! اقرأ القصة مرة أخرى وستلاحظ التفاصيل 📖"

    # -- Persistence ---------------------------------------------------------

    async def _load_story(self, child_id: str, story_id: str) -> dict:
        rows = await self.context.db.select(
            "stories",
            filters={"id": f"eq.{story_id}", "child_id": f"eq.{child_id}"},
            limit=1,
        )
        if not rows:
            raise NotFoundError("لم نجد هذه القصة")
        return rows[0]

    async def _save_story(
        self, *, child_id, title, content, topic, level, vocabulary
    ) -> str:
        rows = await self.context.db.insert(
            "stories",
            {
                "child_id": child_id,
                "title": title or None,
                "content": content,
                "topic": topic,
                "level": level.value,
                "vocabulary": vocabulary,
            },
        )
        if not rows:
            raise UpstreamError("تعذّر حفظ القصة", code="story_not_saved")
        return rows[0]["id"]

    async def _save_questions(
        self, story_id: str, questions: list[QuestionPayload]
    ) -> list[dict]:
        rows = await self.context.db.insert(
            "story_questions",
            [
                {
                    "story_id": story_id,
                    "question": q.question,
                    "correct_answer": q.c_answer,
                    "wrong_answers": q.w_answer,
                    "position": index,
                }
                for index, q in enumerate(questions)
            ],
        )
        return rows or []

    async def _save_attempt(
        self, *, child_id, story_id, total, correct, score, duration_seconds
    ) -> None:
        try:
            await self.context.db.insert(
                "reading_attempts",
                {
                    "child_id": child_id,
                    "story_id": story_id,
                    "questions_total": total,
                    "questions_correct": correct,
                    "score": score,
                    "duration_seconds": duration_seconds,
                },
            )
            await self.context.supabase.request(
                "POST",
                "rpc/touch_child_activity",
                token=self.context.user.token,
                json={
                    "target_child": child_id,
                    "kind": ActivityKind.READING.value,
                    "earned_points": max(5, score // 10),
                    "spent_minutes": max(1, (duration_seconds or 0) // 60),
                },
            )
        except Exception:
            logger.exception("failed to record reading attempt")
