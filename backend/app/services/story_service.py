"""اصنع قصتك — story creation, and مكتبتي — the library.

Owns story composition. `ReadingService` delegates here rather than duplicating
it: a reading passage *is* a story, generated the same way, differing only in
who picks the character and whether the child keeps it.

The child-facing difference is choice. Reading practice picks a topic and
character for them; here they choose both, which is the point of the feature.
"""

from __future__ import annotations

import logging
import random
from dataclasses import dataclass, field
from datetime import datetime

from pydantic import BaseModel, Field

from app.core.errors import NotFoundError, UpstreamError, ValidationError
from app.ml.retrieval import StoryRetriever
from app.models.common import ActivityKind, LearningLevel
from app.prompts.reading import (
    READING_SYSTEM_PROMPT,
    TOPIC_QUERIES,
    story_prompt,
    vocabulary_prompt,
)
from app.services.base import ServiceContext
from app.verification.grounding import verify_story_vocabulary

logger = logging.getLogger(__name__)

# Characters a child can choose from.
#
# An allowlist, not free text, and that is a safety decision rather than a
# convenience. The character string is interpolated directly into the story
# prompt, so accepting arbitrary input would hand a child — or anyone with the
# device — a direct channel into it. `ai_service` screens child input for
# injection, but the story prompt is sent with `screen_input=False` because it
# legitimately contains instruction phrasing; the allowlist is what keeps that
# safe.
#
# فهد is deliberately absent: the original prompt warns against names a child
# could read as an animal rather than a person.
CHARACTERS: list[str] = [
    "أرنب", "أسد", "غزال", "نمر", "قطة", "فيل", "بومة",
    "دب", "ثعلب", "بطريق", "زرافة", "سلحفاة", "عصفور", "دلفين",
]

MAX_GLOSSARY_ENTRIES = 6
LIBRARY_PAGE_SIZE = 50


class StoryPayload(BaseModel):
    title: str = ""
    content: str = Field(min_length=1)


class VocabularyEntry(BaseModel):
    word: str = ""
    meaning: str = ""


class VocabularyPayload(BaseModel):
    words: list[VocabularyEntry] = Field(default_factory=list)


@dataclass(frozen=True, slots=True)
class Story:
    id: str
    title: str
    content: str
    topic: str | None
    character: str | None
    level: LearningLevel
    vocabulary: list[dict] = field(default_factory=list)
    is_favorite: bool = False
    created_at: datetime | None = None


