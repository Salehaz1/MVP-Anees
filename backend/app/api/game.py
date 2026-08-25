"""لعبة الكلمات — the Arabic word game."""

from __future__ import annotations

from fastapi import APIRouter, Depends, Request
from pydantic import Field

from app.core.security import CurrentUser, current_user
from app.models import AneesModel, ChildScopedRequest
from app.services.base import service_context
from app.services.game_service import GameService

router = APIRouter(prefix="/game", tags=["game"])


class GameStartRequest(ChildScopedRequest):
    question_count: int = Field(default=10, ge=1, le=20)


class GameQuestion(AneesModel):
    """One multiple-choice question.

    Note what is absent: the correct answer. Options are shuffled server-side
    and the key stays on the server — otherwise the answer is one network
    inspection away.
    """

    id: str
    question: str
    options: list[str] = Field(min_length=2, max_length=6)


class GameSession(AneesModel):
    session_id: str
    questions: list[GameQuestion]


class GameAnswerRequest(AneesModel):
    session_id: str
    question_id: str
    selected: str


class GameAnswerResponse(AneesModel):
    is_correct: bool
    correct_answer: str
    explanation: str = ""


class GameCompleteRequest(AneesModel):
    session_id: str
    duration_seconds: int | None = Field(default=None, ge=0)


class GameSummary(AneesModel):
    """How the round went.

    No points. Neither `aneeswordgame.py` nor `datasets/questions.json` scores
    anything — they produce a question, four options, and which one is right.
    How many were answered correctly is a fact; a points total on top of it was
    invented here, and sat next to the accuracy figure looking like a second
    percentage. The session still stores one, which is what feeds the child's
    running total and لوحة الأهل.
    """

    session_id: str
    questions_total: int
    questions_correct: int
    accuracy: int = Field(ge=0, le=100)
    feedback: str = ""
    achievements_unlocked: list[str] = []


@router.post("/start", response_model=GameSession, summary="Start a round")
async def start(
    request: Request,
    payload: GameStartRequest,
    user: CurrentUser = Depends(current_user),
) -> GameSession:
    """Opens a round.

    Questions come from a shared cache keyed on the curated word bank, so a warm
    cache serves a round without a single model call.
    """
    service = GameService(
        service_context(request, user),
        request.app.state.word_bank,
        getattr(request.app.state, "curated_questions", None),
    )
    session = await service.start(payload.child_id, payload.question_count)
    return GameSession(
        session_id=session.session_id,
        questions=[
            GameQuestion(id=q.id, question=q.question, options=q.options)
            for q in session.questions
        ],
    )


@router.post("/answer", response_model=GameAnswerResponse, summary="Submit one answer")
async def answer(
    request: Request,
    payload: GameAnswerRequest,
    user: CurrentUser = Depends(current_user),
) -> GameAnswerResponse:
    """Grades one answer against the key stored when the round opened."""
    service = GameService(
        service_context(request, user),
        request.app.state.word_bank,
        getattr(request.app.state, "curated_questions", None),
    )
    outcome = await service.answer(
        payload.session_id, payload.question_id, payload.selected
    )
    return GameAnswerResponse(
        is_correct=outcome.is_correct,
        correct_answer=outcome.correct_answer,
    )


@router.post("/complete", response_model=GameSummary, summary="Finish a round")
async def complete(
    request: Request,
    payload: GameCompleteRequest,
    user: CurrentUser = Depends(current_user),
) -> GameSummary:
    """Closes the round.

    The score is derived from the per-answer rows the server recorded, never
    from a total the client reports.
    """
    service = GameService(
        service_context(request, user),
        request.app.state.word_bank,
        getattr(request.app.state, "curated_questions", None),
    )
    summary = await service.complete(
        payload.session_id, duration_seconds=payload.duration_seconds
    )
    return GameSummary(
        session_id=summary.session_id,
        questions_total=summary.questions_total,
        questions_correct=summary.questions_correct,
        accuracy=summary.accuracy,
        feedback=summary.feedback,
        achievements_unlocked=summary.achievements_unlocked,
    )
