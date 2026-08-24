"""رفيق القراءة.

The retrieval tests run against the real corpus — BM25 over ~1,000 documents is
fast and needs no downloads. The service tests use a scripted model.
"""

from __future__ import annotations

import json

import pytest

from app.ai.provider import ScriptedProvider
from app.core.errors import NotFoundError, UpstreamError, ValidationError
from app.core.ratelimit import TokenBucketLimiter
from app.ml.retrieval import (
    SearchMode,
    StoryRetriever,
    strip_stop_words,
    tokenize_for_bm25,
)
from app.models.common import LearningLevel
from app.prompts.reading import LEVEL_GUIDANCE, TOPIC_QUERIES, story_prompt
from app.services.ai_service import AIService
from app.services.base import ServiceContext
from app.services.reading_service import ReadingService

pytestmark = pytest.mark.asyncio


# ---------------------------------------------------------------------------
# Retrieval — real corpus
# ---------------------------------------------------------------------------


@pytest.fixture(scope="module")
def retriever() -> StoryRetriever:
    instance = StoryRetriever(mode=SearchMode.BM25)
    instance.load()
    return instance


def test_the_corpus_loads(retriever):
    assert retriever.is_ready
    assert retriever.story_count > 900


def test_retrieval_returns_stories_for_every_topic(retriever):
    for topic, query in TOPIC_QUERIES.items():
        hits = retriever.search(query, limit=3)
        assert hits, f"no results for {topic}"
        assert all(hit.text.strip() for hit in hits)


def test_different_topics_retrieve_different_stories(retriever):
    """If every topic returned the same documents, BM25 would be contributing
    nothing and the grounding would be decorative."""
    honesty = {h.text for h in retriever.search(TOPIC_QUERIES["الصدق"], limit=5)}
    cleanliness = {h.text for h in retriever.search(TOPIC_QUERIES["النظافة"], limit=5)}
    assert honesty != cleanliness


def test_context_is_capped(retriever):
    """The corpus median is ~1,500 characters. Five unbounded stories would be
    7,500 characters of context for a ten-sentence output."""
    context = retriever.build_context(retriever.search(TOPIC_QUERIES["الصدق"], limit=5))
    assert 0 < len(context) <= 6000


def test_tokenisation_folds_orthographic_variants():
    assert tokenize_for_bm25("إلى المدرسة") == tokenize_for_bm25("الى المدرسه")


def test_stop_words_are_dropped():
    assert strip_stop_words(["قصة", "عن", "في", "الصدق"]) == ["قصة", "الصدق"]


def test_an_all_stop_word_query_returns_nothing_rather_than_everything(retriever):
    assert retriever.search("في عن من على") == []


# ---------------------------------------------------------------------------
# Prompts
# ---------------------------------------------------------------------------


def test_each_level_changes_the_length_guidance():
    prompts = {
        level: story_prompt(
            topic="الصدق", query=TOPIC_QUERIES["الصدق"],
            character="أرنب", context="", level=level,
        )
        for level in LEVEL_GUIDANCE
    }
    assert "6 جمل" in prompts["beginner"]
    assert "10 جمل" in prompts["intermediate"]
    assert "14" in prompts["advanced"]


def test_the_originals_specific_instructions_survive():
    """These are the details a paraphrase loses: the warning about names a child
    could read as an animal, and the grammatical-agreement reminder."""
    prompt = story_prompt(
        topic="الصدق", query="x", character="أرنب", context="", level="intermediate"
    )
    assert "فهد" in prompt
    assert "مؤنث أو مذكر" in prompt


# ---------------------------------------------------------------------------
# Service
# ---------------------------------------------------------------------------


class FakeScope:
    def __init__(self, *, owns=True, stories=None, questions=None):
        self.owns = owns
        self.stories = stories if stories is not None else []
        self.questions = questions if questions is not None else []
        self.inserted = []

    async def select(self, table, **kwargs):
        if table == "children":
            return [{"id": "child-1", "level": "beginner"}] if self.owns else []
        if table == "stories":
            return self.stories
        if table == "story_questions":
            return self.questions
        return []

    async def insert(self, table, payload):
        self.inserted.append((table, payload))
        if table == "stories":
            return [{"id": "story-1"}]
        if table == "story_questions":
            return [
                {
                    "id": f"q-{i}",
                    "question": row["question"],
                    "correct_answer": row["correct_answer"],
                    "wrong_answers": row["wrong_answers"],
                    "position": row["position"],
                }
                for i, row in enumerate(payload)
            ]
        return [{"id": "row-1"}]


class FakeSupabase:
    def __init__(self, scope):
        self._scope = scope
        self.rpc_calls = []

    def as_user(self, token):
        return self._scope

    async def request(self, method, path, **kwargs):
        self.rpc_calls.append(path)
        return None


