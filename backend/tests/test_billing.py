"""Entitlements, credits and free quotas, through the HTTP routes.

The feature services are stubbed so each test is about the gate and the meter:
the order of the checks, what each refusal looks like, idempotent replays,
capture on success and release on failure, the free quotas, and the local
subscription rule. The database functions behind them are tested for real by
scripts/verify-sql.sh; `tests/billing_fakes.py` answers the same calls.
"""

from __future__ import annotations

import uuid

import pytest
from fastapi.testclient import TestClient

from app.core.errors import AIUnavailableError, UpstreamError
from app.main import create_app
from app.services.reading_service import Question, ReadingService
from app.services.story_service import Story, StoryService
from app.services.writing_service import WritingCorrection, WritingService
from app.models.common import LearningLevel
from tests.billing_fakes import BillingSupabase, FakeBilling

C1, C2, C3 = "c1", "c2", "c3"


# ---------------------------------------------------------------------------
# Harness
# ---------------------------------------------------------------------------


class Harness:
    def __init__(self, settings, auth_headers, billing: FakeBilling, *, app_env="cloud"):
        self.billing = billing
        self.app = create_app(settings.model_copy(update={"app_env": app_env}))
        self.app.state.supabase = BillingSupabase(billing)
        self.app.state.ai = None
        self.app.state.retriever = None
        self.app.state.word_bank = None
        self.client = TestClient(self.app)
        self.headers = auth_headers

    def post(self, path, body, *, key: str | None = "new"):
        headers = dict(self.headers)
        if key == "new":
            key = str(uuid.uuid4())
        if key is not None:
            headers["Idempotency-Key"] = key
        return self.client.post(f"/api/v1{path}", json=body, headers=headers)

    def get(self, path, **params):
        return self.client.get(f"/api/v1{path}", params=params, headers=self.headers)

    def called(self, function: str) -> list[dict]:
        return [payload for name, payload in self.billing.calls if name == function]


@pytest.fixture
def family():
    """A parent with three children, oldest first."""
    billing = FakeBilling(parent_id=None)
    billing.add_child(C1, minutes_ago=30).add_child(C2, minutes_ago=20).add_child(C3, minutes_ago=10)
    return billing


@pytest.fixture
def stub_story(monkeypatch):
    """StoryService.create returns a story, or raises what the test sets."""
    state = {"calls": 0, "error": None}

    async def create(self, child_id, *, topic, character, level=None):
        state["calls"] += 1
        if state["error"]:
            raise state["error"]
        return Story(id=f"story-{state['calls']}", title="العنوان", content="قصة", topic=topic,
                     character=character, level=LearningLevel.BEGINNER)

    async def stored(self, child_id, story_id):
        return Story(id=story_id, title="محفوظة", content="قصة محفوظة", topic="الصدق",
                     character="أسد", level=LearningLevel.BEGINNER)

    monkeypatch.setattr(StoryService, "create", create)
    monkeypatch.setattr(StoryService, "stored", stored)
    return state


@pytest.fixture
def stub_writing(monkeypatch):
    state = {"calls": 0, "error": None}

    async def check(self, child_id, text):
        state["calls"] += 1
        if state["error"]:
            raise state["error"]
        return WritingCorrection(original_text=text, corrected_text=text, errors=[], score=100,
                                 feedback="ممتاز", attempt_id=f"attempt-{state['calls']}")

    monkeypatch.setattr(WritingService, "check", check)
    return state


STORY = {"child_id": C1, "topic": "الصدق", "character": "أسد"}
WRITING = {"child_id": C1, "text": "ذهبت إلى المدرسة"}


# ---------------------------------------------------------------------------
# The local-subscription rule (required)
# ---------------------------------------------------------------------------


