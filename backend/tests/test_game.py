"""لعبة الكلمات."""

from __future__ import annotations

import json

import pytest

from app.ai.provider import ScriptedProvider
from app.core.errors import AuthorizationError, NotFoundError, UpstreamError
from app.core.ratelimit import TokenBucketLimiter
from app.prompts.game import GENDER_FIXES, fix_gender_agreement, question_prompt
from app.services.ai_service import AIService
from app.services.base import ServiceContext
from app.services.game_service import (
    MAX_QUESTION_COUNT,
    POINTS_PER_CORRECT,
    CuratedQuestionBank,
    GameService,
    WordBank,
)

pytestmark = pytest.mark.asyncio


# ---------------------------------------------------------------------------
# Word bank — real file
# ---------------------------------------------------------------------------


@pytest.fixture(scope="module")
def word_bank() -> WordBank:
    bank = WordBank()
    bank.load()
    return bank


def test_the_curated_bank_loads(word_bank):
    assert len(word_bank) == 100
    assert word_bank.is_ready


def test_the_byte_order_mark_does_not_break_the_first_column():
    """The CSV carries a BOM. Read without utf-8-sig it becomes part of the
    first column name, the lookup silently returns nothing, and the bank loads
    as empty."""
    bank = WordBank()
    bank.load()
    assert all(entry.word and entry.meaning for entry in bank.sample(20))


def test_lookup_tolerates_orthographic_variation(word_bank):
    """The stored word carries diacritics — الشَّفَق. A caller writing الشفق
    means the same word."""
    assert word_bank.find("الشفق") is not None


def test_sampling_never_exceeds_the_bank(word_bank):
    assert len(word_bank.sample(500)) == 100


# ---------------------------------------------------------------------------
# Prompts
# ---------------------------------------------------------------------------


def test_the_gender_lookup_fixes_known_openings():
    """A lookup rather than another API call — the original's comment records
    that these same few mistakes kept recurring."""
    assert fix_gender_agreement("ما هي الشعور الذي تشعر به؟").startswith("ما هو الشعور")
    for wrong, right in GENDER_FIXES.items():
        assert fix_gender_agreement(wrong) == right


def test_the_distractor_rules_survive_verbatim():
    """The worked تعاون example and the one-word constraint the original marks
    "مهم جدًا" are the parts a paraphrase loses."""
    prompt = question_prompt("نقيق", "صوت الضفدع")
    assert "تعاون" in prompt
    assert "مهم جدًا" in prompt
    assert "بدون مسافات" in prompt


# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------


class FakeScope:
    def __init__(self, *, owns=True, cached=None, answers=None, sessions=None):
        self.owns = owns
        self.cached = cached if cached is not None else []
        self.answers = answers if answers is not None else []
        self.sessions = sessions if sessions is not None else []
        self.inserted = []
        self.updated = []

    async def select(self, table, **kwargs):
        filters = kwargs.get("filters", {})
        if table == "children":
            return [{"id": "child-1", "level": "beginner"}] if self.owns else []
        if table == "word_game_questions":
            return list(self.cached)
        if table == "game_answers":
            rows = self.answers
            if "id" in filters:
                wanted = filters["id"].removeprefix("eq.")
                rows = [r for r in rows if r["id"] == wanted]
            return rows
        if table == "game_sessions":
            rows = self.sessions
            if "id" in filters:
                wanted = filters["id"].removeprefix("eq.")
                rows = [r for r in rows if r["id"] == wanted]
            return rows
        return []

    async def insert(self, table, payload):
        self.inserted.append((table, payload))
        if table == "game_sessions":
            # Recorded, not just acknowledged — complete() looks the session up
            # again, so a fake that forgets it cannot play a round through.
            created = {"id": "session-1", "child_id": payload.get("child_id")}
            if not any(r["id"] == "session-1" for r in self.sessions):
                self.sessions.append(created)
            return [{"id": "session-1"}]
        if table == "game_answers":
            created = [{"id": f"a-{i}", **row} for i, row in enumerate(payload)]
            self.answers.extend(created)
            return created
        return [{"id": "row-1"}]

    async def update(self, table, *, filters, payload):
        self.updated.append((table, filters, payload))
        if table == "game_answers":
            wanted = filters["id"].removeprefix("eq.")
            for row in self.answers:
                if row["id"] == wanted:
                    row.update(payload)
                    return [row]
        return [{}]