def build(responses, *, scope=None, retriever=None):
    from app.core.config import Settings
    from app.core.security import CurrentUser

    scope = scope or FakeScope()
    supabase = FakeSupabase(scope)
    context = ServiceContext(
        user=CurrentUser(id="p1", email=None, role="authenticated", token="t"),
        settings=Settings(),
        supabase=supabase,
        ai=AIService(
            ScriptedProvider(responses), max_attempts=2, backoff_base=0.0,
            limiter=TokenBucketLimiter(rate_per_minute=6000, burst=1000),
        ),
    )
    return ReadingService(context, retriever or StubRetriever()), scope, supabase


class StubRetriever:
    is_ready = True
    story_count = 3

    def is_common_word(self, word):
        return False

    def search(self, query, limit=5):
        from app.ml.retrieval import RetrievedStory
        return [RetrievedStory(text="قصة مرجعية عن الصدق", score=1.0)]

    def build_context(self, stories, max_chars=6000):
        return "\n".join(s.text for s in stories)


STORY = json.dumps(
    {"title": "الأرنب الصادق", "content": "كان الأرنب صغيرًا ويحب الصدق دائمًا في الغابة."},
    ensure_ascii=False,
)
GLOSSARY = json.dumps(
    {"words": [{"word": "الصدق", "meaning": "قول الحقيقة"}]}, ensure_ascii=False
)


async def test_a_passage_is_generated_and_saved():
    service, scope, _ = build([STORY, GLOSSARY])
    passage = await service.generate("child-1", topic="الصدق")

    assert passage.title == "الأرنب الصادق"
    assert "الأرنب" in passage.content
    assert [t for t, _ in scope.inserted] == ["stories"]


async def test_the_childs_level_is_used_when_none_is_given():
    """The profile decides unless a caller overrides it."""
    service, _, _ = build([STORY, GLOSSARY])
    passage = await service.generate("child-1")
    assert passage.level == LearningLevel.BEGINNER


async def test_an_explicit_level_overrides_the_profile():
    service, _, _ = build([STORY, GLOSSARY])
    passage = await service.generate("child-1", level=LearningLevel.ADVANCED)
    assert passage.level == LearningLevel.ADVANCED


async def test_an_unknown_topic_is_rejected():
    service, _, _ = build([STORY, GLOSSARY])
    with pytest.raises(ValidationError):
        await service.generate("child-1", topic="الفضاء")


async def test_glossary_entries_absent_from_the_story_are_dropped():
    """A child looking up a word and not finding it learns the glossary is
    unreliable."""
    glossary = json.dumps(
        {"words": [
            {"word": "الصدق", "meaning": "قول الحقيقة"},
            {"word": "البحر", "meaning": "ماء كثير"},
        ]},
        ensure_ascii=False,
    )
    service, _, _ = build([STORY, glossary])
    passage = await service.generate("child-1", topic="الصدق")

    assert [item["word"] for item in passage.vocabulary] == ["الصدق"]


async def test_a_failed_glossary_does_not_lose_the_story():
    """A missing glossary is a smaller loss than a missing passage."""
    service, _, _ = build([STORY, "not json", "still not json"])
    passage = await service.generate("child-1", topic="الصدق")

    assert passage.content
    assert passage.vocabulary == []


async def test_another_parents_child_is_refused():
    from app.core.errors import AuthorizationError

    service, _, _ = build([STORY, GLOSSARY], scope=FakeScope(owns=False))
    with pytest.raises(AuthorizationError):
        await service.generate("someone-else", topic="الصدق")


# --- Questions -------------------------------------------------------------


def questions_reply(count=5):
    return json.dumps(
        {"questions": [
            {
                "id": i,
                "question": f"سؤال رقم {i} عن القصة؟",
                "c_answer": f"إجابة{i}",
                "w_answer": [f"خطأ{i}أ", f"خطأ{i}ب", f"خطأ{i}ج"],
            }
            for i in range(1, count + 1)
        ]},
        ensure_ascii=False,
    )


STORY_ROW = [{"id": "story-1", "child_id": "child-1", "content": "نص القصة عن الصدق"}]


async def test_questions_never_include_the_answer_key():
    """Sending the correct answer with the question would put the answer key one
    network inspection away."""
    scope = FakeScope(stories=STORY_ROW)
    service, _, _ = build([questions_reply()], scope=scope)

    items = await service.questions("child-1", "story-1")

    assert len(items) == 5
    for item in items:
        assert len(item.options) == 4
        assert not hasattr(item, "correct_answer")


