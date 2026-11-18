"""لعبة الكلمات — the Arabic word game.

Wraps `src/aneeswordgame.py`. Reused verbatim: the question rules, the
self-check block, the distractor rules with their تعاون worked example, and the
gender-agreement lookup table.

Two things changed, both forced by cost.

**One model call per question instead of four.** The original generates the
question, then the distractors, then verifies the options, then sometimes
regenerates the rejected ones. At ten questions that is forty round trips at the
moment a child presses start, and Groq's free tier returns 429 after a handful.
The question and its distractors are requested together and verified locally.

**Questions are cached.** The word bank is 100 fixed curated words, so a
question generated for شجاع serves every child who ever meets that word.
Generation becomes a one-time cost per word instead of a per-game one.

The verification the original spends a model call on is done locally by
`verify_question`, which already catches every case that pass was looking for:
the answer leaking into the question, the answer repeated among the distractors,
duplicates, and the wrong count.
"""

from __future__ import annotations

import asyncio
import csv
import json
import logging
import pathlib
import random
from dataclasses import dataclass, field

from pydantic import BaseModel, Field

from app.core.errors import NotFoundError, UpstreamError, ValidationError
from app.models.common import ActivityKind
from app.prompts.game import (
    GAME_SYSTEM_PROMPT,
    fix_gender_agreement,
    question_prompt,
)
from app.services.base import ServiceContext
from app.verification.arabic import normalize
from app.verification.grounding import verify_question

logger = logging.getLogger(__name__)

WORD_BANK_FILENAME = "Anees_Curated_Word_Bank.csv"
CURATED_QUESTIONS_FILENAME = "questions.json"


def _word_bank_path() -> pathlib.Path:
    from app.core.config import get_settings

    return get_settings().resolved_datasets_dir / WORD_BANK_FILENAME


def _curated_questions_path() -> pathlib.Path:
    from app.core.config import get_settings

    return get_settings().resolved_datasets_dir / CURATED_QUESTIONS_FILENAME

DEFAULT_QUESTION_COUNT = 10
MAX_QUESTION_COUNT = 20
POINTS_PER_CORRECT = 10

# How many questions to generate in one go when the cache is short. Bounded
# because each is a model call and a child is waiting; the rest of the round is
# filled from cache.
MAX_GENERATED_PER_ROUND = 3


@dataclass(frozen=True, slots=True)
class WordEntry:
    word: str
    meaning: str
    source: str = ""


class WordBank:
    """The 100 curated words, loaded once.

    Read with `utf-8-sig`: the file carries a BOM, which without it becomes part
    of the first column name and makes the lookup silently fail.
    """

    def __init__(self, path: pathlib.Path | None = None) -> None:
        self._path = path or _word_bank_path()
        self._entries: list[WordEntry] = []

    @property
    def is_ready(self) -> bool:
        return bool(self._entries)

    def __len__(self) -> int:
        return len(self._entries)

    def load(self) -> None:
        if self._entries:
            return
        if not self._path.exists():
            raise FileNotFoundError(f"word bank not found: {self._path}")

        with open(self._path, encoding="utf-8-sig", newline="") as handle:
            for row in csv.DictReader(handle):
                word = (row.get("الكلمة") or "").strip()
                meaning = (row.get("المعنى المرجعي") or "").strip()
                if word and meaning:
                    self._entries.append(
                        WordEntry(word, meaning, (row.get("مصدر المعنى") or "").strip())
                    )

        if not self._entries:
            raise ValueError("word bank is empty")
        logger.info("word bank loaded (%s words)", len(self._entries))

    def sample(self, count: int) -> list[WordEntry]:
        return random.sample(self._entries, min(count, len(self._entries)))

    def find(self, word: str) -> WordEntry | None:
        target = normalize(word)
        return next((e for e in self._entries if normalize(e.word) == target), None)