def test_a_local_row_counts_for_nothing_when_app_env_is_cloud(
    settings, auth_headers, primed_jwks, family, stub_story, stub_writing
):
    """APP_ENV=cloud, only subscription row environment=local — even with the
    database flag on. The family is on the free plan: premium endpoints are
    locked, no credits are granted or spendable, one child is active."""
    family.accept_local_flag = True
    family.subscribe("plus", environment="local")
    h = Harness(settings, auth_headers, family, app_env="cloud")

    response = h.post("/stories", STORY)
    assert response.status_code == 403 and response.json()["code"] == "feature_locked"
    response = h.post("/writing/check", WRITING)
    assert response.json()["code"] == "feature_locked"
    assert stub_story["calls"] == 0 and stub_writing["calls"] == 0

    credits = h.get("/credits").json()
    assert credits == {**credits, "balance": 0, "usable": False, "plan": "free"}
    assert family.ledger == [], "no credits granted for a local row"
    assert h.called("reserve_credits") == []

    state = h.get("/subscription").json()
    assert state["plan"] == "free" and state["max_active_children"] == 1
    assert [c["active"] for c in state["children"]] == [True, False, False]

    # The backend passed its half of the rule on every call.
    assert all(p.get("backend_accepts_local") is False
               for _, p in family.calls if "backend_accepts_local" in p)


def test_the_same_local_row_is_plus_when_app_env_is_local(
    settings, auth_headers, primed_jwks, family, stub_story
):
    family.accept_local_flag = True
    family.subscribe("plus", environment="local")
    h = Harness(settings, auth_headers, family, app_env="local")

    state = h.get("/subscription").json()
    assert state["plan"] == "plus" and state["max_active_children"] == 2
    assert [c["active"] for c in state["children"]] == [True, True, False]

    assert h.get("/credits").json()["balance"] == 400
    assert h.post("/stories", STORY).status_code == 200
    assert h.get("/credits").json()["balance"] == 390


def test_app_env_local_alone_is_not_enough(settings, auth_headers, primed_jwks, family):
    """The database's half: with accept_local_subscriptions off (the cloud
    value), APP_ENV=local does not make a local row count."""
    family.accept_local_flag = False
    family.subscribe("plus", environment="local")
    h = Harness(settings, auth_headers, family, app_env="local")
    assert h.get("/subscription").json()["plan"] == "free"


# ---------------------------------------------------------------------------
# Limits come from configuration
# ---------------------------------------------------------------------------


@pytest.mark.parametrize("plan,limit", [(None, 1), ("plus", 2), ("family", 4)])
def test_active_children_limit_per_plan(settings, auth_headers, primed_jwks, plan, limit):
    billing = FakeBilling(parent_id=None)
    for i in range(5):
        billing.add_child(f"k{i}", minutes_ago=50 - i)
    if plan:
        billing.subscribe(plan)
    state = Harness(settings, auth_headers, billing).get("/subscription").json()
    assert state["max_active_children"] == limit
    assert state["active_count"] == limit
    assert state["choice_needed"] is True


def test_editing_the_limit_in_configuration_changes_it(settings, auth_headers, primed_jwks, family):
    family.limit("free", 3)
    state = Harness(settings, auth_headers, family).get("/subscription").json()
    assert state["max_active_children"] == 3
    assert state["active_count"] == 3 and state["choice_needed"] is False


def test_plans_screen_reads_configuration(settings, auth_headers, primed_jwks, family):
    family.limit("family", 5)
    body = Harness(settings, auth_headers, family).get("/plans").json()
    by_plan = {p["plan"]: p for p in body["plans"]}
    assert [p["plan"] for p in body["plans"]] == ["free", "plus", "family"]
    assert by_plan["family"]["max_active_children"] == 5
    assert by_plan["plus"]["monthly_credits"] == 400 and by_plan["plus"]["trial_credits"] == 80
    assert {p["product_id"] for p in by_plan["plus"]["products"]} == {
        "com.anees.plus.monthly", "com.anees.plus.annual"}
    assert "story_creation" not in by_plan["free"]["features"]
    assert "price" not in str(body).lower()
    costs = {c["operation"]: c["cost"] for c in body["credit_costs"]}
    assert costs["story_generation"] == 10 and costs["handwriting_evaluation"] == 3