class FakeService(FakeScope):
    """The service-role scope. Tracks that the shared cache write used it."""


class FakeSupabase:
    def __init__(self, scope):
        self._scope = scope
        self.service_scope = FakeService()
        self.rpc_calls = []
        self.service_used = False

    def as_user(self, token):
        return self._scope

    def as_service(self):
        self.service_used = True
        return self.service_scope

    async def request(self, method, path, **kwargs):
        self.rpc_calls.append(path)
        return None


def build(responses=(), *, scope=None, bank=None, curated=None):
    from app.core.config import Settings
    from app.core.security import CurrentUser

    scope = scope or FakeScope()
    supabase = FakeSupabase(scope)
    context = ServiceContext(
        user=CurrentUser(id="p1", email=None, role="authenticated", token="t"),
        settings=Settings(),
        supabase=supabase,
        ai=AIService(
            ScriptedProvider(list(responses)), max_attempts=2, backoff_base=0.0,
            limiter=TokenBucketLimiter(rate_per_minute=6000, burst=1000),
        ),
    )
    if bank is None:
        bank = WordBank()
        bank.load()
    return GameService(context, bank, curated), scope, supabase


def one_word_bank(word="نقيق", meaning="صوت الضفدع") -> WordBank:
    """A bank containing exactly one word, so tests know which is sampled."""
    from app.services.game_service import WordEntry

    bank = WordBank()
    bank._entries = [WordEntry(word, meaning)]
    return bank


def cached_rows(count=10):
    return [
        {
            "id": f"c-{i}",
            "word": f"كلمة{i}",
            "meaning": f"معنى{i}",
            "question": f"ما معنى الشيء رقم {i}؟",
            "correct_answer": f"كلمة{i}",
            "wrong_answers": [f"خطأ{i}أ", f"خطأ{i}ب", f"خطأ{i}ج"],
        }
        for i in range(count)
    ]


# ---------------------------------------------------------------------------
# Starting a round
# ---------------------------------------------------------------------------


async def test_a_warm_cache_serves_a_round_without_a_model_call():
    """The whole point of the cache. The word bank is fixed, so a question
    generated for a word serves every child who meets it."""
    service, _, _ = build(scope=FakeScope(cached=cached_rows(20)))
    provider = service.context.ai._provider

    session = await service.start("child-1", 10)

    assert len(session.questions) == 10
    assert provider.calls == [], "a cached round must not call the model"


async def test_questions_never_carry_the_answer_key():
    service, _, _ = build(scope=FakeScope(cached=cached_rows(12)))
    session = await service.start("child-1", 5)

    for question in session.questions:
        assert len(question.options) == 4
        assert not hasattr(question, "correct_answer")


async def test_options_are_shuffled_not_answer_first():
    service, _, _ = build(scope=FakeScope(cached=cached_rows(30)))
    session = await service.start("child-1", 20)

    positions = {
        q.options.index(next(o for o in q.options if o.startswith("كلمة")))
        for q in session.questions
    }
    assert len(positions) > 1, "the answer sits in the same slot every time"


async def test_a_round_does_not_repeat_a_word():
    rows = cached_rows(4) + cached_rows(4)  # same words twice
    service, _, _ = build(scope=FakeScope(cached=rows))
    session = await service.start("child-1", 8)

    assert len(session.questions) == 4, "duplicate words should be collapsed"


async def test_the_question_count_is_capped():
    service, _, _ = build(scope=FakeScope(cached=cached_rows(40)))
    session = await service.start("child-1", 999)
    assert len(session.questions) <= MAX_QUESTION_COUNT


