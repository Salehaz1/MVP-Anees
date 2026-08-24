"""Progress, achievements, and the parent dashboard.

Contract fixed in Phase 6; implemented in Phases 16 and 17 against the
`child_progress`, `reading_progress`, and `common_writing_errors` views.
"""

from __future__ import annotations

from datetime import date

from fastapi import APIRouter, Depends, Query
from pydantic import Field

from app.core.errors import NotImplementedYetError
from app.core.security import CurrentUser, current_user
from app.models import AneesModel, LearningLevel

router = APIRouter(prefix="/progress", tags=["progress"])


class ModuleProgress(AneesModel):
    attempts: int = Field(ge=0)
    average_score: int = Field(ge=0, le=100)


class DailyActivity(AneesModel):
    day: date
    activities: int = Field(ge=0)
    minutes: int = Field(ge=0)


class CommonError(AneesModel):
    """A mistake the child repeats — the "أكثر الأخطاء تكرارًا" panel.

    More actionable than a score: it tells a parent what to practise.
    """

    correct: str
    wrong: str
    occurrences: int = Field(ge=1)


class Achievement(AneesModel):
    code: str
    title: str
    description: str
    icon: str
    points: int = Field(ge=0)
    earned: bool = False
    earned_at: date | None = None


class ChildProgress(AneesModel):
    child_id: str
    name: str
    age: int
    level: LearningLevel
    points: int = Field(ge=0)
    streak_days: int = Field(ge=0)
    level_progress: float = Field(ge=0, le=1)

    writing: ModuleProgress
    pronunciation: ModuleProgress
    handwriting: ModuleProgress
    reading: ModuleProgress
    games_played: int = Field(ge=0)
    stories_created: int = Field(ge=0)

    weekly_activity: list[DailyActivity] = []
    common_errors: list[CommonError] = []
    achievements_earned: int = Field(ge=0)


@router.get("/child/{child_id}", response_model=ChildProgress, summary="Parent dashboard")
async def child_progress(
    child_id: str,
    user: CurrentUser = Depends(current_user),
) -> ChildProgress:
    """Every dashboard figure in one response.

    Backed by the `child_progress` view rather than seven separate queries, so
    the numbers are all from the same instant and cannot disagree with each
    other.
    """
    raise NotImplementedYetError()


@router.get("/achievements", response_model=list[Achievement], summary="Achievements")
async def achievements(
    child_id: str = Query(..., min_length=1),
    user: CurrentUser = Depends(current_user),
) -> list[Achievement]:
    """The full catalogue, each marked earned or not.

    Returning locked achievements too is deliberate: seeing what is still
    reachable is what makes them motivating.
    """
    raise NotImplementedYetError()