class StoryService:
    """Creates stories and manages the child's library."""

    def __init__(self, context: ServiceContext, retriever: StoryRetriever) -> None:
        self.context = context
        self.retriever = retriever

    # -- Creation ------------------------------------------------------------

    async def create(
        self,
        child_id: str,
        *,
        topic: str,
        character: str,
        level: LearningLevel | None = None,
    ) -> Story:
        """The child-facing path: they picked the topic and the character."""
        if topic not in TOPIC_QUERIES:
            raise ValidationError("هذا الموضوع غير متاح", code="unknown_topic")
        if character not in CHARACTERS:
            raise ValidationError("هذه الشخصية غير متاحة", code="unknown_character")

        return await self.compose(
            child_id, topic=topic, character=character, level=level
        )

    async def compose(
        self,
        child_id: str,
        *,
        topic: str | None = None,
        character: str | None = None,
        level: LearningLevel | None = None,
    ) -> Story:
        """Generates, verifies, and saves a story.

        Shared by `create` and by `ReadingService.generate`, which passes no
        character and lets one be chosen.
        """
        child = await self.context.owned_child(child_id)

        resolved_level = level or LearningLevel(child.get("level", "beginner"))
        resolved_topic = topic or random.choice(list(TOPIC_QUERIES))
        resolved_character = character or random.choice(CHARACTERS)

        if resolved_topic not in TOPIC_QUERIES:
            raise ValidationError("هذا الموضوع غير متاح", code="unknown_topic")
        if resolved_character not in CHARACTERS:
            raise ValidationError("هذه الشخصية غير متاحة", code="unknown_character")

        import asyncio

        query = TOPIC_QUERIES[resolved_topic]
        references = await asyncio.to_thread(self.retriever.search, query, limit=5)

        payload, _ = await self.context.ai.complete_structured(
            StoryPayload,
            system=READING_SYSTEM_PROMPT,
            user_content=story_prompt(
                topic=resolved_topic,
                query=query,
                character=resolved_character,
                context=self.retriever.build_context(references),
                level=resolved_level.value,
            ),
            actor_key=self.context.actor_key,
            temperature=0.7,
            max_tokens=1600,
            # Server-authored. The prompt legitimately contains instruction
            # phrasing; the character and topic allowlists above are what make
            # skipping the injection screen safe.
            screen_input=False,
        )

        vocabulary = await self._glossary(payload.content)

        rows = await self.context.db.insert(
            "stories",
            {
                "child_id": child_id,
                "title": payload.title or None,
                "content": payload.content,
                "topic": resolved_topic,
                "character": resolved_character,
                "level": resolved_level.value,
                "vocabulary": vocabulary,
            },
        )
        if not rows:
            raise UpstreamError("تعذّر حفظ القصة", code="story_not_saved")

        await self._record_activity(child_id)

        return Story(
            id=rows[0]["id"],
            title=payload.title,
            content=payload.content,
            topic=resolved_topic,
            character=resolved_character,
            level=resolved_level,
            vocabulary=vocabulary,
        )

    async def _glossary(self, story: str) -> list[dict]:
        """Glossary, grounded in the story and filtered by corpus frequency.

        Same treatment as the reading companion: the model glosses words that
        are not in the story, and glosses common ones the prompt told it to
        skip. See docs/reading.md for the measurements.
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
            logger.warning("glossary generation failed; keeping the story")
            return []

        raw = [{"word": w.word, "meaning": w.meaning} for w in payload.words]
        grounded = verify_story_vocabulary(story, raw).kept
        uncommon = [
            entry for entry in grounded
            if not self.retriever.is_common_word(entry["word"])
        ]
        return uncommon[:MAX_GLOSSARY_ENTRIES]

    # -- Library -------------------------------------------------------------

    async def library(
        self, child_id: str, *, favorites_only: bool = False
    ) -> list[Story]:
        """مكتبتي — everything this child has made, newest first."""
        await self.context.owned_child(child_id)

        filters = {"child_id": f"eq.{child_id}"}
        if favorites_only:
            filters["is_favorite"] = "eq.true"

        rows = await self.context.db.select(
            "stories",
            filters=filters,
            order="created_at.desc",
            limit=LIBRARY_PAGE_SIZE,
        )
        return [self._to_story(row) for row in rows]

    async def stored(self, child_id: str, story_id: str) -> Story:
        """One saved story — what a replayed create or passage request returns."""
        await self.context.owned_child(child_id)
        rows = await self.context.db.select(
            "stories",
            filters={"id": f"eq.{story_id}", "child_id": f"eq.{child_id}"},
            limit=1,
        )
        if not rows:
            raise NotFoundError("لم نجد هذه القصة")
        return self._to_story(rows[0])

    async def toggle_favorite(self, child_id: str, story_id: str) -> Story:
        """Flips the favourite flag.

        The current value is read rather than taken from the client, so two
        rapid taps cannot leave the flag inverted relative to what the child
        sees.
        """
        await self.context.owned_child(child_id)

        rows = await self.context.db.select(
            "stories",
            filters={"id": f"eq.{story_id}", "child_id": f"eq.{child_id}"},
            limit=1,
        )
        if not rows:
            raise NotFoundError("لم نجد هذه القصة")

        updated = await self.context.db.update(
            "stories",
            filters={"id": f"eq.{story_id}", "child_id": f"eq.{child_id}"},
            payload={"is_favorite": not rows[0].get("is_favorite", False)},
        )
        return self._to_story(updated[0] if updated else rows[0])

    @staticmethod
    def _to_story(row: dict) -> Story:
        vocabulary = row.get("vocabulary") or []
        if not isinstance(vocabulary, list):
            vocabulary = []
        return Story(
            id=row["id"],
            title=row.get("title") or "",
            content=row.get("content", ""),
            topic=row.get("topic"),
            character=row.get("character"),
            level=LearningLevel(row.get("level", "beginner")),
            vocabulary=vocabulary,
            is_favorite=bool(row.get("is_favorite", False)),
            created_at=row.get("created_at"),
        )

    async def _record_activity(self, child_id: str) -> None:
        try:
            await self.context.supabase.request(
                "POST",
                "rpc/touch_child_activity",
                # Service role: the database no longer lets a parent's token
                # call this (0010). Ownership was checked above.
                token=self.context.service_token,
                json={
                    "target_child": child_id,
                    "kind": ActivityKind.STORY.value,
                    "earned_points": 15,
                    # Time is no longer guessed here. The app times how long
                    # the activity was on screen and reports it once, through
                    # POST /progress/time — see ProgressService.record_time.
                    "spent_minutes": 0,
                },
            )
        except Exception:
            logger.warning("failed to record story activity", exc_info=True)