async def test_the_answer_key_is_stored_when_the_round_opens():
    """That is what lets grading compare against something the client never
    saw."""
    scope = FakeScope(cached=cached_rows(5))
    service, _, _ = build(scope=scope)
    await service.start("child-1", 3)

    tables = [table for table, _ in scope.inserted]
    assert "game_sessions" in tables
    assert "game_answers" in tables
    _, answers = next((t, p) for t, p in scope.inserted if t == "game_answers")
    assert all("correct_answer" in row for row in answers)


async def test_another_parents_child_is_refused():
    service, _, _ = build(scope=FakeScope(owns=False))
    with pytest.raises(AuthorizationError):
        await service.start("someone-else", 5)


# ---------------------------------------------------------------------------
# Generation when the cache is cold
# ---------------------------------------------------------------------------


def generated(question="ما هو الصوت الذي يصدره الضفدع؟", distractors=None):
    return json.dumps(
        {"question": question, "distractors": distractors or ["زئير", "مواء", "صهيل"]},
        ensure_ascii=False,
    )


async def test_a_cold_cache_generates_and_stores_shared_questions():
    """The shared bank has no client insert policy, so the write must use the
    service role — the first place that scope is genuinely needed."""
    scope = FakeScope(cached=[])
    service, _, supabase = build([generated()] * 3, scope=scope)

    session = await service.start("child-1", 3)

    assert session.questions
    assert supabase.service_used, "the shared cache write must use the service role"


async def test_a_question_leaking_its_answer_is_discarded():
    """The check the original spends a model call on, done locally.

    A question containing its own answer is unanswerable as a test of
    vocabulary — the child reads the word in the prompt and picks it.
    """
    scope = FakeScope(cached=[])
    service, _, _ = build(
        [generated(question="ما معنى كلمة نقيق؟")] * 4,
        scope=scope,
        bank=one_word_bank(),
    )

    with pytest.raises(UpstreamError):
        await service.start("child-1", 1)


async def test_a_multi_word_distractor_is_discarded():
    """The original marks the one-word rule "مهم جدًا": a phrase breaks the
    option layout and stops reading as a choice."""
    scope = FakeScope(cached=[])
    service, _, _ = build(
        [generated(distractors=["صوت المطر", "مواء", "صهيل"])] * 4,
        scope=scope,
        bank=one_word_bank(),
    )

    with pytest.raises(UpstreamError):
        await service.start("child-1", 1)


async def test_a_clean_generated_question_is_accepted():
    """The counterpart to the two rejection tests: verification must not reject
    everything."""
    scope = FakeScope(cached=[])
    service, _, supabase = build(
        [generated()] * 2, scope=scope, bank=one_word_bank()
    )

    session = await service.start("child-1", 1)

    assert len(session.questions) == 1
    assert "نقيق" not in session.questions[0].question
    assert "نقيق" in session.questions[0].options
    assert supabase.service_used


async def test_a_cold_cache_and_a_failing_model_still_fails_cleanly():
    service, _, _ = build(["not json"] * 6, scope=FakeScope(cached=[]))
    with pytest.raises(UpstreamError):
        await service.start("child-1", 5)


# ---------------------------------------------------------------------------
# Answering and scoring
# ---------------------------------------------------------------------------


ANSWER_ROWS = [
    {"id": "a-0", "session_id": "session-1", "word": "شجاع",
     "question": "س؟", "correct_answer": "شجاع", "is_correct": False},
    {"id": "a-1", "session_id": "session-1", "word": "كريم",
     "question": "س؟", "correct_answer": "كريم", "is_correct": False},
]


async def test_a_correct_answer_scores():
    scope = FakeScope(answers=[dict(r) for r in ANSWER_ROWS])
    service, _, _ = build(scope=scope)

    outcome = await service.answer("session-1", "a-0", "شجاع")
    assert outcome.is_correct
    assert outcome.points_awarded == POINTS_PER_CORRECT


