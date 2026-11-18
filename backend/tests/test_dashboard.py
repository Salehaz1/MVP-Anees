"""لوحة التقدم — the child's number, measured time, and the AI summary.

What these protect is mostly a boundary: every figure on the dashboard belongs
to exactly one child, and the summary is only ever written from that child's
own records.
"""

from __future__ import annotations

from datetime import date, datetime, timedelta, timezone

import pytest

from app.core.config import Settings
from app.core.errors import AuthorizationError, ValidationError
from app.core.security import CurrentUser
from app.models import ActivityKind
from app.services.ai_service import AIUnavailableError
from app.services.base import ServiceContext
from app.services.insight_service import (
    MIN_GRADED_ATTEMPTS,
    InsightService,
    InsightsPayload,
    InsightStatus,
)
from app.services.progress_service import ProgressService

pytestmark = pytest.mark.asyncio


# ---------------------------------------------------------------------------
# Fakes
# ---------------------------------------------------------------------------

PROGRESS = {
    "child_id": "c1", "name": "ليان", "age": 7, "level": "beginner",
    "points": 447, "streak_days": 5, "level_progress": 0.45,
    "writing_attempts": 12, "writing_average": 87,
    "pronunciation_attempts": 20, "pronunciation_average": 82,
    "handwriting_attempts": 6, "handwriting_average": 71,
    "reading_sessions": 4, "reading_average": 90,
    "games_played": 3, "best_game_accuracy": 80,
    "stories_created": 2, "achievements_earned": 1, "total_minutes": 40,
}


class FakeScope:
    """Records every read, so a test can ask *whose* rows were requested."""

    def __init__(self, *, owned=("c1",), progress=None, tables=None):
        self.owned = set(owned)
        self.progress = progress
        self.tables = tables or {}
        self.reads: list[tuple[str, dict]] = []
        self.inserted: list[tuple[str, dict]] = []
        self.updated: list[tuple[str, dict, dict]] = []

    async def select(self, table, *, columns="*", filters=None, order=None, limit=None):
        filters = filters or {}
        self.reads.append((table, filters))
        if table == "children":
            child = filters.get("id", "").removeprefix("eq.")
            if child in self.owned:
                return [{"id": child, "name": "ليان", "age": 7,
                         "level": "beginner", "child_number": 1001}]
            return []
        if table == "child_progress":
            return [self.progress] if self.progress else []
        return list(self.tables.get(table, []))

    async def insert(self, table, payload):
        self.inserted.append((table, payload))
        self.tables.setdefault(table, []).append(payload)
        return [payload]

    async def update(self, table, *, filters, payload):
        self.updated.append((table, filters, payload))
        for row in self.tables.get(table, []):
            row.update(payload)
        return self.tables.get(table, [])


class FakeSupabase:
    def __init__(self, scope):
        self._scope = scope
        self.rpc: list[tuple[str, dict]] = []

    def as_user(self, token):
        return self._scope

    async def request(self, method, path, *, token=None, json=None, **kwargs):
        self.rpc.append((path, json))
        return None


class FakeAI:
    """Stands in for `ai_service`. Returns one payload, or raises."""

    def __init__(self, payload=None, error=None):
        self.payload = payload
        self.error = error
        self.calls: list[str] = []

    async def complete_structured(self, schema, *, system, user_content, **kwargs):
        self.calls.append(user_content)
        if self.error:
            raise self.error
        return schema.model_validate(self.payload), None


GOOD = {
    "child_strengths": ["أنت تقرأ القصص بتركيز رائع!"],
    "child_practice": ["لنتمرّن معًا على حرف الضاد."],
    "parent_summary": "طفلك يتقدّم جيدًا في القراءة بمتوسط 90%، ويحتاج إلى تمرين في الخط.",
    "parent_tips": ["اقرأ معه قصة قصيرة كل مساء."],
}


def build(*, ai=None, **scope_kwargs):
    scope = FakeScope(**scope_kwargs)
    supabase = FakeSupabase(scope)
    context = ServiceContext(
        user=CurrentUser(id="p1", email=None, role="authenticated", token="t"),
        settings=Settings(), supabase=supabase, ai=ai,
    )
    return context, scope, supabase


# ---------------------------------------------------------------------------
# The child's number
# ---------------------------------------------------------------------------


