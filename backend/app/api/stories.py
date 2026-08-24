"""اصنع قصتك and مكتبتي — story generation and library.

Contract fixed in Phase 6; implemented in Phase 12 over `src/rag.py`.
"""

from __future__ import annotations

from datetime import datetime

from fastapi import APIRouter, Depends, Query
from pydantic import Field

from app.core.errors import NotImplementedYetError
from app.core.security import CurrentUser, current_user
from app.models import AneesModel, ChildScopedRequest, LearningLevel

router = APIRouter(prefix="/stories", tags=["stories"])

# The eight values StoryGenerator.topic_queries already supports. Constrained
# rather than free text: the retrieval corpus is built around these, and an
# arbitrary topic would also be an untrusted string heading for a prompt.
STORY_TOPICS = [
    "الصداقة", "الصدق", "التعاون", "احترام الوالدين",
    "مساعدة الآخرين", "المسؤولية", "التسامح", "النظافة",
]


class StoryCreateRequest(ChildScopedRequest):
    topic: str = Field(description="One of the supported values in STORY_TOPICS")
    character: str = Field(min_length=1, max_length=40)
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


@router.get("/topics", response_model=list[str], summary="Available topics")
async def topics(user: CurrentUser = Depends(current_user)) -> list[str]:
    return STORY_TOPICS


@router.post("", response_model=Story, summary="Generate a story")
async def create(
    payload: StoryCreateRequest,
    user: CurrentUser = Depends(current_user),
) -> Story:
    raise NotImplementedYetError()


@router.get("", response_model=list[Story], summary="The child's library")
async def library(
    child_id: str = Query(..., min_length=1),
    favorites_only: bool = Query(False),
    user: CurrentUser = Depends(current_user),
) -> list[Story]:
    raise NotImplementedYetError()


@router.post("/{story_id}/favorite", response_model=Story, summary="Toggle favourite")
async def toggle_favorite(
    story_id: str,
    child_id: str = Query(..., min_length=1),
    user: CurrentUser = Depends(current_user),
) -> Story:
    raise NotImplementedYetError()