def test_quota_wording_is_a_rolling_window(settings, auth_headers, primed_jwks, family):
    plans = Harness(settings, auth_headers, family).get("/plans").json()["plans"]
    quotas = {q["operation"]: q["description"] for q in plans[0]["quotas"]}
    assert quotas["reading_passage"] == "3 فقرات في آخر 7 أيام"
    assert quotas["word_game_round"] == "3 جولات لكل طفل في آخر 24 ساعة"
    for text in quotas.values():
        assert "أسبوع" not in text and "يوميًا" not in text and "اليوم" not in text


# ---------------------------------------------------------------------------
# The order of the checks
# ---------------------------------------------------------------------------


def test_another_familys_child_is_refused_before_anything_else(
    settings, auth_headers, primed_jwks, family, stub_story
):
    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    response = h.post("/stories", {**STORY, "child_id": "someone-else"})
    assert response.status_code == 403 and response.json()["code"] == "forbidden"
    assert h.called("reserve_credits") == [] and stub_story["calls"] == 0


def test_a_paused_child_is_refused_before_the_plan_is_considered(
    settings, auth_headers, primed_jwks, family, stub_story
):
    """C3 is over the free plan's limit; story creation is also locked. The
    child hears about the pause, not about a plan."""
    h = Harness(settings, auth_headers, family)
    response = h.post("/stories", {**STORY, "child_id": C3})
    assert response.status_code == 403
    assert response.json()["code"] == "child_paused"
    assert response.json()["message"] == "اطلب من وليّ أمرك تفعيل حسابك"


def test_a_paused_child_cannot_play_or_record_time(settings, auth_headers, primed_jwks, family):
    h = Harness(settings, auth_headers, family)
    assert h.post("/game/start", {"child_id": C3}).json()["code"] == "child_paused"
    assert h.post("/progress/time", {"child_id": C3, "activity": "game", "seconds": 60}).json()["code"] == "child_paused"


def test_a_locked_feature_names_the_plan_from_configuration(
    settings, auth_headers, primed_jwks, family, stub_story
):
    h = Harness(settings, auth_headers, family)
    body = h.post("/stories", STORY).json()
    assert body["code"] == "feature_locked"
    assert body["message"] == "هذا النشاط متاح في أنيس بلس. اطلب من وليّ أمرك."
    assert body["details"] == {"feature": "story_creation", "required_plan": "plus"}


def test_child_facing_messages_never_mention_credits_or_prices():
    from app.core.errors import (
        ChildPausedError, FeatureLockedError, FreeQuotaReachedError, InsufficientCreditsError,
    )
    for error in (ChildPausedError(), FeatureLockedError(), InsufficientCreditsError(), FreeQuotaReachedError()):
        for word in ("رصيد", "نقاط", "سعر", "ريال", "اشتر", "credit"):
            assert word not in error.message, (error.code, word)


# ---------------------------------------------------------------------------
# Credits
# ---------------------------------------------------------------------------


def test_success_captures_once_with_the_result(settings, auth_headers, primed_jwks, family, stub_story):
    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    response = h.post("/stories", STORY)
    assert response.status_code == 200
    assert family.balance == 390
    (capture,) = [e for e in family.ledger if e["kind"] == "capture"]
    assert capture["result_ref"] == "story:story-1"


def test_failure_releases_the_reservation(settings, auth_headers, primed_jwks, family, stub_story):
    family.subscribe("plus")
    stub_story["error"] = AIUnavailableError()
    h = Harness(settings, auth_headers, family)
    response = h.post("/stories", STORY)
    assert response.status_code == 503
    assert family.balance == 400, "a failed story costs nothing"
    assert [e["kind"] for e in family.ledger] == ["grant", "reserve", "release"]


def test_insufficient_credits_refuses_before_any_work(settings, auth_headers, primed_jwks, family, stub_writing):
    family.subscribe("plus")
    family.granted, family.balance = True, 1
    h = Harness(settings, auth_headers, family)
    response = h.post("/writing/check", WRITING)
    assert response.status_code == 402
    body = response.json()
    assert body["code"] == "insufficient_credits"
    assert body["details"] == {"operation": "writing_correction", "cost": 2, "balance": 1}
    assert stub_writing["calls"] == 0


