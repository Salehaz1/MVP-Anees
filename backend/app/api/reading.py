"""رفيق القراءة — reading companion.

Contract fixed in Phase 6; implemented in Phase 11 over the existing
`src/rag.py` StoryGenerator.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends
from pydantic import Field

from app.core.errors import NotImplementedYetError
from app.core.security import CurrentUser, current_user
from app.models import AneesModel, ChildScopedRequest, LearningLevel

router = APIRouter(prefix="/reading", tags=["reading"])


class ReadingGenerateRequest(ChildScopedRequest):
    topic: str | None = None
    level: LearningLevel | None = None


class VocabularyItem(AneesModel):
    word: str
    meaning: str


class ReadingPassage(AneesModel):
    story_id: str
    title: str | None = None
    content: str
    vocabulary: list[VocabularyItem] = []
    level: LearningLevel


class ReadingQuestion(AneesModel):
    id: str
    question: str
    options: list[str] = Field(min_length=2, max_length=6)


class ReadingQuestionsRequest(ChildScopedRequest):
    story_id: str


class ReadingQuestionsResponse(AneesModel):
    story_id: str
    questions: list[ReadingQuestion]


class ReadingAnswer(AneesModel):
    question_id: str
    selected: str


class ReadingCompleteRequest(ChildScopedRequest):
    story_id: str
    answers: list[ReadingAnswer]
    duration_seconds: int | None = Field(default=None, ge=0)


class ReadingCompleteResponse(AneesModel):
    score: int = Field(ge=0, le=100)
    questions_total: int
    questions_correct: int
    feedback: str = ""


@router.post("/generate", response_model=ReadingPassage, summary="Generate a passage")
async def generate(
    payload: ReadingGenerateRequest,
    user: CurrentUser = Depends(current_user),
) -> ReadingPassage:
    raise NotImplementedYetError()


@router.post("/questions", response_model=ReadingQuestionsResponse, summary="Comprehension questions")
async def questions(
    payload: ReadingQuestionsRequest,
    user: CurrentUser = Depends(current_user),
) -> ReadingQuestionsResponse:
    raise NotImplementedYetError()


@router.post("/complete", response_model=ReadingCompleteResponse, summary="Submit answers")
async def complete(
    payload: ReadingCompleteRequest,
    user: CurrentUser = Depends(current_user),
) -> ReadingCompleteResponse:
    """Grading happens here, never on the client.

    The correct answers are deliberately absent from the `/questions` response
    — sending them would let anyone read the answer key straight out of the
    network response.
    """
    raise NotImplementedYetError()
