"""مقيم الخط.

Split in two. The rejection band and the ink measurement are tested against the
real preprocessing pipeline, because that is signal processing with a right
answer. The service is tested against a stub model — loading real weights would
make the suite slow for no gain.
"""

from __future__ import annotations

import numpy as np
import pytest

from app.core.errors import UpstreamError, ValidationError
from app.ml.handwriting import (
    INK_THRESHOLD,
    MAX_INK_FRACTION,
    MIN_INK_FRACTION,
    HandwritingResult,
    ImageError,
    ink_fraction,
)
from app.services.base import ServiceContext
from app.services.handwriting_service import DOTS_AR, HandwritingService

pytestmark = pytest.mark.asyncio

LETTERS = list("ابتثجحخدذرزسشصضطظعغفقكلمنهويء")


# ---------------------------------------------------------------------------
# Ink measurement — pure, no weights
# ---------------------------------------------------------------------------


def test_ink_fraction_counts_pixels_above_the_threshold():
    canvas = np.zeros((32, 32), dtype=np.float32)
    canvas[:8, :] = 1.0  # a quarter of the canvas
    assert ink_fraction(canvas) == pytest.approx(0.25)


def test_an_empty_canvas_has_no_ink():
    assert ink_fraction(np.zeros((32, 32), dtype=np.float32)) == 0.0


def test_faint_marks_below_the_threshold_do_not_count():
    canvas = np.full((32, 32), INK_THRESHOLD - 0.01, dtype=np.float32)
    assert ink_fraction(canvas) == 0.0


def test_the_rejection_band_covers_the_real_glyph_range():
    """Measured across the full 9,501-sample held-out set in Phase 19:
    0.0059 to 0.1475.

    The band must contain all of that with margin, and stay well clear of the
    0.343 that random noise produces — that gap is what stops a photograph of a
    thumb being scored as a letter.
    """
    assert MIN_INK_FRACTION < 0.0059, "would reject the sparsest real glyph"
    assert MAX_INK_FRACTION > 0.1475, "would reject the densest real glyph"
    assert MAX_INK_FRACTION < 0.343 / 1.5, "too close to noise to be a guard"


# ---------------------------------------------------------------------------
# Pedagogical tables
# ---------------------------------------------------------------------------


def test_every_letter_has_dot_guidance():
    """The dot description is the actionable half of the feedback, so a missing
    entry leaves a child with advice that trails off."""
    for letter in LETTERS:
        assert letter in DOTS_AR, f"no dot guidance for {letter}"
        assert DOTS_AR[letter].strip()


def test_dot_guidance_is_arabic():
    for letter, description in DOTS_AR.items():
        assert any("؀" <= ch <= "ۿ" for ch in description), letter


# ---------------------------------------------------------------------------
# Service
# ---------------------------------------------------------------------------


class StubEvaluator:
    CONFUSION_GROUPS = [
        ["ب", "ت", "ث", "ن", "ي"], ["ج", "ح", "خ"], ["د", "ذ"],
        ["ر", "ز"], ["س", "ش"], ["ص", "ض"], ["ط", "ظ"],
        ["ع", "غ"], ["ف", "ق"],
    ]


class StubModel:
    def __init__(self, *, ready=True, result=None, raises=None):
        self.is_ready = ready
        self.letters = LETTERS
        self._result = result
        self._raises = raises
        self._evaluator = StubEvaluator()
        self.calls = []

    def decode(self, image_bytes):
        if image_bytes.startswith(b"bad"):
            raise ImageError("لم نتمكن من قراءة الصورة. أعد التقاطها")
        return np.zeros((32, 32), dtype=np.uint8)

    def evaluate(self, image, target_letter):
        self.calls.append(target_letter)
        if self._raises:
            raise self._raises
        return self._result or HandwritingResult(
            target_letter=target_letter, predicted_letter=target_letter,
            score=92, tier="excellent",
            top_alternatives=[(target_letter, 92.0)], ink_fraction=0.03,
        )


class FakeScope:
    def __init__(self, owns=True):
        self.owns = owns
        self.inserted = []

    async def select(self, table, **kwargs):
        return [{"id": "child-1"}] if self.owns else []

    async def insert(self, table, payload):
        self.inserted.append((table, payload))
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


