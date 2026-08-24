"""إنجازاتي."""

from __future__ import annotations

import pytest

from app.services.achievement_service import AchievementService
from app.services.base import ServiceContext

pytestmark = pytest.mark.asyncio


CATALOGUE = [
    {"code": "first_steps", "title": "أول خطوة", "description": "د", "icon": "🌱",
     "points": 25, "position": 0, "criteria": {"kind": "activities_completed", "count": 1}},
    {"code": "first_story", "title": "أول قصة", "description": "د", "icon": "⭐",
     "points": 50, "position": 1, "criteria": {"kind": "stories_created", "count": 1}},
    {"code": "ten_stories", "title": "عشر قصص", "description": "د", "icon": "📚",
     "points": 200, "position": 2, "criteria": {"kind": "stories_created", "count": 10}},
    {"code": "week_streak", "title": "أسبوع", "description": "د", "icon": "🔥",
     "points": 150, "position": 3, "criteria": {"kind": "streak_days", "count": 7}},
    {"code": "game_master", "title": "بطل الكلمات", "description": "د", "icon": "🎮",
     "points": 200, "position": 4, "criteria": {"kind": "game_score", "threshold": 90}},
    {"code": "writing_improved", "title": "تحسن", "description": "د", "icon": "✏️",
     "points": 150, "position": 5, "criteria": {"kind": "writing_average", "threshold": 80}},
]


class FakeScope:
    def __init__(self, *, owns=True, progress=None, awarded=None, catalogue=None):
        self.owns = owns
        self.progress = progress or {}
        self.awarded = awarded or []
        self.catalogue = catalogue if catalogue is not None else CATALOGUE
        self.inserted = []
        self.insert_fails = False

    async def select(self, table, **kwargs):
        if table == "children":
            return [{"id": "child-1"}] if self.owns else []
        if table == "achievements":
            return self.catalogue
        if table == "child_achievements":
            return self.awarded
        if table == "child_progress":
            return [self.progress] if self.progress else []
        return []

    async def insert(self, table, payload):
        if self.insert_fails:
            raise RuntimeError("conflict")
        self.inserted.append((table, payload))
        return [{"id": "x"}]


class FakeSupabase:
    def __init__(self, scope):
        self._scope = scope

    def as_user(self, token):
        return self._scope

    async def request(self, *args, **kwargs):
        return None


def build(*, progress=None, awarded=None, owns=True, catalogue=None):
    from app.core.config import Settings
    from app.core.security import CurrentUser

    scope = FakeScope(owns=owns, progress=progress, awarded=awarded, catalogue=catalogue)
    context = ServiceContext(
        user=CurrentUser(id="p1", email=None, role="authenticated", token="t"),
        settings=Settings(), supabase=FakeSupabase(scope), ai=None,
    )
    return AchievementService(context), scope


# ---------------------------------------------------------------------------
# Listing
# ---------------------------------------------------------------------------


async def test_locked_achievements_are_returned_too():
    """Hiding them removes the only thing that makes them motivating."""
    service, _ = build(progress={"activities_completed": 0})
    items = await service.list("child-1")

    assert len(items) == len(CATALOGUE)
    assert any(not item.earned for item in items)


async def test_earned_achievements_sort_first():
    service, _ = build(
        progress={"activities_completed": 5, "stories_created": 1},
        awarded=[{"achievement_code": "first_story", "earned_at": None}],
    )
    items = await service.list("child-1")

    assert items[0].earned


async def test_a_new_child_has_nothing_and_that_is_fine():
    service, _ = build(progress={})
    items = await service.list("child-1")

    assert all(not item.earned for item in items)
    assert all(item.progress == 0 for item in items)


async def test_another_parents_child_is_refused():
    from app.core.errors import AuthorizationError

    service, _ = build(owns=False)
    with pytest.raises(AuthorizationError):
        await service.list("someone-else")


# ---------------------------------------------------------------------------
# Criteria
# ---------------------------------------------------------------------------