async def test_the_dashboard_carries_the_childs_number():
    context, _, _ = build(progress=PROGRESS)
    data = await ProgressService(context).child_progress("c1")
    assert data.child_number == 1001


async def test_a_database_without_the_number_still_answers():
    """Before migration 0006 the column does not exist. The dashboard must not
    fail for want of a label."""
    context, scope, _ = build(progress=PROGRESS)

    async def select(table, **kwargs):
        if table == "children":
            return [{"id": "c1", "name": "ليان", "age": 7, "level": "beginner"}]
        return [PROGRESS] if table == "child_progress" else []

    scope.select = select
    data = await ProgressService(context).child_progress("c1")
    assert data.child_number is None


# ---------------------------------------------------------------------------
# Measured time
# ---------------------------------------------------------------------------


async def test_time_is_recorded_against_the_child_it_belongs_to():
    context, _, supabase = build()
    recorded = await ProgressService(context).record_time("c1", ActivityKind.WRITING, 95)

    assert recorded == 95
    assert supabase.rpc == [(
        "rpc/add_child_time",
        {"target_child": "c1", "kind": "writing", "spent_seconds": 95},
    )]


async def test_time_for_another_parents_child_is_refused():
    context, _, supabase = build()
    with pytest.raises(AuthorizationError):
        await ProgressService(context).record_time("someone-else", ActivityKind.GAME, 60)
    assert supabase.rpc == [], "nothing may be written before ownership is confirmed"


async def test_a_mis_tap_is_not_practice():
    context, _, supabase = build()
    assert await ProgressService(context).record_time("c1", ActivityKind.READING, 3) == 0
    assert supabase.rpc == []


async def test_a_phone_left_open_is_capped():
    context, _, supabase = build()
    recorded = await ProgressService(context).record_time("c1", ActivityKind.STORY, 20_000)
    assert recorded == ProgressService.MAX_SECONDS
    assert supabase.rpc[0][1]["spent_seconds"] == ProgressService.MAX_SECONDS


async def test_negative_time_is_rejected():
    context, _, _ = build()
    with pytest.raises(ValidationError):
        await ProgressService(context).record_time("c1", ActivityKind.GAME, -1)


async def test_the_week_reports_seconds_and_rounds_minutes_up():
    """Forty seconds of practice is a minute on the chart, not nothing."""
    today = date.today().isoformat()
    context, _, _ = build(
        progress=PROGRESS,
        tables={"daily_progress": [
            {"day": today, "activities_completed": 2, "seconds_spent": 40, "minutes_spent": 1},
        ]},
    )
    data = await ProgressService(context).child_progress("c1")
    last = data.weekly_activity[-1]
    assert (last.seconds, last.minutes) == (40, 1)


async def test_a_row_from_before_seconds_existed_reads_as_its_minutes():
    today = date.today().isoformat()
    context, _, _ = build(
        progress=PROGRESS,
        tables={"daily_progress": [
            {"day": today, "activities_completed": 3, "minutes_spent": 12},
        ]},
    )
    data = await ProgressService(context).child_progress("c1")
    assert data.weekly_activity[-1].seconds == 720
    assert data.weekly_activity[-1].minutes == 12


async def test_no_activity_recorder_guesses_minutes_any_more():
    """Each of the six used to add a fixed number of minutes per attempt. With
    the app timing activities, a guess on top would count the time twice."""
    import pathlib
    import re

    services = pathlib.Path(__file__).resolve().parent.parent / "app" / "services"
    for path in services.glob("*_service.py"):
        for value in re.findall(r'"spent_minutes":\s*([^,\n]+)', path.read_text()):
            assert value.strip() == "0", f"{path.name} still adds {value} minutes"


# ---------------------------------------------------------------------------
# The summary
# ---------------------------------------------------------------------------


async def test_too_little_activity_gets_no_summary_and_no_model_call():
    ai = FakeAI(payload=GOOD)
    thin = dict(PROGRESS, writing_attempts=2, pronunciation_attempts=1,
                handwriting_attempts=0, reading_sessions=0, games_played=0)
    context, _, _ = build(ai=ai, progress=thin)

    data = await InsightService(context).insights("c1")

    assert data.status == InsightStatus.NOT_ENOUGH
    assert data.graded_attempts == 3
    assert data.attempts_needed == MIN_GRADED_ATTEMPTS
    assert ai.calls == []