def build(model=None, *, owns=True):
    from app.core.config import Settings
    from app.core.security import CurrentUser

    scope = FakeScope(owns=owns)
    supabase = FakeSupabase(scope)
    context = ServiceContext(
        user=CurrentUser(id="p1", email=None, role="authenticated", token="t"),
        settings=Settings(), supabase=supabase, ai=None,
    )
    return HandwritingService(context, model or StubModel()), scope, supabase


IMAGE = b"\xff\xd8\xff pretend jpeg"


async def test_a_clear_letter_is_praised():
    service, _, _ = build()
    feedback = await service.evaluate("child-1", "ب", IMAGE)

    assert "أحسنت" in feedback.message
    assert feedback.result.score == 92


async def test_a_readable_letter_gets_tidying_advice_naming_its_dots():
    model = StubModel(result=HandwritingResult(
        target_letter="ب", predicted_letter="ب", score=72, tier="good",
        top_alternatives=[("ب", 72.0)], ink_fraction=0.03,
    ))
    service, _, _ = build(model)
    feedback = await service.evaluate("child-1", "ب", IMAGE)

    assert "جيد" in feedback.message
    assert DOTS_AR["ب"] in feedback.hint


async def test_a_same_family_misread_points_at_the_dots():
    """ب and ت are the same skeleton with different dots. The shape was fine —
    saying "check your dots" is the actual lesson, and a generic "try again"
    would throw that away."""
    model = StubModel(result=HandwritingResult(
        target_letter="ب", predicted_letter="ت", score=30, tier="needs_work",
        top_alternatives=[("ت", 60.0), ("ب", 30.0)], ink_fraction=0.03,
    ))
    service, _, _ = build(model)
    feedback = await service.evaluate("child-1", "ب", IMAGE)

    assert "النقاط" in feedback.hint
    assert DOTS_AR["ب"] in feedback.hint


async def test_a_different_family_misread_points_at_the_shape():
    """م and ب share nothing, so the problem is the letter's form, not its dots."""
    model = StubModel(result=HandwritingResult(
        target_letter="ب", predicted_letter="م", score=10, tier="needs_work",
        top_alternatives=[("م", 70.0)], ink_fraction=0.03,
    ))
    service, _, _ = build(model)
    feedback = await service.evaluate("child-1", "ب", IMAGE)

    assert "ابدأ من اليمين" in feedback.hint


async def test_feedback_never_calls_the_child_wrong():
    for tier, predicted in [("needs_work", "م"), ("needs_work", "ت"), ("good", "ب")]:
        model = StubModel(result=HandwritingResult(
            target_letter="ب", predicted_letter=predicted, score=40, tier=tier,
            top_alternatives=[], ink_fraction=0.03,
        ))
        service, _, _ = build(model)
        feedback = await service.evaluate("child-1", "ب", IMAGE)
        assert "خطأ" not in feedback.message
        assert "فشل" not in feedback.message


# --- Guards ---------------------------------------------------------------


async def test_another_parents_child_is_refused_before_inference():
    from app.core.errors import AuthorizationError

    model = StubModel()
    service, _, _ = build(model, owns=False)

    with pytest.raises(AuthorizationError):
        await service.evaluate("someone-else", "ب", IMAGE)

    assert model.calls == []


async def test_an_unloaded_model_answers_honestly():
    service, _, _ = build(StubModel(ready=False))
    with pytest.raises(UpstreamError):
        await service.evaluate("child-1", "ب", IMAGE)


async def test_empty_and_oversized_images_are_rejected():
    service, _, _ = build()

    with pytest.raises(ValidationError):
        await service.evaluate("child-1", "ب", b"")

    with pytest.raises(ValidationError):
        await service.evaluate("child-1", "ب", b"\x00" * (9 * 1024 * 1024))


async def test_an_undecodable_image_names_the_expected_format():
    """iOS captures HEIC by default and OpenCV cannot read it, so the error must
    say what to send."""
    service, _, _ = build()

    with pytest.raises(ValidationError) as excinfo:
        await service.evaluate("child-1", "ب", b"bad-heic-data")

    assert excinfo.value.details.get("expected")