async def test_question_options_are_shuffled_but_stable():
    """Always-first would be as good as leaking the answer; a different order on
    every refresh would be disorienting."""
    scope = FakeScope(stories=STORY_ROW)
    service, _, _ = build([questions_reply()], scope=scope)
    first = await service.questions("child-1", "story-1")

    scope2 = FakeScope(
        stories=STORY_ROW,
        questions=[
            {"id": q.id, "question": q.question,
             "correct_answer": f"إجابة{i}",
             "wrong_answers": [f"خطأ{i}أ", f"خطأ{i}ب", f"خطأ{i}ج"], "position": i}
            for i, q in enumerate(first, start=1)
        ],
    )
    service2, _, _ = build([], scope=scope2)
    second = await service2.questions("child-1", "story-1")

    assert [q.options for q in first] == [q.options for q in second]


async def test_stored_questions_are_reused_rather_than_regenerated():
    """A child reopening a passage should meet the same questions, not a fresh
    set — and regenerating costs a model call each time."""
    scope = FakeScope(
        stories=STORY_ROW,
        questions=[{"id": "q-1", "question": "س؟", "correct_answer": "ج",
                    "wrong_answers": ["أ", "ب", "د"], "position": 0}],
    )
    service, _, _ = build([], scope=scope)

    items = await service.questions("child-1", "story-1")
    assert len(items) == 1


async def test_unfair_questions_are_dropped():
    """A question containing its own answer, or with the answer repeated among
    the distractors, cannot be answered fairly."""
    reply = json.dumps(
        {"questions": [
            {"id": 1, "question": "ما معنى الصدق؟", "c_answer": "قول الحقيقة",
             "w_answer": ["الكذب", "الخوف", "الحزن"]},
            {"id": 2, "question": "من هو البطل الأرنب؟", "c_answer": "الأرنب",
             "w_answer": ["الأسد", "النمر", "الغزال"]},
            {"id": 3, "question": "أين وقعت القصة؟", "c_answer": "الغابة",
             "w_answer": ["الغابة", "البحر", "المدينة"]},
            {"id": 4, "question": "سؤال صحيح؟", "c_answer": "نعم",
             "w_answer": ["لا", "ربما", "أحيانًا"]},
            {"id": 5, "question": "سؤال آخر؟", "c_answer": "جيد",
             "w_answer": ["سيئ", "متوسط", "ضعيف"]},
        ]},
        ensure_ascii=False,
    )
    scope = FakeScope(stories=STORY_ROW)
    service, _, _ = build([reply], scope=scope)

    items = await service.questions("child-1", "story-1")
    # Question 2 leaks its answer, question 3 duplicates it. Three survive.
    assert len(items) == 3


async def test_too_few_usable_questions_fails_rather_than_shipping_a_stub():
    """A one-question quiz is not a comprehension exercise, and recording a
    score against it would be worse than failing."""
    reply = json.dumps(
        {"questions": [
            {"id": 1, "question": "س؟", "c_answer": "ج", "w_answer": ["ج", "ب", "د"]},
            {"id": 2, "question": "ما هو ج؟", "c_answer": "ج", "w_answer": ["أ", "ب", "د"]},
        ]},
        ensure_ascii=False,
    )
    scope = FakeScope(stories=STORY_ROW)
    service, _, _ = build([reply], scope=scope)

    with pytest.raises(UpstreamError):
        await service.questions("child-1", "story-1")


async def test_another_childs_story_is_not_reachable():
    service, _, _ = build([], scope=FakeScope(stories=[]))
    with pytest.raises(NotFoundError):
        await service.questions("child-1", "story-999")


# --- Grading ---------------------------------------------------------------


STORED_QUESTIONS = [
    {"id": "q-1", "question": "س1؟", "correct_answer": "ج1",
     "wrong_answers": ["أ", "ب", "د"], "position": 0},
    {"id": "q-2", "question": "س2؟", "correct_answer": "ج2",
     "wrong_answers": ["أ", "ب", "د"], "position": 1},
    {"id": "q-3", "question": "س3؟", "correct_answer": "ج3",
     "wrong_answers": ["أ", "ب", "د"], "position": 2},
]


async def test_all_correct_scores_full_marks():
    scope = FakeScope(stories=STORY_ROW, questions=STORED_QUESTIONS)
    service, _, supabase = build([], scope=scope)

    grading = await service.complete("child-1", "story-1", [
        {"question_id": "q-1", "selected": "ج1"},
        {"question_id": "q-2", "selected": "ج2"},
        {"question_id": "q-3", "selected": "ج3"},
    ])

    assert grading.score == 100
    assert grading.questions_correct == 3
    assert "ممتاز" in grading.feedback
    assert any("touch_child_activity" in c for c in supabase.rpc_calls)


