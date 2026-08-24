"""إنجازاتي — achievements.

Evaluates the criteria stored on each row of the `achievements` catalogue
against the `child_progress` view, and awards anything newly reached.

Criteria live in the database as `jsonb` rather than in code. Adding an
achievement is then a migration, not a coordinated release of two clients —
which matters because the iOS app and this backend ship separately.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass
from datetime import date, datetime

from app.core.errors import UpstreamError
from app.services.base import ServiceContext

logger = logging.getLogger(__name__)


@dataclass(frozen=True, slots=True)
class Achievement:
    code: str
    title: str
    description: str
    icon: str
    points: int
    position: int
    earned: bool
    earned_at: datetime | None = None
    #: 0...1 toward the criterion. Lets the UI show "7 of 10 stories" rather
    #: than only locked or unlocked, which is what makes a locked badge
    #: motivating rather than opaque.
    progress: float = 0.0


class AchievementService:
    """Reads, evaluates, and awards achievements."""

    # criteria kind -> the column in child_progress it is measured against.
    #
    # A table rather than a chain of conditionals: adding a criterion becomes a
    # row here plus a seed row, and an unknown kind is then detectable rather
    # than silently falling through to "not earned".
    COUNT_FIELDS = {
        "stories_created": "stories_created",
        "streak_days": "streak_days",
        "reading_sessions": "reading_sessions",
        "activities_completed": "activities_completed",
        "games_played": "games_played",
    }

    THRESHOLD_FIELDS = {
        "writing_average": "writing_average",
        "pronunciation_average": "pronunciation_average",
        "handwriting_average": "handwriting_average",
        "reading_average": "reading_average",
        "game_score": "best_game_accuracy",
    }

    def __init__(self, context: ServiceContext) -> None:
        self.context = context

    # -- Reading -------------------------------------------------------------

    async def list(self, child_id: str) -> list[Achievement]:
        """The full catalogue, each marked earned or not, with progress.

        Locked achievements are returned too. Hiding them would remove the only
        thing that makes them motivating — a child needs to see what is still
        reachable, and how close they are.
        """
        await self.context.owned_child(child_id)

        catalogue, earned, progress = await self._load(child_id)

        # Evaluate on read. A child opening this screen right after finishing an
        # activity should see the badge they just earned, and this is the moment
        # they are looking.
        newly = await self._award(child_id, catalogue, earned, progress)
        earned.update(newly)

        return sorted(
            (self._present(row, earned, progress) for row in catalogue),
            key=lambda item: (not item.earned, item.position),
        )

    async def evaluate(self, child_id: str) -> list[str]:
        """Awards anything newly reached. Returns the codes unlocked.

        Called after an activity so the response can celebrate immediately,
        rather than waiting for the child to open the achievements screen.
        """
        try:
            catalogue, earned, progress = await self._load(child_id)
            return sorted(await self._award(child_id, catalogue, earned, progress))
        except Exception:
            # An achievement is a reward, not part of the activity. Failing to
            # award one must not fail the lesson the child just finished.
            logger.warning("achievement evaluation failed", exc_info=True)
            return []

    # -- Internals -----------------------------------------------------------

    async def _load(self, child_id: str) -> tuple[list[dict], dict[str, datetime | None], dict]:
        catalogue = await self.context.db.select(
            "achievements", order="position.asc"
        )
        if not catalogue:
            raise UpstreamError("لم نتمكن من تحميل الإنجازات", code="achievements_unavailable")

        awarded = await self.context.db.select(
            "child_achievements", filters={"child_id": f"eq.{child_id}"}
        )
        earned = {row["achievement_code"]: row.get("earned_at") for row in awarded}

        rows = await self.context.db.select(
            "child_progress", filters={"child_id": f"eq.{child_id}"}, limit=1
        )
        progress = rows[0] if rows else {}

        return catalogue, earned, progress

    async def _award(
        self, child_id: str, catalogue: list[dict], earned: dict, progress: dict
    ) -> dict[str, datetime | None]:
        """Inserts rows for anything newly reached."""
        pending = [
            row["code"]
            for row in catalogue
            if row["code"] not in earned
            and self._ratio(row.get("criteria") or {}, progress) >= 1.0
        ]
        if not pending:
            return {}

        try:
            await self.context.db.insert(
                "child_achievements",
                [{"child_id": child_id, "achievement_code": code} for code in pending],
            )
        except Exception:
            # The primary key is (child_id, achievement_code), so a duplicate
            # from two concurrent evaluations is a conflict rather than a
            # double award. Nothing to repair.
            logger.info("could not insert achievements %s", pending, exc_info=True)
            return {}

        logger.info("awarded %s to child", pending)
        return {code: None for code in pending}

    def _ratio(self, criteria: dict, progress: dict) -> float:
        """How far along this criterion the child is, 0...1.

        An unknown criterion returns 0 rather than raising: a catalogue row
        added by a newer migration than this code should leave the badge locked,
        not break the whole screen.
        """
        kind = criteria.get("kind")
        if not kind:
            return 0.0

        if kind in self.COUNT_FIELDS:
            target = max(1, int(criteria.get("count", 1)))
            current = float(progress.get(self.COUNT_FIELDS[kind], 0) or 0)
            return min(1.0, current / target)

        if kind in self.THRESHOLD_FIELDS:
            target = max(1, int(criteria.get("threshold", 1)))
            current = float(progress.get(self.THRESHOLD_FIELDS[kind], 0) or 0)
            return min(1.0, current / target)

        logger.info("unknown achievement criterion: %s", kind)
        return 0.0

    def _present(self, row: dict, earned: dict, progress: dict) -> Achievement:
        code = row["code"]
        is_earned = code in earned

        return Achievement(
            code=code,
            title=row["title"],
            description=row["description"],
            icon=row["icon"],
            points=int(row.get("points", 0)),
            position=int(row.get("position", 0)),
            earned=is_earned,
            earned_at=self._parse_date(earned.get(code)),
            progress=1.0 if is_earned else self._ratio(row.get("criteria") or {}, progress),
        )

    @staticmethod
    def _parse_date(value) -> datetime | None:
        if isinstance(value, datetime):
            return value
        if isinstance(value, str):
            try:
                return datetime.fromisoformat(value.replace("Z", "+00:00"))
            except ValueError:
                return None
        return None