async def test_a_wrong_answer_reveals_the_right_one():
    scope = FakeScope(answers=[dict(r) for r in ANSWER_ROWS])
    service, _, _ = build(scope=scope)

    outcome = await service.answer("session-1", "a-0", "خائف")
    assert not outcome.is_correct
    assert outcome.correct_answer == "شجاع"
    assert outcome.points_awarded == 0


async def test_orthographic_variation_is_not_marked_wrong():
    """A child should not lose a point over a hamza the option list itself
    rendered differently."""
    scope = FakeScope(answers=[
        {"id": "a-0", "session_id": "session-1", "word": "إبداع",
         "question": "س؟", "correct_answer": "إبداع", "is_correct": False},
    ])
    service, _, _ = build(scope=scope)

    assert (await service.answer("session-1", "a-0", "ابداع")).is_correct


async def test_answering_an_unknown_question_is_a_not_found():
    service, _, _ = build(scope=FakeScope(answers=[]))
    with pytest.raises(NotFoundError):
        await service.answer("session-1", "nope", "x")


async def test_the_summary_is_derived_from_stored_answers():
    """Never from a total the client reports."""
    scope = FakeScope(
        answers=[
            {"id": "a-0", "session_id": "session-1", "correct_answer": "أ", "is_correct": True},
            {"id": "a-1", "session_id": "session-1", "correct_answer": "ب", "is_correct": False},
            {"id": "a-2", "session_id": "session-1", "correct_answer": "ج", "is_correct": True},
        ],
        sessions=[{"id": "session-1", "child_id": "child-1"}],
    )
    service, _, supabase = build(scope=scope)

    summary = await service.complete("session-1")

    assert summary.questions_total == 3
    assert summary.questions_correct == 2
    assert summary.score == 2 * POINTS_PER_CORRECT
    assert summary.accuracy == 67
    assert any("touch_child_activity" in c for c in supabase.rpc_calls)


async def test_a_low_score_is_never_framed_as_failure():
    scope = FakeScope(
        answers=[{"id": "a-0", "session_id": "session-1",
                  "correct_answer": "أ", "is_correct": False}],
        sessions=[{"id": "session-1", "child_id": "child-1"}],
    )
    service, _, _ = build(scope=scope)

    summary = await service.complete("session-1")
    assert "فشل" not in summary.feedback
    assert "🌱" in summary.feedback


async def test_completing_an_unknown_round_is_a_not_found():
    service, _, _ = build(scope=FakeScope(answers=[]))
    with pytest.raises(NotFoundError):
        await service.complete("nope")


# ---------------------------------------------------------------------------
# Curated questions — datasets/questions.json is the source of truth
# ---------------------------------------------------------------------------


@pytest.fixture(scope="module")
def curated() -> CuratedQuestionBank:
    bank = CuratedQuestionBank()
    bank.load()
    return bank


def test_the_curated_question_file_loads(curated):
    assert curated.is_ready
    assert len(curated) == 100


def test_curated_records_are_served_exactly_as_written(curated):
    """No rephrasing, no regenerated distractors, no re-scoring.

    The four options a child sees must be the four the team wrote, and the
    answer must be one of them.
    """
    from app.services.game_service import _curated_questions_path

    source = {
        record["word"]: record
        for record in json.loads(_curated_questions_path().read_text(encoding="utf-8"))
    }

    for row in curated.sample(len(curated)):
        original = source[row["word"]]
        assert row["question"] == original["question"]
        assert row["correct_answer"] == original["answer"]
        assert set([row["correct_answer"], *row["wrong_answers"]]) == set(
            original["options"]
        )
        assert len(row["wrong_answers"]) == 3


