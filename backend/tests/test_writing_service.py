"""مصحح الكتابة.

The corrector is the module most able to teach a child something wrong, so the
tests weigh heavily toward what happens when the model misbehaves rather than
when it works.
"""

from __future__ import annotations

import json

import pytest

from app.ai.provider import ScriptedProvider
from app.core.ratelimit import TokenBucketLimiter
from app.services.ai_service import AIService
from app.services.base import ServiceContext
from app.services.writing_service import WritingService

pytestmark = pytest.mark.asyncio

SENTENCE = "ذهب محمد الى المدرسه"


def model_reply(errors, feedback="شبه ممتاز! بس فيه تصحيح بسيط:"):
    return json.dumps(
        {"word_check": [], "overall_feedback": feedback, "errors": errors},
        ensure_ascii=False,
    )


class FakeScope:
    """Stands in for a Supabase user scope."""

    def __init__(self, child_id="child-1", *, fail=False):
        self.child_id = child_id
        self.fail = fail
        self.inserted: list[tuple[str, object]] = []

    async def select(self, table, **kwargs):
        return [{"id": self.child_id, "name": "سارة", "age": 8}]

    async def insert(self, table, payload):
        if self.fail:
            raise RuntimeError("database unavailable")
        self.inserted.append((table, payload))
        if table == "writing_attempts":
            return [{"id": "attempt-1"}]
        return [{}]


class FakeSupabase:
    def __init__(self, scope):
        self._scope = scope
        self.rpc_calls: list[dict] = []

    def as_user(self, token):
        return self._scope

    async def request(self, method, path, **kwargs):
        self.rpc_calls.append({"path": path, **kwargs.get("json", {})})
        return None


def build(responses, *, scope=None, settings=None):
    """Wires a WritingService over a scripted model and a fake database."""
    from app.core.config import Settings
    from app.core.security import CurrentUser

    scope = scope or FakeScope()
    provider = ScriptedProvider(responses)
    supabase = FakeSupabase(scope)

    context = ServiceContext(
        user=CurrentUser(id="parent-1", email="p@anees.app", role="authenticated", token="t"),
        settings=settings or Settings(),
        supabase=supabase,
        ai=AIService(
            provider,
            max_attempts=2,
            backoff_base=0.0,
            limiter=TokenBucketLimiter(rate_per_minute=6000, burst=1000),
        ),
    )
    return WritingService(context), provider, scope, supabase


# ---------------------------------------------------------------------------
# The happy path
# ---------------------------------------------------------------------------


async def test_genuine_corrections_are_returned():
    reply = model_reply([
        {"wrong": "الى", "correct": "إلى", "explanation": "همزة تحت الألف"},
        {"wrong": "المدرسه", "correct": "المدرسة", "explanation": "تاء مربوطة"},
    ])
    service, _, _, _ = build([reply, reply])

    result = await service.check("child-1", SENTENCE)

    assert [e.word for e in result.errors] == ["الى", "المدرسه"]
    assert result.corrected_text == "ذهب محمد إلى المدرسة"


async def test_a_clean_sentence_scores_full_marks():
    reply = model_reply([], feedback="ممتاز! جملتك صحيحة بالكامل 🎉")
    service, _, _, _ = build([reply, reply])

    result = await service.check("child-1", "ذهبت إلى المكتبة واستعرت كتابًا جميلًا")

    assert result.score == 100
    assert result.errors == []
    assert result.corrected_text == result.original_text


async def test_two_self_consistency_passes_are_made():
    """Carried over from `SpellChecker.correct`: one pass at temperature 0
    still misses errors at random."""
    reply = model_reply([{"wrong": "الى", "correct": "إلى", "explanation": "همزة"}])
    service, provider, _, _ = build([reply, reply])

    await service.check("child-1", SENTENCE)

    assert len(provider.calls) == 2


async def test_corrections_both_passes_agree_on_are_kept():
    reply = model_reply([
        {"wrong": "الى", "correct": "إلى", "explanation": "همزة"},
        {"wrong": "المدرسه", "correct": "المدرسة", "explanation": "تاء"},
    ])
    service, _, _, _ = build([reply, reply])

    result = await service.check("child-1", SENTENCE)

    assert {e.word for e in result.errors} == {"الى", "المدرسه"}


async def test_a_correction_only_one_pass_reported_is_dropped():
    """The measured behaviour that motivated switching from union to agreement.

    Against the live model over four passes, both real errors in
    "ذهب محمد الى المدرسه" were reported 4/4 times, while a false correction on
    "لعبت هياء مع أخيها" — a sentence the prompt uses as a few-shot example of
    *no* errors — appeared 1/4 times.

    Real errors are stable at temperature 0; hallucinations are not. The costs
    are asymmetric too: a missed error means no feedback on one word, while a
    false correction teaches a child that correct Arabic is wrong.
    """
    both = {"wrong": "الى", "correct": "إلى", "explanation": "همزة"}
    only_once = {"wrong": "أخيها", "correct": "أخها", "explanation": "خاطئ"}

    service, _, _, _ = build([
        model_reply([both, only_once]),
        model_reply([both]),
    ])

    result = await service.check("child-1", "ذهب محمد الى المدرسه مع أخيها")

    assert [e.word for e in result.errors] == ["الى"]


