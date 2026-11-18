"""Points, streaks and time are recorded with the service role.

Since migration 0010 a parent's token cannot execute `touch_child_activity` or
`add_child_time` — otherwise anyone signed in could award their own child any
number of points through PostgREST. These tests drive every activity's
recording path and check two things: the call carries the service key, never
the parent's token, and the points are what each activity has always awarded.

The database side (a parent's token refused, the service role accepted) is in
scripts/sql-harness/01_rls_tests.sql.
"""

from __future__ import annotations

import pathlib

import pytest

from app.core.config import Settings
from app.core.errors import UpstreamError
from app.core.security import CurrentUser
from app.ml.handwriting import HandwritingResult
from app.ml.pronunciation import PronunciationResult
from app.models.common import ActivityKind
from app.services.base import ServiceContext
from app.services.game_service import GameService
from app.services.handwriting_service import HandwritingService
from app.services.progress_service import ProgressService
from app.services.pronunciation_service import PronunciationService
from app.services.reading_service import ReadingService
from app.services.story_service import StoryService
from app.services.writing_service import WritingService

pytestmark = pytest.mark.asyncio

PARENT_TOKEN = "parent-jwt"
SERVICE_KEY = "service-role-key"


class Scope:
    async def select(self, table, **kwargs):
        if table == "children":
            return [{"id": "c1", "parent_id": "p1", "level": "beginner"}]
        return []

    async def insert(self, table, payload):
        return [{"id": "row-1"}]


class RecordingSupabase:
    def __init__(self):
        self.calls: list[dict] = []

    def as_user(self, token):
        return Scope()

    async def request(self, method, path, *, token=None, json=None, **kwargs):
        self.calls.append({"method": method, "path": path, "token": token, "json": json})
        return None


def context(service_key: str = SERVICE_KEY) -> tuple[ServiceContext, RecordingSupabase]:
    supabase = RecordingSupabase()
    ctx = ServiceContext(
        user=CurrentUser(id="p1", email=None, role="authenticated", token=PARENT_TOKEN),
        settings=Settings(supabase_service_role_key=service_key),
        supabase=supabase,
        ai=None,
    )
    return ctx, supabase


def only_activity_call(supabase: RecordingSupabase) -> dict:
    calls = [c for c in supabase.calls if c["path"] == "rpc/touch_child_activity"]
    assert len(calls) == 1, supabase.calls
    call = calls[0]
    assert call["token"] == SERVICE_KEY, "points must be awarded with the service role"
    assert call["token"] != PARENT_TOKEN
    return call["json"]


def pronunciation(is_correct: bool) -> PronunciationResult:
    return PronunciationResult(
        target_letter="ب", predicted_letter="ب" if is_correct else "ت",
        confidence=90.0, target_probability=80.0 if is_correct else 10.0,
        score=90 if is_correct else 20, is_correct=is_correct,
    )


def handwriting(tier: str) -> HandwritingResult:
    return HandwritingResult(
        target_letter="ب", predicted_letter="ب", score=90, tier=tier,
        top_alternatives=[], ink_fraction=0.1,
    )


@pytest.mark.parametrize("score,points", [(100, 10), (87, 8), (20, 5)])
async def test_writing(score, points):
    ctx, supabase = context()
    await WritingService(ctx)._record_activity("c1", score)
    body = only_activity_call(supabase)
    assert body == {"target_child": "c1", "kind": "writing", "earned_points": points, "spent_minutes": 0}


@pytest.mark.parametrize("correct,points", [(True, 10), (False, 3)])
async def test_pronunciation(correct, points):
    ctx, supabase = context()
    await PronunciationService(ctx, model=None)._record_activity("c1", pronunciation(correct))
    body = only_activity_call(supabase)
    assert body["kind"] == "pronunciation" and body["earned_points"] == points


@pytest.mark.parametrize("tier,points", [("excellent", 10), ("good", 7), ("needs_work", 3)])
async def test_handwriting(tier, points):
    ctx, supabase = context()
    await HandwritingService(ctx, model=None)._record_activity("c1", handwriting(tier))
    body = only_activity_call(supabase)
    assert body["kind"] == "handwriting" and body["earned_points"] == points


async def test_story():
    ctx, supabase = context()
    await StoryService(ctx, retriever=None)._record_activity("c1")
    body = only_activity_call(supabase)
    assert body["kind"] == "story" and body["earned_points"] == 15


@pytest.mark.parametrize("score,points", [(100, 10), (60, 6), (0, 5)])
async def test_reading(score, points):
    ctx, supabase = context()
    await ReadingService(ctx, retriever=None)._save_attempt(
        child_id="c1", story_id="s1", total=5, correct=score // 20,
        score=score, duration_seconds=40,
    )
    body = only_activity_call(supabase)
    assert body["kind"] == "reading" and body["earned_points"] == points


@pytest.mark.parametrize("score,points", [(100, 50), (40, 20), (0, 5)])
async def test_game(score, points):
    ctx, supabase = context()
    await GameService(ctx, word_bank=None)._record_activity("c1", score)
    body = only_activity_call(supabase)
    assert body["kind"] == "game" and body["earned_points"] == points


async def test_time():
    ctx, supabase = context()
    recorded = await ProgressService(ctx).record_time("c1", ActivityKind.READING, 120)
    assert recorded == 120
    (call,) = supabase.calls
    assert call["path"] == "rpc/add_child_time"
    assert call["token"] == SERVICE_KEY
    assert call["json"] == {"target_child": "c1", "kind": "reading", "spent_seconds": 120}


async def test_missing_service_key_records_nothing_with_the_parent_token():
    """Without the key, the call fails — it never falls back to the parent's
    token, which the database would refuse anyway."""
    ctx, supabase = context(service_key="")
    with pytest.raises(UpstreamError):
        _ = ctx.service_token
    await WritingService(ctx)._record_activity("c1", 90)
    assert supabase.calls == []


def test_no_service_sends_the_parent_token_to_these_functions():
    """A new activity that copies an old call site would reintroduce the hole."""
    services = pathlib.Path(__file__).resolve().parents[1] / "app" / "services"
    offenders = []
    for path in services.glob("*.py"):
        source = path.read_text()
        for fn in ("rpc/touch_child_activity", "rpc/add_child_time"):
            start = 0
            while (index := source.find(fn, start)) != -1:
                window = source[index:index + 400]
                if "user.token" in window.split("json=")[0]:
                    offenders.append(f"{path.name}: {fn}")
                start = index + 1
    assert not offenders, offenders
