"""تقرير الأسبوع — the last seven days against the seven before.

Built from what the child actually did: `daily_progress` for time, points and
active days, and the six activity tables for attempts and scores. No model is
involved, so the report costs nothing, is the same every time it is opened, and
cannot say anything the figures do not.

Plus and Family only (feature `weekly_report`); the route checks the plan. A
paused child's report stays readable, as their dashboard does.

The windows are rolling — today and the six days before it, then the seven
before those — like the dashboard's "آخر سبعة أيام" chart, so the two always
describe the same days.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date, datetime, timedelta

from app.services.base import ServiceContext

#: Below this many attempts in a week, an average says little about a child;
#: such an activity is not named as strongest or as needing practice.
MIN_ATTEMPTS_TO_JUDGE = 2
#: An average below this is called out as worth practising.
PRACTICE_BELOW = 70

MODULES = ("reading", "writing", "pronunciation", "handwriting", "game", "story")


@dataclass(frozen=True, slots=True)
class ModuleWeek:
    module: str
    attempts: int
    previous_attempts: int
    #: None when there were no scored attempts in that window.
    average_score: int | None
    previous_average_score: int | None


@dataclass(frozen=True, slots=True)
class WeeklyReport:
    start: date
    end: date
    minutes: int
    previous_minutes: int
    active_days: int
    previous_active_days: int
    activities: int
    previous_activities: int
    points: int
    modules: list[ModuleWeek] = field(default_factory=list)
    most_practised: str | None = None
    strongest: str | None = None
    needs_practice: str | None = None


class WeeklyReportService:
    def __init__(self, context: ServiceContext) -> None:
        self.context = context

    async def report(self, child_id: str, *, today: date | None = None) -> WeeklyReport:
        await self.context.owned_child(child_id)

        today = today or date.today()
        start = today - timedelta(days=6)
        previous_start = start - timedelta(days=7)
        since = previous_start.isoformat()

        days = await self._rows("daily_progress", child_id, "day", since,
                                "day,activities_completed,points_earned,seconds_spent,minutes_spent")
        this_days = [d for d in days if self._day(d["day"]) >= start]
        last_days = [d for d in days if previous_start <= self._day(d["day"]) < start]

        scored = {
            "writing": await self._scores("writing_attempts", child_id, "created_at", since),
            "pronunciation": await self._scores("pronunciation_attempts", child_id, "created_at", since),
            "handwriting": await self._scores("handwriting_attempts", child_id, "created_at", since),
            "reading": await self._scores("reading_attempts", child_id, "completed_at", since),
            "game": await self._games(child_id, since),
            "story": [(when, None) for when, _ in await self._scores("stories", child_id, "created_at", since, score=False)],
        }

        modules: list[ModuleWeek] = []
        for name in MODULES:
            now = [s for when, s in scored[name] if when >= start]
            before = [s for when, s in scored[name] if previous_start <= when < start]
            modules.append(ModuleWeek(
                module=name,
                attempts=len(now),
                previous_attempts=len(before),
                average_score=self._average(now),
                previous_average_score=self._average(before),
            ))

        practised = [m for m in modules if m.attempts > 0]
        judged = [m for m in modules if m.attempts >= MIN_ATTEMPTS_TO_JUDGE and m.average_score is not None]
        strongest = max(judged, key=lambda m: m.average_score, default=None)
        weakest = min(judged, key=lambda m: m.average_score, default=None)

        return WeeklyReport(
            start=start,
            end=today,
            minutes=self._minutes(this_days),
            previous_minutes=self._minutes(last_days),
            active_days=sum(1 for d in this_days if self._was_active(d)),
            previous_active_days=sum(1 for d in last_days if self._was_active(d)),
            activities=sum(int(d.get("activities_completed") or 0) for d in this_days),
            previous_activities=sum(int(d.get("activities_completed") or 0) for d in last_days),
            points=sum(int(d.get("points_earned") or 0) for d in this_days),
            modules=modules,
            most_practised=max(practised, key=lambda m: m.attempts).module if practised else None,
            strongest=strongest.module if strongest else None,
            needs_practice=(
                weakest.module
                if weakest and weakest.average_score < PRACTICE_BELOW and weakest is not strongest
                else None
            ),
        )

    # -- Reading -------------------------------------------------------------

    async def _rows(self, table: str, child_id: str, column: str, since: str, columns: str) -> list[dict]:
        return await self.context.db.select(
            table,
            columns=columns,
            filters={"child_id": f"eq.{child_id}", column: f"gte.{since}"},
            limit=2000,
        )

    async def _scores(
        self, table: str, child_id: str, column: str, since: str, *, score: bool = True
    ) -> list[tuple[date, int | None]]:
        rows = await self._rows(table, child_id, column, since, f"{column}{',score' if score else ''}")
        return [
            (self._day(row[column]), int(row["score"]) if score and row.get("score") is not None else None)
            for row in rows if row.get(column)
        ]

    async def _games(self, child_id: str, since: str) -> list[tuple[date, int | None]]:
        rows = await self._rows("game_sessions", child_id, "completed_at", since,
                                "completed_at,questions_total,questions_correct")
        out = []
        for row in rows:
            if not row.get("completed_at"):
                continue
            total = int(row.get("questions_total") or 0)
            accuracy = round(int(row.get("questions_correct") or 0) / total * 100) if total else None
            out.append((self._day(row["completed_at"]), accuracy))
        return out

    # -- Helpers -------------------------------------------------------------

    @staticmethod
    def _day(value) -> date:
        if isinstance(value, date):
            return value
        text = str(value)
        if "T" in text or " " in text:
            return datetime.fromisoformat(text.replace("Z", "+00:00")).date()
        return date.fromisoformat(text[:10])

    @staticmethod
    def _average(scores: list[int | None]) -> int | None:
        values = [s for s in scores if s is not None]
        return round(sum(values) / len(values)) if values else None

    @staticmethod
    def _seconds(row: dict) -> int:
        seconds = int(row.get("seconds_spent") or 0)
        return seconds or int(row.get("minutes_spent") or 0) * 60

    @classmethod
    def _minutes(cls, rows: list[dict]) -> int:
        return -(-sum(cls._seconds(r) for r in rows) // 60)

    @classmethod
    def _was_active(cls, row: dict) -> bool:
        return int(row.get("activities_completed") or 0) > 0 or cls._seconds(row) > 0
