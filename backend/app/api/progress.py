"""Progress, achievements, and the parent dashboard.

Contract fixed in Phase 6; implemented in Phases 16 and 17 against the
`child_progress`, `reading_progress`, and `common_writing_errors` views.
"""

from __future__ import annotations

from datetime import date, datetime

from fastapi import APIRouter, Depends, Query, Request
from pydantic import Field

from app.core.security import CurrentUser, current_user
from app.models import ActivityKind, AneesModel, ChildScopedRequest, LearningLevel
from app.services.achievement_service import AchievementService
from app.services.insight_service import InsightService, InsightStatus
from app.services.progress_service import ProgressService
from app.services.base import service_context

router = APIRouter(prefix="/progress", tags=["progress"])


class ModuleProgress(AneesModel):
    attempts: int = Field(ge=0)
    average_score: int = Field(ge=0, le=100)


class DailyActivity(AneesModel):
    day: date
    #: Saturday-first Arabic weekday label, matching the chart column order.
    label: str
    activities: int = Field(ge=0)
    minutes: int = Field(ge=0)
    seconds: int = Field(default=0, ge=0)


class ErrorExample(AneesModel):
    wrong: str
    correct: str


class CommonError(AneesModel):
    """A rule the child keeps missing — the "أكثر الأخطاء تكرارًا" panel.

    Grouped by category rather than by word. Knowing a child wrote الى wrong
    once is noise; knowing they miss hamza fourteen times is something to
    practise, which is why `hint` says what to do about it.
    """

    category: str
    title: str
    hint: str
    occurrences: int = Field(ge=1)
    examples: list[ErrorExample] = []


class Achievement(AneesModel):
    code: str
    title: str
    description: str
    icon: str
    points: int = Field(ge=0)
    earned: bool = False
    earned_at: datetime | None = None
    #: 0...1 toward the criterion, so the UI can show how close a locked badge
    #: is rather than only that it is locked.
    progress: float = Field(default=0, ge=0, le=1)


class ChildProgress(AneesModel):
    child_id: str
    #: Short, readable, and never reused. `None` only against a database that
    #: has not had migration 0006.
    child_number: int | None = None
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
    best_game_accuracy: int = Field(ge=0, le=100)
    stories_created: int = Field(ge=0)

    weekly_activity: list[DailyActivity] = []
    common_errors: list[CommonError] = []
    achievements_earned: int = Field(ge=0)
    total_minutes: int = Field(ge=0)


class TimeSpentRequest(ChildScopedRequest):
    """How long an activity was on screen, reported once when it closes."""

    activity: ActivityKind
    seconds: int = Field(ge=0, le=86_400)


class TimeSpentResponse(AneesModel):
    #: What was actually added. Zero for a mis-tap; capped for a phone left open.
    recorded_seconds: int = Field(ge=0)


class Insights(AneesModel):
    """The strengths-and-practice summary, for one child.

    `strengths` and `practice` are written to the child. `parent_summary` and
    `parent_tips` are written to the parent, and the app shows them only behind
    the parent gate.
    """

    status: InsightStatus
    strengths: list[str] = []
    practice: list[str] = []
    parent_summary: str | None = None
    parent_tips: list[str] = []
    generated_at: datetime | None = None
    graded_attempts: int = Field(default=0, ge=0)
    attempts_needed: int = Field(default=0, ge=0)


def _module(progress) -> ModuleProgress:
    return ModuleProgress(attempts=progress.attempts, average_score=progress.average_score)


@router.get("/child/{child_id}", response_model=ChildProgress, summary="Parent dashboard")
async def child_progress(
    request: Request,
    child_id: str,
    user: CurrentUser = Depends(current_user),
) -> ChildProgress:
    """Every dashboard figure in one response.

    Backed by the `child_progress` view rather than seven separate queries, so
    the numbers are all from the same instant and cannot disagree with each
    other.
    """
    service = ProgressService(service_context(request, user))
    data = await service.child_progress(child_id)

    return ChildProgress(
        child_id=data.child_id,
        child_number=data.child_number,
        name=data.name,
        age=data.age,
        level=LearningLevel(data.level),
        points=data.points,
        streak_days=data.streak_days,
        level_progress=data.level_progress,
        # Field by field, not `**vars(...)`: the service's ModuleProgress is a
        # slots dataclass with no __dict__, so vars() raised TypeError and
        # every request to this route returned 500.
        writing=_module(data.writing),
        pronunciation=_module(data.pronunciation),
        handwriting=_module(data.handwriting),
        reading=_module(data.reading),
        games_played=data.games_played,
        best_game_accuracy=data.best_game_accuracy,
        stories_created=data.stories_created,
        weekly_activity=[
            DailyActivity(
                day=item.day, label=item.label,
                activities=item.activities, minutes=item.minutes,
                seconds=item.seconds,
            )
            for item in data.weekly_activity
        ],
        common_errors=[CommonError(**item) for item in data.common_errors],
        achievements_earned=data.achievements_earned,
        total_minutes=data.total_minutes,
    )


@router.get("/achievements", response_model=list[Achievement], summary="Achievements")
async def achievements(
    request: Request,
    child_id: str = Query(..., min_length=1),
    user: CurrentUser = Depends(current_user),
) -> list[Achievement]:
    """The full catalogue, each marked earned or not, with progress.

    Locked achievements are returned too. Hiding them would remove the only
    thing that makes them motivating — a child needs to see what is reachable
    and how close they are.

    Criteria are evaluated on read, so a child who opens this right after
    finishing an activity sees the badge they just earned.
    """
    service = AchievementService(service_context(request, user))
    items = await service.list(child_id)

    return [
        Achievement(
            code=item.code,
            title=item.title,
            description=item.description,
            icon=item.icon,
            points=item.points,
            earned=item.earned,
            earned_at=item.earned_at,
            progress=round(item.progress, 3),
        )
        for item in items
    ]


@router.post("/time", response_model=TimeSpentResponse, summary="Record time spent")
async def record_time(
    request: Request,
    payload: TimeSpentRequest,
    user: CurrentUser = Depends(current_user),
) -> TimeSpentResponse:
    """Adds measured time to one child's day.

    Time only: no points, no streak. Those come from finishing an activity, and
    are recorded where the activity is graded.
    """
    service = ProgressService(service_context(request, user))
    recorded = await service.record_time(payload.child_id, payload.activity, payload.seconds)
    return TimeSpentResponse(recorded_seconds=recorded)


@router.get("/insights", response_model=Insights, summary="Strengths and practice summary")
async def insights(
    request: Request,
    child_id: str = Query(..., min_length=1),
    user: CurrentUser = Depends(current_user),
) -> Insights:
    """What this child is good at and what to practise next.

    Written by the model from figures the server computed, at most once a day,
    and stored against the child's id. A child with too little activity gets
    `not_enough` rather than a paragraph about nothing.
    """
    service = InsightService(service_context(request, user))
    data = await service.insights(child_id)
    return Insights(
        status=data.status,
        strengths=data.strengths,
        practice=data.practice,
        parent_summary=data.parent_summary,
        parent_tips=data.parent_tips,
        generated_at=data.generated_at,
        graded_attempts=data.graded_attempts,
        attempts_needed=data.attempts_needed,
    )