def test_the_cost_is_never_taken_from_the_client(settings, auth_headers, primed_jwks, family, stub_story):
    """A client that sends a cost is refused outright, and charged nothing."""
    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    response = h.post("/stories", {**STORY, "cost": 0, "credits": 0})
    assert response.status_code == 422
    assert stub_story["calls"] == 0 and h.called("reserve_credits") == []
    assert h.post("/stories", STORY).status_code == 200
    assert family.balance == 390, "the configured cost, 10"


# ---------------------------------------------------------------------------
# Idempotency
# ---------------------------------------------------------------------------


def test_metered_requests_need_an_idempotency_key(settings, auth_headers, primed_jwks, family, stub_story):
    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    for key in (None, "", "not-a-uuid"):
        response = h.post("/stories", STORY, key=key)
        assert response.status_code == 422
        assert response.json()["code"] == "idempotency_key_required"
    assert stub_story["calls"] == 0 and family.balance == 0


def test_a_replayed_key_returns_the_stored_result_and_is_not_charged(
    settings, auth_headers, primed_jwks, family, stub_story
):
    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    key = str(uuid.uuid4())

    first = h.post("/stories", STORY, key=key).json()
    second = h.post("/stories", STORY, key=key).json()

    assert stub_story["calls"] == 1, "the model ran once"
    assert family.balance == 390, "charged once"
    assert second["id"] == first["id"] == "story-1"


def test_a_retry_after_a_lost_response_gets_the_same_result_and_one_charge(
    settings, auth_headers, primed_jwks, family, stub_writing, monkeypatch
):
    """The app's view: it sent a writing check, the answer never arrived, and
    it retries with the same Idempotency-Key (ActionKey on iOS). The server
    did the work the first time; the retry must get that correction back —
    not run the model again, not charge again."""
    family.subscribe("plus")
    stored: dict[str, WritingCorrection] = {}

    original_check = WritingService.check

    async def check(self, child_id, text):
        result = await original_check(self, child_id, text)
        stored[result.attempt_id] = result
        return result

    async def replay(self, child_id, attempt_id):
        return stored[attempt_id]

    monkeypatch.setattr(WritingService, "check", check)
    monkeypatch.setattr(WritingService, "replay", replay)
    h = Harness(settings, auth_headers, family)
    key = str(uuid.uuid4())

    first = h.post("/writing/check", WRITING, key=key)      # answered — but "lost"
    retry = h.post("/writing/check", WRITING, key=key)

    assert first.status_code == retry.status_code == 200
    assert retry.json() == first.json(), "the stored correction, not a new one"
    assert stub_writing["calls"] == 1, "the model ran once"
    assert family.balance == 400 - 2, "charged once"
    assert len(h.called("reserve_credits")) == 2 and len([e for e in family.ledger if e["kind"] == "reserve"]) == 1


def test_a_retry_while_the_first_attempt_runs_is_told_to_wait(
    settings, auth_headers, primed_jwks, family, stub_writing
):
    """The answer is slow rather than lost: the retry arrives while the first
    request is still running. It is refused with request_in_progress (the app
    keeps the key and tries again), and nothing is charged twice."""
    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    key = str(uuid.uuid4())
    family.rpc("reserve_credits", {"target_parent": None, "target_child": C1,
                                   "operation_name": "writing_correction", "request_key": key})

    response = h.post("/writing/check", WRITING, key=key)

    assert response.status_code == 409 and response.json()["code"] == "request_in_progress"
    assert stub_writing["calls"] == 0
    assert family.balance == 400 - 2


def test_a_key_whose_action_failed_cannot_be_reused(settings, auth_headers, primed_jwks, family, stub_story):
    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    key = str(uuid.uuid4())
    stub_story["error"] = UpstreamError()
    h.post("/stories", STORY, key=key)
    stub_story["error"] = None
    response = h.post("/stories", STORY, key=key)
    assert response.status_code == 409 and response.json()["code"] == "idempotency_key_reused"


