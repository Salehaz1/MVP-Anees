"""لوحة الأهل — the parent dashboard.

Assembles every figure the dashboard shows from `child_progress`,
`common_writing_errors`, and `daily_progress`.

The point of the dashboard is not the numbers. A parent looking at "87%" learns
almost nothing actionable; a parent told their child gets hamza wrong fourteen
times, with two examples and what to practise, knows what to do on Saturday.
That is why the error panel is grouped and carries a hint.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass, field
from datetime import date, timedelta

from app.services.base import ServiceContext
from app.verification.error_categories import summarise

logger = logging.getLogger(__name__)

# Saturday-first, matching the Arabic week and AppLocale.weekdaySymbols on iOS.
WEEKDAY_LABELS = ["سبت", "أحد", "اثنين", "ثلاثاء", "أربعاء", "خميس", "جمعة"]

# Python's date.weekday() is Monday=0. Saturday=5 there, so this maps a Python
# weekday onto a Saturday-first column index.
_SATURDAY_FIRST = {5: 0, 6: 1, 0: 2, 1: 3, 2: 4, 3: 5, 4: 6}


@dataclass(frozen=True, slots=True)
class ModuleProgress:
    attempts: int
    average_score: int


@dataclass(frozen=True, slots=True)
class DayActivity:
    day: date
    label: str
    activities: int
    minutes: int


@dataclass(frozen=True, slots=True)
class ChildProgress:
    child_id: str
    name: str
    age: int
    level: str
    points: int
    streak_days: int
    level_progress: float

    writing: ModuleProgress
    pronunciation: ModuleProgress
    handwriting: ModuleProgress
    reading: ModuleProgress
    games_played: int
    best_game_accuracy: int
    stories_created: int

    weekly_activity: list[DayActivity] = field(default_factory=list)
    common_errors: list[dict] = field(default_factory=list)
    achievements_earned: int = 0
    total_minutes: int = 0


class ProgressService:
    """Reads the parent dashboard."""

    def __init__(self, context: ServiceContext) -> None:
        self.context = context

    async def child_progress(self, child_id: str) -> ChildProgress:
        child = await self.context.owned_child(child_id)

        rows = await self.context.db.select(
            "child_progress", filters={"child_id": f"eq.{child_id}"}, limit=1
        )
        # A child with no activity has no view row in some configurations. An
        # empty dashboard is the right answer there, not an error — a parent
        # checking on day one should see zeros, not a failure.
        progress = rows[0] if rows else {}

        return ChildProgress(
            child_id=child_id,
            name=progress.get("name") or child.get("name", ""),
            age=int(progress.get("age") or child.get("age", 0)),
            level=progress.get("level") or child.get("level", "beginner"),
            points=self._int(progress, "points"),
            streak_days=self._int(progress, "streak_days"),
            level_progress=float(progress.get("level_progress") or 0),
            writing=self._module(progress, "writing_attempts", "writing_average"),
            pronunciation=self._module(
                progress, "pronunciation_attempts", "pronunciation_average"
            ),
            handwriting=self._module(
                progress, "handwriting_attempts", "handwriting_average"
            ),
            reading=self._module(progress, "reading_sessions", "reading_average"),
            games_played=self._int(progress, "games_played"),
            best_game_accuracy=self._int(progress, "best_game_accuracy"),
            stories_created=self._int(progress, "stories_created"),
            weekly_activity=await self._week(child_id),
            common_errors=await self._errors(child_id),
            achievements_earned=self._int(progress, "achievements_earned"),
            total_minutes=self._int(progress, "total_minutes"),
        )

    # -- Parts ---------------------------------------------------------------

    async def _week(self, child_id: str) -> list[DayActivity]:
        """The last seven days, Saturday first.

        Every day is returned, including the empty ones. A chart that omits
        quiet days silently rescales itself and makes an inactive week look
        identical to a busy one — the gaps are the information a parent wants.
        """
        today = date.today()
        start = today - timedelta(days=6)

        rows = await self.context.db.select(
            "daily_progress",
            filters={
                "child_id": f"eq.{child_id}",
                "day": f"gte.{start.isoformat()}",
            },
        )
        by_day = {self._parse_day(row.get("day")): row for row in rows}

        week: list[DayActivity] = []
        for offset in range(7):
            day = start + timedelta(days=offset)
            row = by_day.get(day, {})
            week.append(
                DayActivity(
                    day=day,
                    label=WEEKDAY_LABELS[_SATURDAY_FIRST[day.weekday()]],
                    activities=int(row.get("activities_completed") or 0),
                    minutes=int(row.get("minutes_spent") or 0),
                )
            )
        return week

    async def _errors(self, child_id: str) -> list[dict]:
        """The recurring mistakes, grouped by the rule they teach.

        `common_writing_errors` stores word pairs. Reporting them raw would give
        a parent a list of individual words; grouping by category tells them
        which rule to practise.
        """
        try:
            rows = await self.context.db.select(
                "common_writing_errors",
                filters={"child_id": f"eq.{child_id}"},
                order="occurrences.desc",
                limit=50,
            )
        except Exception:
            logger.warning("could not read common errors", exc_info=True)
            return []

        return summarise(rows)

    # -- Helpers -------------------------------------------------------------

    @staticmethod
    def _module(progress: dict, attempts_key: str, average_key: str) -> ModuleProgress:
        return ModuleProgress(
            attempts=int(progress.get(attempts_key) or 0),
            average_score=int(progress.get(average_key) or 0),
        )

    @staticmethod
    def _int(progress: dict, key: str) -> int:
        return int(progress.get(key) or 0)

    @staticmethod
    def _parse_day(value) -> date | None:
        if isinstance(value, date):
            return value
        if isinstance(value, str):
            try:
                return date.fromisoformat(value[:10])
            except ValueError:
                return None
        return None