async def test_a_new_child_gets_not_enough_rather_than_an_error():
    context, _, _ = build(ai=FakeAI(payload=GOOD), progress=None)
    data = await InsightService(context).insights("c1")
    assert data.status == InsightStatus.NOT_ENOUGH
    assert data.graded_attempts == 0


async def test_another_parents_child_is_refused_before_anything_is_read():
    ai = FakeAI(payload=GOOD)
    context, scope, _ = build(ai=ai, progress=PROGRESS)
    with pytest.raises(AuthorizationError):
        await InsightService(context).insights("someone-else")
    assert [table for table, _ in scope.reads] == ["children"]
    assert ai.calls == []


async def test_every_read_is_filtered_by_this_childs_id():
    """The summary is written from one child's records. A query without the
    child's id would be a query across the family."""
    context, scope, _ = build(ai=FakeAI(payload=GOOD), progress=PROGRESS)
    await InsightService(context).insights("c1")

    for table, filters in scope.reads:
        if table == "children":
            assert filters.get("id") == "eq.c1"
        else:
            assert filters.get("child_id") == "eq.c1", f"{table} was read without the child's id"


async def test_the_model_is_given_figures_and_no_name():
    ai = FakeAI(payload=GOOD)
    context, _, _ = build(ai=ai, progress=PROGRESS)
    await InsightService(context).insights("c1")

    prompt = ai.calls[0]
    assert "ليان" not in prompt
    assert "c1" not in prompt
    assert "تحسين النطق: 20 محاولة، متوسط 82%" in prompt
    assert "رفيق القراءة: 4 جلسة" in prompt


async def test_the_summary_is_stored_against_the_child():
    context, scope, _ = build(ai=FakeAI(payload=GOOD), progress=PROGRESS)
    data = await InsightService(context).insights("c1")

    assert data.status == InsightStatus.READY
    assert data.strengths == GOOD["child_strengths"]
    assert data.parent_summary == GOOD["parent_summary"]
    table, row = scope.inserted[0]
    assert table == "child_insights"
    assert row["child_id"] == "c1"


async def test_unchanged_records_reuse_the_stored_summary():
    ai = FakeAI(payload=GOOD)
    context, _, _ = build(ai=ai, progress=PROGRESS)
    service = InsightService(context)

    await service.insights("c1")
    again = await service.insights("c1")

    assert len(ai.calls) == 1, "nothing changed, so nothing should be regenerated"
    assert again.strengths == GOOD["child_strengths"]


async def test_new_activity_does_not_regenerate_within_a_day():
    ai = FakeAI(payload=GOOD)
    context, scope, _ = build(ai=ai, progress=dict(PROGRESS))
    service = InsightService(context)
    start = datetime(2026, 11, 16, 9, tzinfo=timezone.utc)

    await service.insights("c1", now=start)
    scope.progress["writing_attempts"] = 13
    await service.insights("c1", now=start + timedelta(hours=3))

    assert len(ai.calls) == 1


async def test_new_activity_regenerates_after_a_day():
    ai = FakeAI(payload=GOOD)
    context, scope, _ = build(ai=ai, progress=dict(PROGRESS))
    service = InsightService(context)
    start = datetime(2026, 11, 16, 9, tzinfo=timezone.utc)

    await service.insights("c1", now=start)
    scope.progress["writing_attempts"] = 13
    await service.insights("c1", now=start + timedelta(hours=25))

    assert len(ai.calls) == 2
    assert scope.updated, "the stored row is replaced, not duplicated"


async def test_a_busy_provider_with_nothing_stored_says_unavailable():
    ai = FakeAI(error=AIUnavailableError(code="ai_unavailable"))
    context, _, _ = build(ai=ai, progress=PROGRESS)
    data = await InsightService(context).insights("c1")
    assert data.status == InsightStatus.UNAVAILABLE
    assert data.strengths == []


async def test_a_busy_provider_falls_back_to_yesterdays_summary():
    context, scope, _ = build(ai=FakeAI(payload=GOOD), progress=dict(PROGRESS))
    start = datetime(2026, 11, 16, 9, tzinfo=timezone.utc)
    await InsightService(context).insights("c1", now=start)

    scope.progress["games_played"] = 9
    context.ai = FakeAI(error=AIUnavailableError(code="ai_unavailable"))
    data = await InsightService(context).insights("c1", now=start + timedelta(days=2))

    assert data.status == InsightStatus.READY
    assert data.strengths == GOOD["child_strengths"]


