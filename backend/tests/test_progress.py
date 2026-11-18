"""لوحة الأهل, and the Arabic error classifier behind it."""

from __future__ import annotations

from datetime import date, timedelta

import pytest

from app.services.base import ServiceContext
from app.services.progress_service import WEEKDAY_LABELS, ProgressService
from app.verification.error_categories import ErrorCategory, classify, summarise

pytestmark = pytest.mark.asyncio


# ---------------------------------------------------------------------------
# The classifier
# ---------------------------------------------------------------------------


@pytest.mark.parametrize(
    ("wrong", "correct", "expected"),
    [
        # Hamza — the substitution case and the added-mark case.
        ("الى", "إلى", ErrorCategory.HAMZA),
        ("اكلت", "أكلت", ErrorCategory.HAMZA),
        ("قرا", "قرأ", ErrorCategory.HAMZA),
        ("سماء", "سما", ErrorCategory.HAMZA),
        # Tā' marbūṭa.
        ("المدرسه", "المدرسة", ErrorCategory.TA_MARBUTA),
        ("مدرسه", "مدرسة", ErrorCategory.TA_MARBUTA),
        # Alif maqṣūra.
        ("علي", "على", ErrorCategory.ALIF_MAQSURA),
        ("مستشفي", "مستشفى", ErrorCategory.ALIF_MAQSURA),
        # Tanwīn.
        ("جدا", "جدًا", ErrorCategory.TANWIN),
        ("كتابا", "كتابًا", ErrorCategory.TANWIN),
        # Definite article.
        ("مدرسة", "المدرسة", ErrorCategory.DEFINITE_ARTICLE),
        # Number and gender agreement.
        ("ذهب", "ذهبوا", ErrorCategory.AGREEMENT),
        ("ذهب", "ذهبا", ErrorCategory.AGREEMENT),
        ("طالبان", "طالبين", ErrorCategory.AGREEMENT),
        ("معلمين", "معلمون", ErrorCategory.AGREEMENT),
    ],
)
def test_corrections_are_classified_by_the_rule_they_teach(wrong, correct, expected):
    assert classify(wrong, correct) == expected


def test_a_bare_alif_added_at_the_end_is_agreement_not_hamza():
    """The distinction that needed a rule of its own.

    A bare alif carries no hamza information — ذهب → ذهبا adds one as the dual
    verb ending. Only the marked forms (أ إ آ ء ؤ ئ) indicate a hamza mistake
    when a character is added rather than swapped.
    """
    assert classify("ذهب", "ذهبا") == ErrorCategory.AGREEMENT
    assert classify("قرا", "قرأ") == ErrorCategory.HAMZA


def test_an_unrecognisable_correction_falls_back_rather_than_raising():
    assert classify("", "") == ErrorCategory.OTHER
    assert classify("كتاب", "قصة") == ErrorCategory.OTHER


def test_every_category_has_arabic_title_and_hint():
    """A count without a next step is a report card. The panel exists so a
    parent knows what to practise."""
    for category in ErrorCategory:
        assert category.title.strip()
        assert category.hint.strip()
        assert any("؀" <= ch <= "ۿ" for ch in category.title)
        assert any("؀" <= ch <= "ۿ" for ch in category.hint)


# ---------------------------------------------------------------------------
# Grouping
# ---------------------------------------------------------------------------


def test_errors_group_by_category_and_sort_by_frequency():
    rows = [
        {"wrong": "الى", "correct": "إلى", "occurrences": 9},
        {"wrong": "اكلت", "correct": "أكلت", "occurrences": 5},
        {"wrong": "المدرسه", "correct": "المدرسة", "occurrences": 6},
        {"wrong": "علي", "correct": "على", "occurrences": 8},
    ]
    summary = summarise(rows)

    assert summary[0]["category"] == "hamza"
    assert summary[0]["occurrences"] == 14, "the two hamza pairs should sum"
    assert [item["occurrences"] for item in summary] == [14, 8, 6]


def test_each_group_carries_a_couple_of_examples():
    """A parent needs to recognise the pattern, not read every word their child
    has ever misspelled."""
    rows = [
        {"wrong": f"كلمه{i}", "correct": f"كلمة{i}", "occurrences": 1}
        for i in range(6)
    ]
    summary = summarise(rows)
    assert len(summary[0]["examples"]) == 2


def test_zero_occurrence_rows_are_ignored():
    assert summarise([{"wrong": "الى", "correct": "إلى", "occurrences": 0}]) == []