async def test_an_unscoreable_photo_surfaces_the_guidance():
    """The rejection band fires for a blank page or noise. The child needs to
    know to retake it, not to see a score for something that is not a letter."""
    model = StubModel(raises=ImageError("لم نجد كتابة في الصورة. صوّر الحرف على ورقة بيضاء"))
    service, _, _ = build(model)

    with pytest.raises(ValidationError) as excinfo:
        await service.evaluate("child-1", "ب", IMAGE)

    assert "لم نجد كتابة" in str(excinfo.value)


# --- Persistence -----------------------------------------------------------


async def test_the_attempt_is_recorded_with_its_metrics():
    service, scope, supabase = build()
    await service.evaluate("child-1", "ب", IMAGE)

    table, payload = scope.inserted[0]
    assert table == "handwriting_attempts"
    assert payload["metrics"]["ink_fraction"] == 0.03
    assert any("touch_child_activity" in call for call in supabase.rpc_calls)


async def test_the_photograph_itself_is_never_stored():
    """An image a child took, possibly of more than their homework, and not
    needed to compute progress."""
    service, scope, _ = build()
    await service.evaluate("child-1", "ب", IMAGE)

    _, payload = scope.inserted[0]
    assert "image_path" not in payload
    assert not any(isinstance(v, (bytes, bytearray)) for v in payload.values())


def test_the_cv_front_end_is_used_for_photos(monkeypatch):
    """The photo front end comes from `handwriting_cv.py`, not the evaluator.

    `evaluator.py` was written for dataset rows: its preprocessing assumes the
    glyph already fills the frame, with no page detection, perspective warp or
    ruled-line removal. Those are exactly what a photograph of a page needs,
    and they live in the team's CV project.
    """
    from app.ml import handwriting as hw

    model = hw.HandwritingModel()

    calls = {"cv": 0, "evaluator": 0}

    class FakeCV:
        def preprocess_photo(self, image, letter=None):
            calls["cv"] += 1
            return {
                "child": np.zeros((64, 64), dtype=np.uint8),
                "page_found": True,
                "n_rules": 2,
            }

        def rate(self, stages, letter, model="geometric"):
            return {"diagnostics": {"missing": 0.1, "extra": 0.2}}

    class FakeEvaluator:
        def preprocess_image(self, image):
            calls["evaluator"] += 1
            return np.zeros((1, 32, 32, 1), dtype="float32")

    monkeypatch.setattr(model, "_load_cv", lambda: FakeCV())
    model._evaluator = FakeEvaluator()

    canvas, page, rules, diagnostics = model._to_canvas(object(), "ب")

    assert calls["cv"] == 1
    assert calls["evaluator"] == 0, "the evaluator's front end must not be used for photos"
    assert canvas.shape == (1, 32, 32, 1)
    assert page is True
    assert rules == 2
    assert diagnostics == {"missing": 0.1, "extra": 0.2}


def test_a_photo_with_no_writing_gets_the_arabic_guidance(monkeypatch):
    """The CV front end's own message names the causes but is English and
    written for a developer. The child gets the Arabic one."""
    from app.ml import handwriting as hw

    model = hw.HandwritingModel()

    class RefusingCV:
        def preprocess_photo(self, image, letter=None):
            raise ValueError("no handwriting found in this photo.")

    monkeypatch.setattr(model, "_load_cv", lambda: RefusingCV())

    with pytest.raises(hw.ImageError) as caught:
        model._to_canvas(object(), "ب")
    assert "لم نجد كتابة في الصورة" in str(caught.value)


def test_a_missing_cv_folder_falls_back_rather_than_failing(monkeypatch):
    """A missing `cvf/` degrades photo handling; it does not take مقيم الخط down."""
    from app.ml import handwriting as hw

    model = hw.HandwritingModel()
    used = {"evaluator": 0}

    class FakeEvaluator:
        def preprocess_image(self, image):
            used["evaluator"] += 1
            return np.zeros((1, 32, 32, 1), dtype="float32")

    def boom():
        raise FileNotFoundError("handwriting_cv not found")

    monkeypatch.setattr(model, "_load_cv", boom)
    model._evaluator = FakeEvaluator()

    canvas, page, rules, diagnostics = model._to_canvas(object(), "ب")

    assert used["evaluator"] == 1
    assert canvas.shape == (1, 32, 32, 1)
    assert (page, rules, diagnostics) == (False, 0, {})