async def test_union_merge_can_be_restored():
    """The original behaviour stays one setting away."""
    from app.services.writing_service import MergeStrategy

    service, _, _, _ = build([
        model_reply([{"wrong": "الى", "correct": "إلى", "explanation": "همزة"}]),
        model_reply([{"wrong": "المدرسه", "correct": "المدرسة", "explanation": "تاء"}]),
    ])
    service.MERGE = MergeStrategy.UNION

    result = await service.check("child-1", SENTENCE)

    assert {e.word for e in result.errors} == {"الى", "المدرسه"}


async def test_the_tuned_prompt_is_the_one_sent():
    from app.prompts import WRITING_SYSTEM_PROMPT

    reply = model_reply([])
    service, provider, _, _ = build([reply, reply])
    await service.check("child-1", SENTENCE)

    assert provider.calls[0].system == WRITING_SYSTEM_PROMPT


# ---------------------------------------------------------------------------
# When the model misbehaves
# ---------------------------------------------------------------------------


async def test_a_correction_for_a_word_never_written_is_dropped():
    """The failure that matters most. A child told they misspelled a word they
    never typed learns the tool cannot be trusted."""
    reply = model_reply([
        {"wrong": "الى", "correct": "إلى", "explanation": "همزة"},
        {"wrong": "الحديقة", "correct": "الحديقه", "explanation": "مخترعة"},
    ])
    service, _, _, _ = build([reply, reply])

    result = await service.check("child-1", SENTENCE)

    assert [e.word for e in result.errors] == ["الى"]


async def test_a_replacement_is_dropped_rather_than_shown_as_a_spelling_fix():
    """"ذهب" → "سافر" tells a child their correctly-spelled word is wrong and
    offers a synonym as the spelling."""
    reply = model_reply([
        {"wrong": "ذهب", "correct": "سافر", "explanation": "كلمة أفضل"},
    ])
    service, _, _, _ = build([reply, reply])

    result = await service.check("child-1", SENTENCE)

    assert result.errors == []
    assert result.corrected_text == SENTENCE


async def test_a_latin_script_correction_is_dropped():
    reply = model_reply([{"wrong": "المدرسه", "correct": "school", "explanation": "x"}])
    service, _, _, _ = build([reply, reply])

    result = await service.check("child-1", SENTENCE)

    assert result.errors == []


async def test_a_no_op_correction_is_dropped():
    reply = model_reply([{"wrong": "محمد", "correct": "محمد", "explanation": "لا شيء"}])
    service, _, _, _ = build([reply, reply])

    assert (await service.check("child-1", SENTENCE)).errors == []


async def test_good_corrections_survive_alongside_a_bad_one():
    """Rejecting the whole response over one invented item would discard the
    real corrections with it."""
    reply = model_reply([
        {"wrong": "الى", "correct": "إلى", "explanation": "همزة"},
        {"wrong": "المدرسه", "correct": "المدرسة", "explanation": "تاء"},
        {"wrong": "الملعب", "correct": "الملعبب", "explanation": "مخترعة"},
    ])
    service, _, _, _ = build([reply, reply])

    result = await service.check("child-1", SENTENCE)

    assert len(result.errors) == 2


async def test_a_tanwin_correction_survives_verification():
    """Regression guard.

    Tanwīn nasb is one of the five categories the prompt teaches ("جدًا" not
    "جدا"). While `light_normalize` stripped every diacritic, this correction
    compared equal to the original and was silently discarded as a no-op.
    """
    text = "كان الجو جميلا جدا"
    reply = model_reply([
        {"wrong": "جدا", "correct": "جدًا", "explanation": "تنوين النصب"},
    ])
    service, _, _, _ = build([reply, reply])

    result = await service.check("child-1", text)

    assert [e.correction for e in result.errors] == ["جدًا"]


async def test_a_correction_to_a_prefixed_word_survives():
    """Regression guard for Arabic clitics: the child writes "وقرا", the model
    reports "قرا"."""
    text = "ذهب محمد الى المدرسه وقرا كتابا"
    reply = model_reply([{"wrong": "قرا", "correct": "قرأ", "explanation": "همزة"}])
    service, _, _, _ = build([reply, reply])

    result = await service.check("child-1", text)

    assert [e.correction for e in result.errors] == ["قرأ"]


# ---------------------------------------------------------------------------
# Scoring
# ---------------------------------------------------------------------------