def test_a_replay_while_running_is_refused(settings, auth_headers, primed_jwks, family, stub_story):
    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    key = str(uuid.uuid4())
    family.rpc("reserve_credits", {"target_parent": None, "target_child": C1,
                                   "operation_name": "story_generation", "request_key": key})
    response = h.post("/stories", STORY, key=key)
    assert response.status_code == 409 and response.json()["code"] == "request_in_progress"
    assert stub_story["calls"] == 0


# ---------------------------------------------------------------------------
# Free quotas
# ---------------------------------------------------------------------------


@pytest.fixture
def stub_passage(monkeypatch):
    from app.services.reading_service import Passage
    state = {"calls": 0, "error": None}

    async def generate(self, child_id, *, topic=None, level=None):
        state["calls"] += 1
        if state["error"]:
            raise state["error"]
        return Passage(story_id=f"p-{state['calls']}", title="", content="فقرة", level=LearningLevel.BEGINNER)

    monkeypatch.setattr(ReadingService, "generate", generate)
    return state


def test_free_plan_gets_three_passages_in_a_rolling_week(
    settings, auth_headers, primed_jwks, family, stub_passage
):
    h = Harness(settings, auth_headers, family)
    for _ in range(3):
        assert h.post("/reading/generate", {"child_id": C1}).status_code == 200

    response = h.post("/reading/generate", {"child_id": C1})
    assert response.status_code == 403
    body = response.json()
    assert body["code"] == "free_quota_reached"
    assert body["message"].startswith("استُخدمت 3 فقرات في آخر 7 أيام.")
    assert "أسبوع" not in body["message"]
    assert body["details"]["window_days"] == 7 and body["details"]["resets_at"]
    assert h.called("reserve_credits") == [], "the free plan never touches credits"


def test_a_failed_passage_gives_the_quota_back(settings, auth_headers, primed_jwks, family, stub_passage):
    h = Harness(settings, auth_headers, family)
    stub_passage["error"] = AIUnavailableError()
    for _ in range(3):
        h.post("/reading/generate", {"child_id": C1})
    stub_passage["error"] = None
    assert h.post("/reading/generate", {"child_id": C1}).status_code == 200


def test_plus_pays_credits_for_passages_instead(settings, auth_headers, primed_jwks, family, stub_passage):
    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    for _ in range(4):
        assert h.post("/reading/generate", {"child_id": C1}).status_code == 200
    assert family.balance == 400 - 4 * 5
    assert family.quota_uses == []


def test_word_game_rounds_are_counted_per_child(settings, auth_headers, primed_jwks, monkeypatch):
    from app.services.game_service import GameService, GameSession

    async def start(self, child_id, question_count=10):
        return GameSession(session_id=str(uuid.uuid4()), questions=[])

    monkeypatch.setattr(GameService, "start", start)
    billing = FakeBilling(parent_id=None).add_child(C1, minutes_ago=30).add_child(C2, minutes_ago=20)
    billing.limit("free", 2)
    h = Harness(settings, auth_headers, billing)
    h.app.state.word_bank = None

    for _ in range(3):
        assert h.post("/game/start", {"child_id": C1}).status_code == 200
    body = h.post("/game/start", {"child_id": C1}).json()
    assert body["code"] == "free_quota_reached"
    assert "آخر 24 ساعة" in body["message"]
    assert h.post("/game/start", {"child_id": C2}).status_code == 200


# ---------------------------------------------------------------------------
# Comprehension questions: charged on first generation only
# ---------------------------------------------------------------------------