async def test_a_count_criterion_unlocks_at_the_target():
    service, scope = build(progress={"activities_completed": 0, "stories_created": 1})
    items = {item.code: item for item in await service.list("child-1")}

    assert items["first_story"].earned
    assert not items["ten_stories"].earned


async def test_a_threshold_criterion_unlocks_at_the_target():
    service, _ = build(progress={"best_game_accuracy": 90})
    items = {item.code: item for item in await service.list("child-1")}
    assert items["game_master"].earned


async def test_just_below_the_threshold_does_not_unlock():
    service, _ = build(progress={"best_game_accuracy": 89})
    items = {item.code: item for item in await service.list("child-1")}
    assert not items["game_master"].earned
    assert items["game_master"].progress == pytest.approx(89 / 90, abs=0.01)


async def test_progress_is_reported_for_locked_badges():
    """"7 of 10 stories" is what makes a locked badge motivating rather than
    opaque."""
    service, _ = build(progress={"stories_created": 7})
    items = {item.code: item for item in await service.list("child-1")}

    assert items["ten_stories"].progress == pytest.approx(0.7)
    assert not items["ten_stories"].earned


async def test_progress_is_capped_at_one():
    service, _ = build(progress={"stories_created": 50})
    items = {item.code: item for item in await service.list("child-1")}
    assert items["ten_stories"].progress == 1.0


async def test_an_unknown_criterion_leaves_the_badge_locked():
    """A catalogue row from a newer migration than this code should not break
    the whole screen."""
    catalogue = CATALOGUE + [{
        "code": "from_the_future", "title": "لاحق", "description": "د", "icon": "🔮",
        "points": 10, "position": 9, "criteria": {"kind": "invented_later", "count": 3},
    }]
    service, _ = build(progress={"stories_created": 100}, catalogue=catalogue)
    items = {item.code: item for item in await service.list("child-1")}

    assert not items["from_the_future"].earned
    assert items["from_the_future"].progress == 0


async def test_a_criterion_with_no_kind_is_ignored():
    catalogue = [{"code": "broken", "title": "ت", "description": "د", "icon": "x",
                  "points": 0, "position": 0, "criteria": {}}]
    service, _ = build(progress={"stories_created": 100}, catalogue=catalogue)
    assert not (await service.list("child-1"))[0].earned


# ---------------------------------------------------------------------------
# Awarding
# ---------------------------------------------------------------------------


async def test_reaching_a_criterion_writes_the_award():
    service, scope = build(progress={"stories_created": 1, "activities_completed": 1})
    await service.list("child-1")

    awarded = [t for t, _ in scope.inserted]
    assert "child_achievements" in awarded


async def test_an_already_earned_badge_is_not_awarded_twice():
    service, scope = build(
        progress={"stories_created": 1},
        awarded=[{"achievement_code": "first_story", "earned_at": None}],
    )
    await service.list("child-1")

    inserted_codes = [
        row["achievement_code"]
        for _, payload in scope.inserted for row in payload
    ]
    assert "first_story" not in inserted_codes


async def test_evaluate_returns_the_codes_unlocked():
    service, _ = build(progress={"stories_created": 1, "activities_completed": 1})
    unlocked = await service.evaluate("child-1")

    assert "first_story" in unlocked
    assert "first_steps" in unlocked


async def test_evaluate_never_raises():
    """An achievement is a reward, not part of the activity. Failing to award
    one must not fail the lesson the child just finished."""
    service, scope = build(progress={"stories_created": 1})
    scope.insert_fails = True

    assert await service.evaluate("child-1") == []


async def test_a_concurrent_duplicate_award_is_not_an_error():
    """The primary key is (child_id, achievement_code), so two simultaneous
    evaluations conflict rather than double-awarding."""
    service, scope = build(progress={"stories_created": 1})
    scope.insert_fails = True

    items = await service.list("child-1")
    assert items  # the screen still renders
