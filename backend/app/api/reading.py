"""رفيق القراءة — reading companion."""

from __future__ import annotations

from fastapi import APIRouter, Depends, Request
from pydantic import Field

from app.core.security import CurrentUser, current_user
from app.models import AneesModel, ChildScopedRequest, LearningLevel
from app.services.base import service_context
from app.services.reading_service import ReadingService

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


class AnswerReview(AneesModel):
    """Per-question result, returned only after the child has committed.

    The correct answer appears here and nowhere earlier — sending it with the
    questions would put the answer key one network inspection away.
    """

    question_id: str
    question: str
    selected: str
    correct_answer: str
    is_correct: bool


class ReadingCompleteResponse(AneesModel):
    score: int = Field(ge=0, le=100)
    questions_total: int
    questions_correct: int
    feedback: str = ""
    review: list[AnswerReview] = []


@router.post("/generate", response_model=ReadingPassage, summary="Generate a passage")
async def generate(
    request: Request,
    payload: ReadingGenerateRequest,
    user: CurrentUser = Depends(current_user),
) -> ReadingPassage:
    """Generates a passage at the child's reading level.

    The level comes from the child's profile unless the caller overrides it.
    """
    service = ReadingService(service_context(request, user), request.app.state.retriever)
    passage = await service.generate(
        payload.child_id, topic=payload.topic, level=payload.level
    )
    return ReadingPassage(
        story_id=passage.story_id,
        title=passage.title or None,
        content=passage.content,
        vocabulary=[VocabularyItem(**item) for item in passage.vocabulary],
        level=passage.level,
    )


@router.post("/questions", response_model=ReadingQuestionsResponse, summary="Comprehension questions")
async def questions(
    request: Request,
    payload: ReadingQuestionsRequest,
    user: CurrentUser = Depends(current_user),
) -> ReadingQuestionsResponse:
    """Comprehension questions for a passage.

    Generated once and stored, so a child who reopens the passage sees the same
    questions rather than a fresh set. Correct answers stay server-side.
    """
    service = ReadingService(service_context(request, user), request.app.state.retriever)
    items = await service.questions(payload.child_id, payload.story_id)
    return ReadingQuestionsResponse(
        story_id=payload.story_id,
        questions=[
            ReadingQuestion(id=q.id, question=q.question, options=q.options)
            for q in items
        ],
    )


@router.post("/complete", response_model=ReadingCompleteResponse, summary="Submit answers")
async def complete(
    request: Request,
    payload: ReadingCompleteRequest,
    user: CurrentUser = Depends(current_user),
) -> ReadingCompleteResponse:
    """Grades the child's answers.

    Graded against what the server stored, never against anything the client
    says about correctness — and the answer key is absent from `/questions` for
    the same reason.
    """
    service = ReadingService(service_context(request, user), request.app.state.retriever)
    grading = await service.complete(
        payload.child_id,
        payload.story_id,
        [answer.model_dump() for answer in payload.answers],
        duration_seconds=payload.duration_seconds,
    )
    return ReadingCompleteResponse(
        score=grading.score,
        questions_total=grading.questions_total,
        questions_correct=grading.questions_correct,
        feedback=grading.feedback,
        review=[AnswerReview(**item) for item in grading.review],
    )
