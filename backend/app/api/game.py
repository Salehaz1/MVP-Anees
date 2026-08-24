"""لعبة الكلمات — word game.

Contract fixed in Phase 6; implemented in Phase 13 over the existing
`src/aneeswordgame.py`.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends
from pydantic import Field

from app.core.errors import NotImplementedYetError
from app.core.security import CurrentUser, current_user
from app.models import AneesModel, ChildScopedRequest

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
    points_awarded: int = Field(ge=0)


class GameCompleteRequest(AneesModel):
    session_id: str
    duration_seconds: int | None = Field(default=None, ge=0)


class GameSummary(AneesModel):
    session_id: str
    questions_total: int
    questions_correct: int
    score: int = Field(ge=0)
    accuracy: int = Field(ge=0, le=100)
    achievements_unlocked: list[str] = []


@router.post("/start", response_model=GameSession, summary="Start a round")
async def start(
    payload: GameStartRequest,
    user: CurrentUser = Depends(current_user),
) -> GameSession:
    raise NotImplementedYetError()


@router.post("/answer", response_model=GameAnswerResponse, summary="Submit one answer")
async def answer(
    payload: GameAnswerRequest,
    user: CurrentUser = Depends(current_user),
) -> GameAnswerResponse:
    """Graded server-side, and the score is derived from what the server
    recorded — never from a total the client reports."""
    raise NotImplementedYetError()


@router.post("/complete", response_model=GameSummary, summary="Finish a round")
async def complete(
    payload: GameCompleteRequest,
    user: CurrentUser = Depends(current_user),
) -> GameSummary:
    raise NotImplementedYetError()