async def test_score_falls_as_errors_rise():
    clean = model_reply([])
    service, _, _, _ = build([clean, clean])
    perfect = await service.check("child-1", SENTENCE)

    one = model_reply([{"wrong": "الى", "correct": "إلى", "explanation": "همزة"}])
    service, _, _, _ = build([one, one])
    imperfect = await service.check("child-1", SENTENCE)

    assert perfect.score == 100
    assert imperfect.score < 100


async def test_score_never_drops_below_the_encouragement_floor():
    """Shown to a seven-year-old. A single-digit score on a short sentence reads
    as "you failed" rather than "these words need work" — and the error list
    already carries the detail."""
    text = "الى المدرسه وقرا كتابا"
    reply = model_reply([
        {"wrong": "الى", "correct": "إلى", "explanation": "همزة"},
        {"wrong": "المدرسه", "correct": "المدرسة", "explanation": "تاء"},
        {"wrong": "قرا", "correct": "قرأ", "explanation": "همزة"},
        {"wrong": "كتابا", "correct": "كتابًا", "explanation": "تنوين"},
    ])
    service, _, _, _ = build([reply, reply])

    result = await service.check("child-1", text)

    assert len(result.errors) == 4
    assert result.score >= 40


async def test_empty_input_is_rejected_before_the_model_is_called():
    from app.core.errors import ValidationError

    service, provider, _, _ = build([model_reply([])])

    with pytest.raises(ValidationError):
        await service.check("child-1", "   ")

    assert provider.calls == []


# ---------------------------------------------------------------------------
# Ownership and persistence
# ---------------------------------------------------------------------------


async def test_a_child_belonging_to_another_parent_is_refused():
    from app.core.errors import AuthorizationError

    class EmptyScope(FakeScope):
        async def select(self, table, **kwargs):
            return []

    service, provider, _, _ = build([model_reply([])], scope=EmptyScope())

    with pytest.raises(AuthorizationError):
        await service.check("someone-elses-child", SENTENCE)

    assert provider.calls == [], "ownership must be checked before any model call"


async def test_the_attempt_and_its_errors_are_recorded():
    reply = model_reply([{"wrong": "الى", "correct": "إلى", "explanation": "همزة"}])
    service, _, scope, supabase = build([reply, reply])

    await service.check("child-1", SENTENCE)

    tables = [table for table, _ in scope.inserted]
    assert "writing_attempts" in tables
    assert "writing_errors" in tables
    assert any("touch_child_activity" in call["path"] for call in supabase.rpc_calls)


async def test_a_storage_failure_does_not_lose_the_correction():
    """The child has their lesson. Refusing to show it because the history row
    failed to save turns a reporting problem into a broken feature."""
    reply = model_reply([{"wrong": "الى", "correct": "إلى", "explanation": "همزة"}])
    service, _, _, _ = build([reply, reply], scope=FakeScope(fail=True))

    result = await service.check("child-1", SENTENCE)

    assert len(result.errors) == 1
    assert result.attempt_id is None


async def test_the_verification_layer_cannot_catch_a_grammatical_false_positive():
    """Documents a real limit, rather than claiming a defence that does not exist.

    أخيها → أخها passes every filter the service has, and it should not be
    surprising that it does:

      grounding  — أخيها *is* in the child's text
      similarity — it is a one-character deletion, structurally identical to a
                   legitimate fix like قرا → قرأ
      script     — it is Arabic

    Nothing here distinguishes "deleted a letter that was wrong" from "deleted a
    letter that was right". Only knowing that the five nouns inflect by position
    does, and that is grammatical knowledge the verification layer has no access
    to.

    Which is why the fix for this went into the *prompt* in Phase 19 rather than
    into another filter. Measured after that change: 0 errors across 3/3 passes,
    with the control sentence still returning both real errors.

    If this test ever starts failing because the correction is filtered, a new
    check was added — read it carefully, because a rule strict enough to catch
    this would also catch قرا → قرأ.
    """
    reply = model_reply([
        {"wrong": "أخيها", "correct": "أخها", "explanation": "خاطئ"},
    ])
    service, _, _, _ = build([reply, reply])

    result = await service.check("child-1", "لعبت هياء مع أخيها")

    assert len(result.errors) == 1, (
        "the verification layer is not expected to catch this — "
        "the prompt rule is what prevents it"
    )


async def test_the_child_facing_response_is_feedback_and_errors_only():
    """`spell_checker.py` returns a feedback line and a list of errors.

    Neither a percentage nor a rewritten sentence comes back with it. The score
    is a judgement the corrector never makes, and `corrected_text` was
    assembled here rather than returned by it. Both are still stored on the
    attempt — that is what لوحة الأهل averages and the achievements read — but
    neither is part of the child's reply.
    """
    from app.api.writing import WritingCheckResponse

    assert "score" not in WritingCheckResponse.model_fields
    assert "corrected_text" not in WritingCheckResponse.model_fields
    assert set(WritingCheckResponse.model_fields) == {
        "original_text",
        "errors",
        "feedback",
    }