def test_the_panel_is_capped():
    rows = [
        {"wrong": "الى", "correct": "إلى", "occurrences": 5},
        {"wrong": "مدرسه", "correct": "مدرسة", "occurrences": 4},
        {"wrong": "علي", "correct": "على", "occurrences": 3},
        {"wrong": "جدا", "correct": "جدًا", "occurrences": 2},
        {"wrong": "مدرسة", "correct": "المدرسة", "occurrences": 2},
        {"wrong": "ذهب", "correct": "ذهبوا", "occurrences": 1},
        {"wrong": "كتاب", "correct": "قصة", "occurrences": 1},
    ]
    assert len(summarise(rows, limit=3)) == 3


# ---------------------------------------------------------------------------
# The dashboard
# ---------------------------------------------------------------------------


class FakeScope:
    def __init__(self, *, owns=True, progress=None, daily=None, errors=None):
        self.owns = owns
        self.progress = progress
        self.daily = daily or []
        self.errors = errors or []

    async def select(self, table, **kwargs):
        if table == "children":
            return [{"id": "c1", "name": "سارة", "age": 8, "level": "intermediate"}] if self.owns else []
        if table == "child_progress":
            return [self.progress] if self.progress else []
        if table == "daily_progress":
            return self.daily
        if table == "common_writing_errors":
            return self.errors
        return []


class FakeSupabase:
    def __init__(self, scope):
        self._scope = scope

    def as_user(self, token):
        return self._scope

    async def request(self, *args, **kwargs):
        return None


def build(**kwargs):
    from app.core.config import Settings
    from app.core.security import CurrentUser

    scope = FakeScope(**kwargs)
    context = ServiceContext(
        user=CurrentUser(id="p1", email=None, role="authenticated", token="t"),
        settings=Settings(), supabase=FakeSupabase(scope), ai=None,
    )
    return ProgressService(context), scope


FULL_PROGRESS = {
    "child_id": "c1", "name": "سارة", "age": 8, "level": "intermediate",
    "points": 1240, "streak_days": 7, "level_progress": 0.6,
    "writing_attempts": 48, "writing_average": 87,
    "pronunciation_attempts": 20, "pronunciation_average": 82,
    "handwriting_attempts": 15, "handwriting_average": 79,
    "reading_sessions": 12, "reading_average": 90,
    "games_played": 23, "best_game_accuracy": 90,
    "stories_created": 12, "achievements_earned": 4, "total_minutes": 180,
}


async def test_the_dashboard_reports_every_module():
    service, _ = build(progress=FULL_PROGRESS)
    data = await service.child_progress("c1")

    assert data.name == "سارة"
    assert data.writing.attempts == 48
    assert data.writing.average_score == 87
    assert data.pronunciation.average_score == 82
    assert data.handwriting.average_score == 79
    assert data.games_played == 23
    assert data.stories_created == 12
    assert data.streak_days == 7


async def test_a_child_with_no_activity_gets_zeros_not_an_error():
    """A parent checking on day one should see an empty dashboard, not a
    failure."""
    service, _ = build(progress=None)
    data = await service.child_progress("c1")

    assert data.points == 0
    assert data.writing.attempts == 0
    assert data.name == "سارة", "falls back to the child row"
    assert len(data.weekly_activity) == 7


async def test_another_parents_child_is_refused():
    from app.core.errors import AuthorizationError

    service, _ = build(owns=False)
    with pytest.raises(AuthorizationError):
        await service.child_progress("someone-else")


# --- The weekly chart ------------------------------------------------------


async def test_the_week_always_has_seven_days():
    """A chart that omits quiet days silently rescales and makes an inactive
    week look identical to a busy one. The gaps are the information."""
    today = date.today()
    service, _ = build(
        progress=FULL_PROGRESS,
        daily=[{"day": today.isoformat(), "activities_completed": 3, "minutes_spent": 12}],
    )
    data = await service.child_progress("c1")

    assert len(data.weekly_activity) == 7
    assert sum(day.activities for day in data.weekly_activity) == 3
    assert sum(1 for day in data.weekly_activity if day.activities == 0) == 6


async def test_every_day_carries_an_arabic_label():
    service, _ = build(progress=FULL_PROGRESS)
    data = await service.child_progress("c1")

    for day in data.weekly_activity:
        assert day.label in WEEKDAY_LABELS


async def test_the_labels_follow_the_saturday_first_week():
    """ICU reports Sunday as first weekday for ar_SA, which would shift every
    bar one column off its label. The mapping is explicit for that reason."""
    service, _ = build(progress=FULL_PROGRESS)
    data = await service.child_progress("c1")

    for day in data.weekly_activity:
        expected = WEEKDAY_LABELS[{5: 0, 6: 1, 0: 2, 1: 3, 2: 4, 3: 5, 4: 6}[day.day.weekday()]]
        assert day.label == expected, f"{day.day} labelled {day.label}"


