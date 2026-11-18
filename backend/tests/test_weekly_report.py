"""تقرير الأسبوع: the last seven days against the seven before, from the figures."""

from __future__ import annotations

from datetime import date

import pytest
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.core.errors import AuthorizationError
from app.core.security import CurrentUser
from app.main import create_app
from app.services.base import ServiceContext
from app.services.weekly_report_service import WeeklyReportService
from tests.billing_fakes import BillingSupabase, FakeBilling

TODAY = date(2026, 11, 18)          # this week: 12–18 Nov; the week before: 5–11 Nov


def ts(day: int) -> str:
    return f"2026-11-{day:02d}T10:00:00.123456+00:00"


TABLES = {
    "daily_progress": [
        {"day": "2026-11-18", "activities_completed": 3, "points_earned": 30, "seconds_spent": 600},
        {"day": "2026-11-16", "activities_completed": 2, "points_earned": 20, "seconds_spent": 300},
        {"day": "2026-11-13", "activities_completed": 0, "points_earned": 0, "seconds_spent": 90},
        {"day": "2026-11-10", "activities_completed": 1, "points_earned": 10, "seconds_spent": 240},
        {"day": "2026-11-04", "activities_completed": 9, "points_earned": 90, "seconds_spent": 999},  # too old
    ],
    "writing_attempts": [
        {"created_at": ts(18), "score": 90}, {"created_at": ts(17), "score": 80},
        {"created_at": ts(9), "score": 60},
    ],
    "pronunciation_attempts": [
        {"created_at": ts(16), "score": 50}, {"created_at": ts(15), "score": 60},
        {"created_at": ts(14), "score": 55},
    ],
    "handwriting_attempts": [{"created_at": ts(12), "score": 95}],
    "reading_attempts": [{"completed_at": ts(8), "score": 70}],
    "game_sessions": [
        {"completed_at": ts(18), "questions_total": 10, "questions_correct": 8},
        {"completed_at": None, "questions_total": 10, "questions_correct": 0},   # never finished
    ],
    "stories": [{"created_at": ts(13)}],
}


class Scope:
    def __init__(self, owns: bool = True):
        self.owns = owns

    async def select(self, table, *, columns="*", filters=None, limit=None, order=None):
        filters = filters or {}
        if table == "children":
            return [{"id": "c1", "parent_id": "p1"}] if self.owns else []
        rows = TABLES.get(table, [])
        for key, condition in filters.items():
            if key == "child_id":
                continue
            since = condition.removeprefix("gte.")
            rows = [r for r in rows if r.get(key) is None or str(r[key])[:10] >= since]
        return [dict(r) for r in rows]


class Supabase:
    def __init__(self, scope):
        self.scope = scope

    def as_user(self, token):
        return self.scope

    async def request(self, *args, **kwargs):
        return None


def service(owns: bool = True) -> WeeklyReportService:
    return WeeklyReportService(ServiceContext(
        user=CurrentUser(id="p1", email=None, role="authenticated", token="t"),
        settings=Settings(), supabase=Supabase(Scope(owns)), ai=None,
    ))


pytestmark = pytest.mark.asyncio


async def test_totals_compare_this_week_with_the_last():
    report = await service().report("c1", today=TODAY)
    assert (report.start, report.end) == (date(2026, 11, 12), TODAY)
    assert report.minutes == 17, "600 + 300 + 90 seconds, rounded up"
    assert report.previous_minutes == 4
    assert report.active_days == 3, "time alone counts as an active day"
    assert report.previous_active_days == 1
    assert report.activities == 5 and report.previous_activities == 1
    assert report.points == 50


async def test_each_activity_has_its_week_and_the_one_before():
    report = await service().report("c1", today=TODAY)
    by = {m.module: m for m in report.modules}
    assert [m.module for m in report.modules] == ["reading", "writing", "pronunciation", "handwriting", "game", "story"]
    assert (by["writing"].attempts, by["writing"].average_score) == (2, 85)
    assert (by["writing"].previous_attempts, by["writing"].previous_average_score) == (1, 60)
    assert by["game"].attempts == 1 and by["game"].average_score == 80, "unfinished rounds are not counted"
    assert by["story"].attempts == 1 and by["story"].average_score is None, "stories have no score"
    assert by["reading"].attempts == 0 and by["reading"].previous_attempts == 1


async def test_highlights_need_enough_attempts_to_mean_something():
    report = await service().report("c1", today=TODAY)
    assert report.most_practised == "pronunciation"
    assert report.strongest == "writing", "handwriting's 95 is one attempt — not enough to judge"
    assert report.needs_practice == "pronunciation", "an average of 55 over three attempts"


async def test_a_quiet_week_is_zeros_not_an_error():
    original = dict(TABLES)
    try:
        for key in TABLES:
            TABLES[key] = []
        report = await service().report("c1", today=TODAY)
        assert report.minutes == 0 and report.active_days == 0
        assert report.most_practised is None and report.strongest is None and report.needs_practice is None
    finally:
        TABLES.update(original)


async def test_another_familys_child_is_refused():
    with pytest.raises(AuthorizationError):
        await service(owns=False).report("someone-else", today=TODAY)


# -- The route: Plus and Family only --------------------------------------------


def client(settings, plan: str | None) -> TestClient:
    billing = FakeBilling(parent_id=None)
    if plan:
        billing.subscribe(plan)
    app = create_app(settings)
    app.state.supabase = BillingSupabase(billing, Supabase(Scope()))
    app.state.ai = None
    return TestClient(app)


def test_free_sees_it_locked(settings, auth_headers, primed_jwks):
    response = client(settings, None).get("/api/v1/progress/weekly-report", params={"child_id": "c1"}, headers=auth_headers)
    assert response.status_code == 403
    assert response.json()["code"] == "feature_locked"
    assert response.json()["details"]["required_plan"] == "plus"


@pytest.mark.parametrize("plan", ["plus", "family"])
def test_plus_and_family_get_the_report(settings, auth_headers, primed_jwks, plan):
    response = client(settings, plan).get("/api/v1/progress/weekly-report", params={"child_id": "c1"}, headers=auth_headers)
    assert response.status_code == 200, response.text
    body = response.json()
    assert {"minutes", "previous_minutes", "active_days", "modules", "strongest"} <= set(body)
    assert len(body["modules"]) == 6