# --- What a child may read --------------------------------------------------


@pytest.mark.parametrize(
    "sentence",
    [
        "عندك خطأ في الهمزة.",
        "أنت ضعيف في الخط.",
        "لقد فشل هذا التمرين.",
        "حصلت على 82% في النطق.",
        "أجبت عن ٣ أسئلة.",
        "   ",
    ],
)
async def test_sentences_a_child_must_not_read_are_dropped(sentence):
    assert InsightService._for_child([sentence]) == []


async def test_good_sentences_for_the_child_are_kept_and_capped_at_two():
    kept = InsightService._for_child(["أحسنت!", "قراءتك جميلة.", "خطّك يتحسّن."])
    assert kept == ["أحسنت!", "قراءتك جميلة."]


async def test_a_summary_with_nothing_usable_for_the_child_is_discarded():
    """If every sentence for the child broke the rules there is no summary —
    showing only the parent half would hide that the child half failed."""
    bad = dict(GOOD, child_strengths=["أنت ضعيف في كل شيء."])
    context, scope, _ = build(ai=FakeAI(payload=bad), progress=PROGRESS)
    data = await InsightService(context).insights("c1")
    assert data.status == InsightStatus.UNAVAILABLE
    assert scope.inserted == []


async def test_practice_lines_that_break_the_rules_are_dropped_but_the_rest_stays():
    mixed = dict(GOOD, child_practice=["عندك أخطاء كثيرة.", "جرّب كتابة حرف العين ببطء."])
    context, _, _ = build(ai=FakeAI(payload=mixed), progress=PROGRESS)
    data = await InsightService(context).insights("c1")
    assert data.practice == ["جرّب كتابة حرف العين ببطء."]


# --- Evidence ----------------------------------------------------------------


async def test_a_letter_needs_more_than_one_attempt_to_be_named():
    rows = [
        {"target_letter": "ض", "is_correct": False},
        {"target_letter": "ب", "is_correct": True},
        {"target_letter": "ب", "is_correct": True},
        {"target_letter": "ظ", "is_correct": False},
        {"target_letter": "ظ", "is_correct": False},
    ]
    strong, practise = InsightService._letters(
        rows, score=lambda row: 100 if row["is_correct"] else 0
    )
    assert strong == ["ب"]
    assert practise == ["ظ"], "one slip at ض is not a pattern"


async def test_evidence_names_letters_and_spelling_rules():
    context, _, _ = build(
        ai=FakeAI(payload=GOOD),
        progress=PROGRESS,
        tables={
            "pronunciation_attempts": [
                {"target_letter": "ب", "is_correct": True},
                {"target_letter": "ب", "is_correct": True},
                {"target_letter": "ض", "is_correct": False},
                {"target_letter": "ض", "is_correct": False},
            ],
            "common_writing_errors": [
                {"wrong": "الى", "correct": "إلى", "occurrences": 9},
            ],
        },
    )
    evidence = await InsightService(context)._evidence("c1")
    joined = "\n".join(evidence.lines)

    assert "حروف ينطقها جيدًا: ب" in joined
    assert "حروف تحتاج إلى تمرين: ض" in joined
    assert "(9 مرة)" in joined
    assert evidence.graded_attempts == 12 + 20 + 6 + 4 + 3


async def test_stories_are_evidence_but_not_graded_attempts():
    only_stories = dict(PROGRESS, writing_attempts=0, pronunciation_attempts=0,
                        handwriting_attempts=0, reading_sessions=0, games_played=0,
                        stories_created=9)
    context, _, _ = build(ai=FakeAI(payload=GOOD), progress=only_stories)
    evidence = await InsightService(context)._evidence("c1")
    assert evidence.graded_attempts == 0
    assert any("اصنع قصتك" in line for line in evidence.lines)


async def test_the_same_records_always_give_the_same_fingerprint():
    context, _, _ = build(ai=FakeAI(payload=GOOD), progress=PROGRESS)
    service = InsightService(context)
    first = await service._evidence("c1")
    second = await service._evidence("c1")
    assert first.fingerprint == second.fingerprint


def test_the_schema_requires_a_strength():
    with pytest.raises(Exception):
        InsightsPayload.model_validate(dict(GOOD, child_strengths=[]))
