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
from app.services.credit_service import Charge, FeatureGate, feature_gate
from app.services.entitlement_service import Feature, Operation

# Dashboard sections a plan may not include. Listed back to the app in
# `locked_features` so it draws them locked instead of guessing from the plan.
DASHBOARD_FEATURES = (
    Feature.DASHBOARD_AI_SUMMARY,
    Feature.DASHBOARD_ADVANCED,
    Feature.WEEKLY_REPORT,
)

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
    #: Dashboard features the family's plan does not include. `common_errors`
    #: is empty when `dashboard_advanced` is among them — withheld by the
    #: server, not just hidden by the app.
    locked_features: list[str] = []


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
    gate: FeatureGate = Depends(feature_gate),
) -> ChildProgress:
    """Every dashboard figure in one response.

    Backed by the `child_progress` view rather than seven separate queries, so
    the numbers are all from the same instant and cannot disagree with each
    other.
    """
    service = ProgressService(service_context(request, user))
    data = await service.child_progress(child_id)
    # Readable for a paused child too: only the plan decides what is shown.
    plan = await gate.entitlements.current()
    locked = [str(f) for f in DASHBOARD_FEATURES if not plan.includes(f)]
    errors = [] if str(Feature.DASHBOARD_ADVANCED) in locked else data.common_errors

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
        common_errors=[CommonError(**item) for item in errors],
        achievements_earned=data.achievements_earned,
        total_minutes=data.total_minutes,
        locked_features=locked,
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
    gate: FeatureGate = Depends(feature_gate),
) -> TimeSpentResponse:
    """Adds measured time to one child's day.

    Time only: no points, no streak. Those come from finishing an activity, and
    are recorded where the activity is graded.
    """
    await gate.entitlements.require_active_child(payload.child_id)
    service = ProgressService(service_context(request, user))
    recorded = await service.record_time(payload.child_id, payload.activity, payload.seconds)
    return TimeSpentResponse(recorded_seconds=recorded)


@router.get("/insights", response_model=Insights, summary="Strengths and practice summary")
async def insights(
    request: Request,
    child_id: str = Query(..., min_length=1),
    user: CurrentUser = Depends(current_user),
    gate: FeatureGate = Depends(feature_gate),
) -> Insights:
    """What this child is good at and what to practise next.

    Written by the model from figures the server computed, at most once a day,
    and stored against the child's id. A child with too little activity gets
    `not_enough` rather than a paragraph about nothing.
    """
    # Plus and Family only, never charged, still at most once a day per child
    # (InsightService). Readable for a paused child: their dashboard stays open.
    await gate.context.owned_child(child_id)
    await gate.entitlements.require_feature(Feature.DASHBOARD_AI_SUMMARY)
    service = InsightService(service_context(request, user))
    data = await gate.metered(
        Charge(mode="none", operation=str(Operation.DASHBOARD_SUMMARY), key=None),
        child_id=child_id,
        work=lambda: service.insights(child_id),
    )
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


# ---------------------------------------------------------------------------
# تقرير الأسبوع
# ---------------------------------------------------------------------------


class ModuleWeek(AneesModel):
    #: reading | writing | pronunciation | handwriting | game | story
    module: str
    attempts: int = Field(ge=0)
    previous_attempts: int = Field(ge=0)
    average_score: int | None = Field(default=None, ge=0, le=100)
    previous_average_score: int | None = Field(default=None, ge=0, le=100)


class WeeklyReport(AneesModel):
    """The last seven days against the seven before. Figures only — no model
    wrote any of it."""

    start: date
    end: date
    minutes: int = Field(ge=0)
    previous_minutes: int = Field(ge=0)
    active_days: int = Field(ge=0, le=7)
    previous_active_days: int = Field(ge=0, le=7)
    activities: int = Field(ge=0)
    previous_activities: int = Field(ge=0)
    points: int = Field(ge=0)
    modules: list[ModuleWeek] = []
    most_practised: str | None = None
    strongest: str | None = None
    needs_practice: str | None = None


@router.get("/weekly-report", response_model=WeeklyReport, summary="تقرير الأسبوع")
async def weekly_report(
    request: Request,
    child_id: str = Query(..., min_length=1),
    user: CurrentUser = Depends(current_user),
    gate: FeatureGate = Depends(feature_gate),
) -> WeeklyReport:
    """Plus and Family. Readable for a paused child, as the dashboard is."""
    from app.services.weekly_report_service import WeeklyReportService

    await gate.context.owned_child(child_id)
    await gate.entitlements.require_feature(Feature.WEEKLY_REPORT)
    data = await WeeklyReportService(service_context(request, user)).report(child_id)
    return WeeklyReport(
        start=data.start, end=data.end,
        minutes=data.minutes, previous_minutes=data.previous_minutes,
        active_days=data.active_days, previous_active_days=data.previous_active_days,
        activities=data.activities, previous_activities=data.previous_activities,
        points=data.points,
        # Field by field: the service's dataclasses use slots (see _module).
        modules=[ModuleWeek(
            module=m.module, attempts=m.attempts, previous_attempts=m.previous_attempts,
            average_score=m.average_score, previous_average_score=m.previous_average_score,
        ) for m in data.modules],
        most_practised=data.most_practised, strongest=data.strongest,
        needs_practice=data.needs_practice,
    )
