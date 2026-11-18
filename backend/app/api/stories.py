"""اصنع قصتك — story creation, and مكتبتي — the library."""

from __future__ import annotations

from datetime import datetime

from fastapi import APIRouter, Depends, Query, Request
from pydantic import Field

from app.core.security import CurrentUser, current_user
from app.models import AneesModel, ChildScopedRequest, LearningLevel
from app.prompts.reading import TOPIC_QUERIES
from app.services.base import service_context
from app.services.credit_service import FeatureGate, feature_gate, no_replay, ref, ref_id
from app.services.entitlement_service import Feature, Operation
from app.services.story_service import CHARACTERS, StoryService

router = APIRouter(prefix="/stories", tags=["stories"])


class StoryCreateRequest(ChildScopedRequest):
    """What the child chose.

    Both fields are validated against allowlists in the service. They are
    interpolated into the story prompt, so free text would be a direct channel
    into it.
    """

    topic: str = Field(description="One of the values from GET /stories/topics")
    character: str = Field(description="One of the values from GET /stories/characters")
    level: LearningLevel | None = None


class VocabularyItem(AneesModel):
    word: str
    meaning: str


class Story(AneesModel):
    id: str
    title: str | None = None
    content: str
    topic: str | None = None
    character: str | None = None
    level: LearningLevel
    vocabulary: list[VocabularyItem] = []
    is_favorite: bool = False
    created_at: datetime | None = None


def _present(story) -> Story:
    return Story(
        id=story.id,
        title=story.title or None,
        content=story.content,
        topic=story.topic,
        character=story.character,
        level=story.level,
        vocabulary=[VocabularyItem(**item) for item in story.vocabulary],
        is_favorite=story.is_favorite,
        created_at=story.created_at,
    )


@router.get("/topics", response_model=list[str], summary="Available topics")
async def topics(user: CurrentUser = Depends(current_user)) -> list[str]:
    """The eight values the retrieval corpus is built around.

    Constrained rather than free text: an arbitrary topic would retrieve nothing
    useful *and* would be untrusted input heading for a prompt.
    """
    return list(TOPIC_QUERIES)


@router.get("/characters", response_model=list[str], summary="Available characters")
async def characters(user: CurrentUser = Depends(current_user)) -> list[str]:
    """Characters the child can choose as the story's hero."""
    return CHARACTERS


@router.post("", response_model=Story, summary="Create a story")
async def create(
    request: Request,
    payload: StoryCreateRequest,
    user: CurrentUser = Depends(current_user),
    gate: FeatureGate = Depends(feature_gate),
) -> Story:
    """Generates a story from the child's chosen topic and character.

    اصنع قصتك: plan feature `story_creation`, metered as `story_generation`.
    Requires an Idempotency-Key header; a retry returns the saved story.
    """
    service = StoryService(service_context(request, user), request.app.state.retriever)
    story = await gate.run(
        child_id=payload.child_id,
        feature=Feature.STORY_CREATION,
        operation=Operation.STORY_GENERATION,
        work=lambda: service.create(
            payload.child_id,
            topic=payload.topic,
            character=payload.character,
            level=payload.level,
        ),
        result_ref=lambda s: ref("story", s.id),
        replay=lambda r: service.stored(payload.child_id, ref_id(r, "story")),
    )
    return _present(story)


@router.get("", response_model=list[Story], summary="The child's library")
async def library(
    request: Request,
    child_id: str = Query(..., min_length=1),
    favorites_only: bool = Query(False),
    user: CurrentUser = Depends(current_user),
) -> list[Story]:
    """مكتبتي — everything this child has made, newest first."""
    service = StoryService(service_context(request, user), request.app.state.retriever)
    stories = await service.library(child_id, favorites_only=favorites_only)
    return [_present(story) for story in stories]


@router.post("/{story_id}/favorite", response_model=Story, summary="Toggle favourite")
async def toggle_favorite(
    request: Request,
    story_id: str,
    child_id: str = Query(..., min_length=1),
    user: CurrentUser = Depends(current_user),
) -> Story:
    """Flips the favourite flag.

    The new value is derived from what is stored, not from the client, so two
    rapid taps cannot leave it inverted relative to what the child sees.
    """
    service = StoryService(service_context(request, user), request.app.state.retriever)
    return _present(await service.toggle_favorite(child_id, story_id))