async def test_a_round_prefers_curated_questions_over_generation(curated):
    """The cache is warm and the model is available; neither should be used
    while the team's own questions can fill the round."""
    service, _, _ = build(scope=FakeScope(cached=cached_rows(20)), curated=curated)
    provider = service.context.ai._provider

    session = await service.start("child-1", 10)

    curated_questions = {row["question"] for row in curated.sample(len(curated))}
    assert len(session.questions) == 10
    assert provider.calls == [], "curated questions must not call the model"
    for question in session.questions:
        assert question.question in curated_questions


async def test_a_curated_round_still_hides_the_answer_key(curated):
    service, _, _ = build(curated=curated)
    session = await service.start("child-1", 6)

    for question in session.questions:
        assert len(question.options) == 4
        assert not hasattr(question, "correct_answer")


async def test_a_curated_round_does_not_repeat_a_word(curated):
    service, _, _ = build(curated=curated)
    session = await service.start("child-1", MAX_QUESTION_COUNT)

    texts = [question.question for question in session.questions]
    assert len(texts) == len(set(texts))


async def test_question_ids_are_matched_by_position_not_insert_order(curated):
    """A reordered insert must not staple the wrong answer key to a question.

    The returned representation of a bulk insert is not promised to come back
    in the order it was sent. Matching on `position` is what keeps grading
    honest if it ever does not.
    """

    class ReversingScope(FakeScope):
        async def insert(self, table, payload):
            created = await super().insert(table, payload)
            if table == "game_answers" and isinstance(created, list):
                return list(reversed(created))
            return created

    service, scope, _ = build(scope=ReversingScope(), curated=curated)
    session = await service.start("child-1", 5)

    # Every presented question must carry the id of the stored row that holds
    # its own answer key.
    stored = {row["id"]: row for row in scope.answers}
    for question in session.questions:
        assert question.id in stored
        assert stored[question.id]["question"] == question.question


async def test_the_round_reports_points_and_accuracy_separately():
    """Points and accuracy are different quantities.

    Ten points per correct answer, and a percentage of the round. They happen
    to coincide at a ten-question round and diverge at every other length, so
    the response carries both rather than letting the client infer one from
    the other.
    """
    from app.api.game import GameAnswerResponse, GameSummary as GameSummaryResponse

    assert "points_awarded" in GameAnswerResponse.model_fields
    assert set(GameSummaryResponse.model_fields) == {
        "session_id",
        "questions_total",
        "questions_correct",
        "score",
        "accuracy",
        "feedback",
        "achievements_unlocked",
    }


async def test_a_full_round_plays_through_on_the_curated_questions(curated):
    """start → answer all ten → complete, on datasets/questions.json.

    Not stubs: the questions are the team's own file, the keys are the ones
    the server recorded when the round opened, and the totals come back from
    those recorded rows.
    """
    service, scope, _ = build(curated=curated)

    session = await service.start("child-1", 10)
    assert len(session.questions) == 10

    keys = {row["id"]: row["correct_answer"] for row in scope.answers}

    for question in session.questions:
        # The key is never in what the client received; it is looked up by the
        # id the server issued.
        assert question.id in keys
        outcome = await service.answer(
            session.session_id, question.id, keys[question.id]
        )
        assert outcome.is_correct

    summary = await service.complete(session.session_id)

    assert summary.questions_total == 10
    assert summary.questions_correct == 10
    assert summary.accuracy == 100
    assert summary.score == 10 * POINTS_PER_CORRECT


async def test_a_wrong_answer_scores_the_round_down(curated):
    """One deliberate miss, to prove the totals track what was recorded."""
    service, scope, _ = build(curated=curated)

    session = await service.start("child-1", 10)
    keys = {row["id"]: row["correct_answer"] for row in scope.answers}

    for index, question in enumerate(session.questions):
        chosen = (
            "إجابة خاطئة بوضوح" if index == 0 else keys[question.id]
        )
        outcome = await service.answer(session.session_id, question.id, chosen)
        assert outcome.is_correct is (index != 0)

    summary = await service.complete(session.session_id)

    assert summary.questions_correct == 9
    assert summary.accuracy == 90
    assert summary.score == 9 * POINTS_PER_CORRECT