async def test_grading_uses_the_stored_key_not_the_clients_claim():
    """The client sends only its selection. Anything it says about correctness
    is ignored."""
    scope = FakeScope(stories=STORY_ROW, questions=STORED_QUESTIONS)
    service, _, _ = build([], scope=scope)

    grading = await service.complete("child-1", "story-1", [
        {"question_id": "q-1", "selected": "أ", "is_correct": True},
        {"question_id": "q-2", "selected": "ب", "is_correct": True},
        {"question_id": "q-3", "selected": "ج3", "is_correct": True},
    ])

    assert grading.questions_correct == 1
    assert grading.score == 33


async def test_unanswered_questions_count_as_incorrect_not_skipped():
    scope = FakeScope(stories=STORY_ROW, questions=STORED_QUESTIONS)
    service, _, _ = build([], scope=scope)

    grading = await service.complete(
        "child-1", "story-1", [{"question_id": "q-1", "selected": "ج1"}]
    )

    assert grading.questions_total == 3
    assert grading.questions_correct == 1


async def test_a_low_score_is_never_framed_as_failure():
    scope = FakeScope(stories=STORY_ROW, questions=STORED_QUESTIONS)
    service, _, _ = build([], scope=scope)

    grading = await service.complete("child-1", "story-1", [
        {"question_id": "q-1", "selected": "أ"},
    ])

    assert "لا بأس" in grading.feedback
    assert "فشل" not in grading.feedback


async def test_the_review_reveals_the_answers_only_after_committing():
    scope = FakeScope(stories=STORY_ROW, questions=STORED_QUESTIONS)
    service, _, _ = build([], scope=scope)

    grading = await service.complete("child-1", "story-1", [
        {"question_id": "q-1", "selected": "أ"},
    ])

    assert len(grading.review) == 3
    assert grading.review[0]["correct_answer"] == "ج1"
    assert grading.review[0]["is_correct"] is False


def test_normalised_stop_words_actually_match():
    """Regression guard for a bug inherited from `StoryGenerator`.

    The original normalises the query first — folding على → علي and إلى → الي —
    then filters against a set holding the unnormalised spellings, so على، إلى،
    إذا، and إليه never matched and went into the BM25 query. They are among the
    most common words in Arabic, so every search was partly scored on them.
    """
    from app.verification.arabic import normalize
    from app.prompts.reading import BM25_STOP_WORDS

    would_never_match = [w for w in BM25_STOP_WORDS if normalize(w) != w]
    assert would_never_match, "expected some entries to need folding"

    for word in would_never_match:
        assert strip_stop_words(tokenize_for_bm25(word)) == [], word


# ---------------------------------------------------------------------------
# Glossary filtering
# ---------------------------------------------------------------------------


def test_common_corpus_words_are_marked_common(retriever):
    """Measured document frequencies over the 996-story corpus: الأرض 12.2%,
    صديقه 12.0%, السعادة 12.9%, سمع 7.9% — all above the 5% cut."""
    for word in ["الأرض", "صديقه", "السعادة", "سمع"]:
        assert retriever.is_common_word(word), word


def test_genuinely_uncommon_words_are_not(retriever):
    """الفيل 0.9%, تفاحة 0.1%, صوته 0.9% — worth explaining."""
    for word in ["الفيل", "تفاحة", "صوته"]:
        assert not retriever.is_common_word(word), word


async def test_the_glossary_drops_common_words_and_is_capped():
    """A live beginner run returned fourteen entries for six sentences,
    including الأرض and صديقه. A child does not look up fourteen words, and the
    prompt's instruction not to gloss common ones was ignored by the model.
    """
    from app.services.reading_service import MAX_GLOSSARY_ENTRIES

    glossary = json.dumps(
        {"words": [
            {"word": w, "meaning": "شرح"}
            for w in ["الفيل", "تفاحة", "حمراء", "الأرض", "سمع", "صوته",
                      "صديقه", "يطلبها", "رجع", "سعيد", "صدقك", "يزرع"]
        ]},
        ensure_ascii=False,
    )
    story = json.dumps(
        {"title": "ت", "content": "الفيل تفاحة حمراء الأرض سمع صوته صديقه يطلبها رجع سعيد صدقك يزرع"},
        ensure_ascii=False,
    )

    real = StoryRetriever(mode=SearchMode.BM25)
    real.load()
    service, _, _ = build([story, glossary], retriever=real)

    passage = await service.generate("child-1", topic="الصدق")
    words = [item["word"] for item in passage.vocabulary]

    assert len(words) <= MAX_GLOSSARY_ENTRIES
    assert "الأرض" not in words
    assert "صديقه" not in words