class CuratedQuestionBank:
    """The team's hand-written questions from `datasets/questions.json`.

    This file is the source of truth for لعبة الكلمات. Each record already
    carries the question, four options, and the answer, so nothing here is
    generated, rephrased, or re-scored — the round is served exactly as the
    team wrote it.

    It takes priority over the generated cache. Generation still exists for the
    case where a round asks for more distinct questions than the file holds,
    but with 100 curated records and a 10-question round it should not be
    reached in normal use.
    """

    def __init__(self, path: pathlib.Path | None = None) -> None:
        self._path = path or _curated_questions_path()
        self._rows: list[dict] = []

    @property
    def is_ready(self) -> bool:
        return bool(self._rows)

    def __len__(self) -> int:
        return len(self._rows)

    def load(self) -> None:
        if self._rows:
            return
        if not self._path.exists():
            # Not fatal: the generated path still works. Logged loudly because
            # serving generated questions when curated ones exist is exactly
            # the drift this bank is meant to prevent.
            logger.warning("curated questions not found: %s", self._path)
            return

        with open(self._path, encoding="utf-8") as handle:
            records = json.load(handle)

        for record in records:
            word = (record.get("word") or "").strip()
            question = (record.get("question") or "").strip()
            answer = (record.get("answer") or "").strip()
            options = [str(o).strip() for o in record.get("options") or []]

            # A record whose answer is absent from its own options would send
            # the child a question no choice can satisfy. Skip rather than
            # serve it.
            if not (word and question and answer) or answer not in options:
                logger.warning("skipping malformed curated question: %r", word)
                continue

            self._rows.append(
                {
                    "word": word,
                    "question": question,
                    "correct_answer": answer,
                    "wrong_answers": [o for o in options if o != answer],
                }
            )

        logger.info("curated questions loaded (%s)", len(self._rows))

    def sample(self, count: int) -> list[dict]:
        picked = random.sample(self._rows, min(count, len(self._rows)))
        # Copied because `_record_answers_scaffold` stamps an `id` onto each row
        # it is handed, which would otherwise mutate the shared bank.
        return [dict(row) for row in picked]


class GeneratedQuestion(BaseModel):
    question: str = ""
    distractors: list[str] = Field(default_factory=list)


@dataclass(frozen=True, slots=True)
class GameQuestion:
    """One question as the child sees it. No answer key."""

    id: str
    question: str
    options: list[str]


@dataclass(frozen=True, slots=True)
class GameSession:
    session_id: str
    questions: list[GameQuestion]


@dataclass(frozen=True, slots=True)
class AnswerOutcome:
    is_correct: bool
    correct_answer: str
    points_awarded: int


@dataclass(frozen=True, slots=True)
class GameSummary:
    session_id: str
    questions_total: int
    questions_correct: int
    score: int
    accuracy: int
    feedback: str
    achievements_unlocked: list[str] = field(default_factory=list)