def test_questions_are_charged_once_then_free(settings, auth_headers, primed_jwks, family, monkeypatch):
    family.subscribe("plus")
    saved: list[Question] = []

    async def stored_questions(self, child_id, story_id):
        return list(saved)

    async def questions(self, child_id, story_id):
        saved.extend(Question(id=f"q{i}", question="س", options=["أ", "ب"]) for i in range(3))
        return list(saved)

    monkeypatch.setattr(ReadingService, "stored_questions", stored_questions)
    monkeypatch.setattr(ReadingService, "questions", questions)
    h = Harness(settings, auth_headers, family)

    assert h.post("/reading/questions", {"child_id": C1, "story_id": "s1"}).status_code == 200
    assert family.balance == 398
    # Re-reading: no key needed, nothing charged.
    response = h.post("/reading/questions", {"child_id": C1, "story_id": "s1"}, key=None)
    assert response.status_code == 200 and len(response.json()["questions"]) == 3
    assert family.balance == 398


# ---------------------------------------------------------------------------
# The dashboard summary: Plus and Family, never charged
# ---------------------------------------------------------------------------


def test_the_summary_is_locked_on_free_and_free_on_plus(settings, auth_headers, primed_jwks, family, monkeypatch):
    from app.services.insight_service import InsightService, Insights, InsightStatus

    async def insights(self, child_id, *, now=None):
        return Insights(status=InsightStatus.NOT_ENOUGH, strengths=[], practice=[],
                        parent_summary=None, parent_tips=[], generated_at=None,
                        graded_attempts=0, attempts_needed=3)

    monkeypatch.setattr(InsightService, "insights", insights)
    h = Harness(settings, auth_headers, family)
    assert h.get("/progress/insights", child_id=C1).json()["code"] == "feature_locked"

    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    assert h.get("/progress/insights", child_id=C3).status_code == 200, "a paused child's dashboard stays readable"
    assert h.called("reserve_credits") == [] and family.balance == 0


# ---------------------------------------------------------------------------
# Usage logs
# ---------------------------------------------------------------------------


def test_every_metered_operation_is_logged(settings, auth_headers, primed_jwks, family, stub_story):
    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    h.post("/stories", STORY)
    stub_story["error"] = AIUnavailableError()
    h.post("/stories", STORY)
    outcomes = [(log["operation"], log["outcome"]) for log in family.usage_logs]
    assert outcomes == [("story_generation", "success"), ("story_generation", "failed")]
    assert all(log["child_id"] == C1 for log in family.usage_logs)


# ---------------------------------------------------------------------------
# Credits screens and choosing active children
# ---------------------------------------------------------------------------


def test_history_is_in_the_parents_words(settings, auth_headers, primed_jwks, family, stub_story):
    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    h.post("/stories", STORY)
    stub_story["error"] = AIUnavailableError()
    h.post("/stories", STORY)

    items = h.get("/credits/history").json()["items"]
    assert [(i["title"], i["amount"]) for i in items] == [("تأليف قصة", -10), ("رصيد الشهر", 400)]
    assert items[0]["child_name"] == "طفل c1"


def test_choosing_active_children(settings, auth_headers, primed_jwks):
    a, b, c = (str(uuid.uuid4()) for _ in range(3))
    billing = FakeBilling(parent_id=None).subscribe("plus")
    billing.add_child(a, minutes_ago=30).add_child(b, minutes_ago=20).add_child(c, minutes_ago=10)
    h = Harness(settings, auth_headers, billing)

    state = h.post("/children/active", {"child_ids": [a, c]}, key=None)
    assert state.status_code == 200, state.text
    assert [ch["active"] for ch in state.json()["children"]] == [True, False, True]
    assert state.json()["can_switch_active"] is False
    assert state.json()["active_switch_days"] == 30, "the rule's length comes from configuration"

    again = h.post("/children/active", {"child_ids": [a, b]}, key=None).json()
    assert again["code"] == "active_switch_too_soon" and again["details"]["next_allowed_at"]

    too_many = h.post("/children/active", {"child_ids": [a, b, c]}, key=None).json()
    assert too_many["code"] == "child_limit_reached"


def test_choosing_someone_elses_child_is_refused(settings, auth_headers, primed_jwks, family):
    family.subscribe("plus")
    h = Harness(settings, auth_headers, family)
    response = h.post("/children/active", {"child_ids": [str(uuid.uuid4())]}, key=None)
    assert response.status_code == 403