async def test_days_outside_the_window_are_ignored():
    old = (date.today() - timedelta(days=40)).isoformat()
    service, _ = build(
        progress=FULL_PROGRESS,
        daily=[{"day": old, "activities_completed": 99, "minutes_spent": 99}],
    )
    data = await service.child_progress("c1")

    assert sum(day.activities for day in data.weekly_activity) == 0


# --- The error panel -------------------------------------------------------


async def test_common_errors_reach_the_dashboard_grouped():
    service, _ = build(
        progress=FULL_PROGRESS,
        errors=[
            {"wrong": "الى", "correct": "إلى", "occurrences": 9},
            {"wrong": "اكلت", "correct": "أكلت", "occurrences": 5},
            {"wrong": "المدرسه", "correct": "المدرسة", "occurrences": 6},
        ],
    )
    data = await service.child_progress("c1")

    assert data.common_errors[0]["category"] == "hamza"
    assert data.common_errors[0]["occurrences"] == 14
    assert data.common_errors[0]["hint"]


async def test_an_unreadable_error_view_does_not_take_the_dashboard_down():
    """The panel is one section. Losing it should not lose the numbers."""
    class Broken(FakeScope):
        async def select(self, table, **kwargs):
            if table == "common_writing_errors":
                raise RuntimeError("view unavailable")
            return await super().select(table, **kwargs)

    from app.core.config import Settings
    from app.core.security import CurrentUser

    scope = Broken(progress=FULL_PROGRESS)
    service = ProgressService(ServiceContext(
        user=CurrentUser(id="p", email=None, role="authenticated", token="t"),
        settings=Settings(), supabase=FakeSupabase(scope), ai=None,
    ))

    data = await service.child_progress("c1")
    assert data.common_errors == []
    assert data.writing.attempts == 48


# --- The route -------------------------------------------------------------


def test_the_dashboard_route_serves_the_service_result(settings, auth_headers, primed_jwks):
    """Through the HTTP layer, not just the service.

    Every test above calls ProgressService directly, which is how the handler
    shipped calling `vars()` on the service's slots dataclasses — a TypeError,
    so GET /progress/child/{id} answered 500 for every child while every
    service test passed. Found by calling the route against a real database.
    """
    from fastapi.testclient import TestClient

    from app.main import create_app

    app = create_app(settings)
    # Lifespan is not entered (no `with`), so the clients it would build are
    # replaced here by the same fakes the service tests use.
    # A Plus family: recurring errors are a Plus/Family section (migration
    # 0007), and the route withholds them on the free plan — see the next test.
    from tests.billing_fakes import BillingSupabase, FakeBilling

    app.state.supabase = BillingSupabase(
        FakeBilling(parent_id=None).subscribe("plus"),
        FakeSupabase(FakeScope(
            progress=FULL_PROGRESS,
            daily=[{"day": date.today().isoformat(), "activities_completed": 3, "minutes_spent": 12}],
            errors=[{"wrong": "الى", "correct": "إلى", "occurrences": 9}],
        )),
    )
    app.state.ai = None

    response = TestClient(app).get("/api/v1/progress/child/c1", headers=auth_headers)

    assert response.status_code == 200, response.text
    body = response.json()
    assert body["writing"] == {"attempts": 48, "average_score": 87}
    assert body["pronunciation"] == {"attempts": 20, "average_score": 82}
    assert body["handwriting"] == {"attempts": 15, "average_score": 79}
    assert body["reading"] == {"attempts": 12, "average_score": 90}
    assert len(body["weekly_activity"]) == 7
    assert body["common_errors"][0]["category"] == "hamza"


def test_the_free_plan_dashboard_withholds_the_advanced_sections(settings, auth_headers, primed_jwks):
    """Free: totals, minutes and percentages; recurring errors, the AI summary
    and the weekly report are locked — and the errors are not sent at all,
    so the lock is not only drawn by the app."""
    from fastapi.testclient import TestClient

    from app.main import create_app
    from tests.billing_fakes import BillingSupabase, FakeBilling

    app = create_app(settings)
    app.state.supabase = BillingSupabase(
        FakeBilling(parent_id=None),
        FakeSupabase(FakeScope(
            progress=FULL_PROGRESS,
            daily=[{"day": date.today().isoformat(), "activities_completed": 3, "minutes_spent": 12}],
            errors=[{"wrong": "الى", "correct": "إلى", "occurrences": 9}],
        )),
    )
    app.state.ai = None

    body = TestClient(app).get("/api/v1/progress/child/c1", headers=auth_headers).json()

    assert body["writing"] == {"attempts": 48, "average_score": 87}, "totals stay visible"
    assert body["total_minutes"] >= 0
    assert body["common_errors"] == []
    assert set(body["locked_features"]) == {"dashboard_ai_summary", "dashboard_advanced", "weekly_report"}