class GameService:
    """Runs a round of لعبة الكلمات."""

    def __init__(
        self,
        context: ServiceContext,
        word_bank: WordBank,
        curated: CuratedQuestionBank | None = None,
    ) -> None:
        self.context = context
        self.word_bank = word_bank
        self.curated = curated

    # -- Starting a round ----------------------------------------------------

    async def start(self, child_id: str, question_count: int = DEFAULT_QUESTION_COUNT) -> GameSession:
        await self.context.owned_child(child_id)

        # Either source can carry a round on its own. Refusing because the CSV
        # is missing while 100 curated questions are loaded would take the game
        # down for no reason.
        curated_ready = self.curated is not None and self.curated.is_ready
        if not (curated_ready or self.word_bank.is_ready):
            raise UpstreamError("اللعبة غير متاحة حاليًا", code="word_bank_unavailable")

        count = max(1, min(question_count, MAX_QUESTION_COUNT))
        prepared = await self._collect_questions(count)

        if len(prepared) < 1:
            raise UpstreamError("لم نتمكن من تجهيز الأسئلة", code="no_questions")

        session_id = await self._open_session(child_id, len(prepared))
        await self._record_answers_scaffold(session_id, prepared)

        return GameSession(
            session_id=session_id,
            questions=[self._present(row) for row in prepared],
        )

    async def _collect_questions(self, count: int) -> list[dict]:
        """Curated questions first, then the cache, then generation.

        The order is the point. `datasets/questions.json` is what the team
        actually wrote, so it is served before anything a model produced.
        """
        chosen: list[dict] = []
        used_words: set[str] = set()

        if self.curated is not None and self.curated.is_ready:
            for row in self.curated.sample(count):
                if row["word"] in used_words:
                    continue
                chosen.append(row)
                used_words.add(row["word"])
                if len(chosen) == count:
                    return chosen

        cached = await self._read_cache(limit=count * 3)
        random.shuffle(cached)

        for row in cached:
            if row["word"] in used_words:
                continue
            chosen.append(row)
            used_words.add(row["word"])
            if len(chosen) == count:
                return chosen

        # Cache short. Generate a bounded number rather than making the child
        # wait on a full round of model calls.
        shortfall = min(count - len(chosen), MAX_GENERATED_PER_ROUND)
        if shortfall > 0:
            candidates = [
                entry for entry in self.word_bank.sample(shortfall * 4)
                if entry.word not in used_words
            ][:shortfall]

            generated = await asyncio.gather(
                *(self._generate(entry) for entry in candidates),
                return_exceptions=True,
            )
            for result in generated:
                if isinstance(result, dict):
                    chosen.append(result)
                elif isinstance(result, Exception):
                    logger.info("question generation failed: %s", type(result).__name__)

        return chosen

    async def _generate(self, entry: WordEntry) -> dict | None:
        """Generates and caches one question."""
        payload, _ = await self.context.ai.complete_structured(
            GeneratedQuestion,
            system=GAME_SYSTEM_PROMPT,
            user_content=question_prompt(entry.word, entry.meaning),
            actor_key=self.context.actor_key,
            temperature=0.3,
            max_tokens=800,
            # Server-authored from a curated word bank, not child input.
            screen_input=False,
        )

        question = fix_gender_agreement(payload.question.strip())
        distractors = [d.strip() for d in payload.distractors if d.strip()]

        verdict = verify_question(question, entry.word, distractors)
        if not verdict.ok:
            # Same checks the original spends a model call on: the answer
            # leaking into the question, the answer repeated among the
            # distractors, duplicates, wrong count.
            logger.info(
                "rejected generated question for %s: %s",
                entry.word, ",".join(verdict.reasons),
            )
            return None

        # A distractor of more than one word breaks the layout and, per the
        # original's "مهم جدًا" rule, reads as a phrase rather than a choice.
        if any(" " in distractor for distractor in distractors):
            logger.info("rejected question for %s: multi-word distractor", entry.word)
            return None

        row = {
            "word": entry.word,
            "meaning": entry.meaning,
            "question": question,
            "correct_answer": entry.word,
            "wrong_answers": distractors,
        }
        await self._write_cache(row)
        return row

    async def session_child(self, session_id: str) -> str:
        """The child a round belongs to — RLS already limits this to the
        caller's own rounds — so answering and finishing can check the child
        is still active."""
        rows = await self.context.db.select(
            "game_sessions", columns="child_id", filters={"id": f"eq.{session_id}"}, limit=1
        )
        if not rows:
            raise NotFoundError("لم نجد هذه الجولة")
        return rows[0]["child_id"]

    # -- Answering -----------------------------------------------------------

    async def answer(
        self, session_id: str, question_id: str, selected: str
    ) -> AnswerOutcome:
        """Grades one answer against what the server stored."""
        rows = await self.context.db.select(
            "game_answers",
            filters={"id": f"eq.{question_id}", "session_id": f"eq.{session_id}"},
            limit=1,
        )
        if not rows:
            raise NotFoundError("لم نجد هذا السؤال")

        stored = rows[0]
        # Compared on normalised text so a child is not marked wrong for a
        # hamza the option list itself rendered differently.
        is_correct = normalize(selected.strip()) == normalize(stored["correct_answer"])

        await self.context.db.update(
            "game_answers",
            filters={"id": f"eq.{question_id}"},
            payload={"selected_answer": selected.strip(), "is_correct": is_correct},
        )

        return AnswerOutcome(
            is_correct=is_correct,
            correct_answer=stored["correct_answer"],
            points_awarded=POINTS_PER_CORRECT if is_correct else 0,
        )

    # -- Finishing -----------------------------------------------------------

    async def complete(
        self, session_id: str, *, duration_seconds: int | None = None
    ) -> GameSummary:
        rows = await self.context.db.select(
            "game_answers", filters={"session_id": f"eq.{session_id}"}
        )
        if not rows:
            raise NotFoundError("لم نجد هذه الجولة")

        sessions = await self.context.db.select(
            "game_sessions", filters={"id": f"eq.{session_id}"}, limit=1
        )
        if not sessions:
            raise NotFoundError("لم نجد هذه الجولة")
        child_id = sessions[0]["child_id"]

        total = len(rows)
        # Scored from what the server recorded per answer, never from a total
        # the client reports.
        correct = sum(1 for row in rows if row.get("is_correct"))
        score = correct * POINTS_PER_CORRECT
        accuracy = round(correct / total * 100) if total else 0

        await self.context.db.update(
            "game_sessions",
            filters={"id": f"eq.{session_id}"},
            payload={
                "questions_total": total,
                "questions_correct": correct,
                "score": score,
                "duration_seconds": duration_seconds,
                "completed_at": "now()",
            },
        )
        await self._record_activity(child_id, score)

        # Evaluated here rather than only on the achievements screen, so a child
        # who just hit 90% is told at the moment it happened.
        from app.services.achievement_service import AchievementService

        unlocked = await AchievementService(self.context).evaluate(child_id)

        return GameSummary(
            session_id=session_id,
            questions_total=total,
            questions_correct=correct,
            score=score,
            accuracy=accuracy,
            feedback=self._feedback(accuracy),
            achievements_unlocked=unlocked,
        )

    @staticmethod
    def _feedback(accuracy: int) -> str:
        if accuracy >= 90:
            return "رائع! أنت بطل الكلمات 🏆"
        if accuracy >= 60:
            return f"أحسنت! أصبت {accuracy}% من الأسئلة 👏"
        return "كل محاولة تعلّمك كلمة جديدة! جرّب جولة أخرى 🌱"

    # -- Storage -------------------------------------------------------------

    @staticmethod
    def _present(row: dict) -> GameQuestion:
        """Shapes a question for the client — options only, no key.

        Shuffled deterministically per row id so the ordering is stable if the
        child returns to a question, while never leaving the answer in a fixed
        position.
        """
        options = [row["correct_answer"], *row["wrong_answers"]]
        random.Random(str(row.get("id", row["question"]))).shuffle(options)
        return GameQuestion(
            id=str(row.get("id", "")), question=row["question"], options=options
        )

    async def _read_cache(self, *, limit: int) -> list[dict]:
        try:
            return await self.context.db.select("word_game_questions", limit=limit)
        except Exception:
            logger.warning("question cache unreadable", exc_info=True)
            return []

    async def _write_cache(self, row: dict) -> None:
        """Writes to the shared bank with the service role.

        This is reference content owned by no child, and clients deliberately
        have no insert policy on the table — so the write needs the role that
        bypasses RLS. A failure here is not fatal: the question still works for
        this round, it just is not reused.
        """
        try:
            await self.context.supabase.as_service().insert("word_game_questions", row)
        except Exception:
            logger.info("could not cache generated question", exc_info=True)

    async def _open_session(self, child_id: str, total: int) -> str:
        rows = await self.context.db.insert(
            "game_sessions", {"child_id": child_id, "questions_total": total}
        )
        if not rows:
            raise UpstreamError("تعذّر بدء الجولة", code="session_not_started")
        return rows[0]["id"]

    async def _record_answers_scaffold(self, session_id: str, prepared: list[dict]) -> None:
        """Writes one unanswered row per question.

        The answer key lands here, server-side, at the moment the round starts.
        That is what lets grading compare against something the client never
        saw, and it gives every question a stable id to answer against.
        """
        rows = await self.context.db.insert(
            "game_answers",
            [
                {
                    "session_id": session_id,
                    "word": row["word"],
                    "question": row["question"],
                    "correct_answer": row["correct_answer"],
                    "is_correct": False,
                    "position": index,
                }
                for index, row in enumerate(prepared)
            ],
        )
        # Matched on `position`, not on the order the insert came back in.
        #
        # A bulk insert's returned representation is not promised to be in the
        # order it was sent. If it ever came back reordered, `zip` would staple
        # question 3's id onto question 1, and the child would then be graded
        # against a different question's answer key — every answer wrong for no
        # reason the child could see. `position` is written on the way in, so
        # it is the thing to trust.
        by_position = {
            row["position"]: row["id"]
            for row in rows
            if row.get("position") is not None and row.get("id")
        }
        if len(by_position) == len(prepared):
            for index, prepared_row in enumerate(prepared):
                prepared_row["id"] = by_position[index]
            return

        # The column was not echoed back. Fall back to order rather than
        # leaving the round without ids, but say so — grading depends on this.
        logger.warning("game_answers insert did not echo position; falling back to order")
        for prepared_row, stored in zip(prepared, rows):
            prepared_row["id"] = stored["id"]

    async def _record_activity(self, child_id: str, score: int) -> None:
        try:
            await self.context.supabase.request(
                "POST",
                "rpc/touch_child_activity",
                # Service role: the database no longer lets a parent's token
                # call this (0010). Ownership was checked above.
                token=self.context.service_token,
                json={
                    "target_child": child_id,
                    "kind": ActivityKind.GAME.value,
                    "earned_points": max(5, score // 2),
                    # Time is no longer guessed here. The app times how long
                    # the activity was on screen and reports it once, through
                    # POST /progress/time — see ProgressService.record_time.
                    "spent_minutes": 0,
                },
            )
        except Exception:
            logger.warning("failed to record game activity", exc_info=True)
