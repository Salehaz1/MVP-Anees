"""محسن النطق.

The model itself is stubbed. Loading real wav2vec2 weights takes seconds and
360 MB, which would make the suite slow and network-dependent for no gain —
what these test is the service around it: ownership, audio validation, feedback
banding, and persistence.

`app/ml/pronunciation.py`'s preprocessing is tested directly with synthesised
audio, which needs no weights.
"""

from __future__ import annotations

import io
import math
import struct

import numpy as np
import pytest

from app.core.errors import UpstreamError, ValidationError
from app.ml.pronunciation import (
    ARABIC_LETTERS,
    LABEL_BY_LETTER,
    LETTER_BY_LABEL,
    AudioError,
    PronunciationResult,
    preprocess,
)
from app.services.base import ServiceContext
from app.services.pronunciation_service import PronunciationService

pytestmark = pytest.mark.asyncio


# ---------------------------------------------------------------------------
# Letter vocabulary
# ---------------------------------------------------------------------------


def test_all_twenty_eight_letters_are_covered():
    """The model has 29 classes: 28 letters plus Unknown."""
    assert len(ARABIC_LETTERS) == 28
    assert len(LETTER_BY_LABEL) == 29
    assert len(LABEL_BY_LETTER) == 28
    assert all(letter in LABEL_BY_LETTER for letter in ARABIC_LETTERS)


def test_the_label_mapping_round_trips():
    for letter in ARABIC_LETTERS:
        assert LETTER_BY_LABEL[LABEL_BY_LETTER[letter]] == letter


# ---------------------------------------------------------------------------
# Preprocessing — real signal processing, no weights needed
# ---------------------------------------------------------------------------


def tone(seconds: float, sample_rate: int = 16_000, amplitude: float = 0.4):
    t = np.linspace(0, seconds, int(seconds * sample_rate), dtype=np.float32)
    return (amplitude * np.sin(2 * math.pi * 440 * t)).astype(np.float32)


def test_a_normal_recording_is_resampled_to_the_model_rate():
    out = preprocess(tone(1.0, 44_100), 44_100)
    assert 15_000 < len(out) <= 17_000


def test_stereo_is_mixed_to_mono():
    stereo = np.stack([tone(1.0), tone(1.0)], axis=1)
    assert preprocess(stereo, 16_000).ndim == 1


def test_output_is_peak_normalised():
    quiet = tone(1.0, amplitude=0.05)
    assert float(np.max(np.abs(preprocess(quiet, 16_000)))) == pytest.approx(1.0, abs=0.01)


@pytest.mark.parametrize(
    ("name", "audio", "rate"),
    [
        ("silence", np.zeros(16_000, dtype=np.float32), 16_000),
        ("near-silence", np.full(16_000, 1e-6, dtype=np.float32), 16_000),
        ("too short", tone(0.05), 16_000),
        ("too long", tone(12.0), 16_000),
    ],
)
def test_unusable_recordings_are_refused_with_arabic_guidance(name, audio, rate):
    """Each says what to do differently — "الصوت منخفض" and "التسجيل طويل" call
    for different actions, and a single generic error teaches neither."""
    with pytest.raises(AudioError) as excinfo:
        preprocess(audio, rate)

    message = str(excinfo.value)
    assert any("؀" <= ch <= "ۿ" for ch in message), f"{name}: not Arabic"


def test_leading_and_trailing_silence_is_trimmed():
    """A child takes a moment to find the record button. Left in, that room tone
    dilutes the utterance and drags confidence down on a good attempt."""
    padded = np.concatenate([np.zeros(8_000, dtype=np.float32), tone(0.5), np.zeros(8_000, dtype=np.float32)])
    assert len(preprocess(padded, 16_000)) < len(padded)


# ---------------------------------------------------------------------------
# Service
# ---------------------------------------------------------------------------


def wav_bytes(audio: np.ndarray, sample_rate: int = 16_000) -> bytes:
    """A minimal PCM WAV, matching the client contract."""
    pcm = (np.clip(audio, -1, 1) * 32767).astype("<i2").tobytes()
    header = b"RIFF" + struct.pack("<I", 36 + len(pcm)) + b"WAVEfmt "
    header += struct.pack("<IHHIIHH", 16, 1, 1, sample_rate, sample_rate * 2, 2, 16)
    header += b"data" + struct.pack("<I", len(pcm))
    return header + pcm


class StubModel:
    """Returns a fixed verdict, so the service can be tested without weights."""

    def __init__(self, *, ready=True, result=None, raises=None):
        self.is_ready = ready
        self._result = result
        self._raises = raises
        self.calls = []

    def evaluate(self, audio, sample_rate, target_letter):
        self.calls.append(target_letter)
        if self._raises:
            raise self._raises
        return self._result or PronunciationResult(
            target_letter=target_letter, predicted_letter=target_letter,
            confidence=95.0, target_probability=95.0, score=95, is_correct=True,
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
        settings=Settings(),
        supabase=supabase,
        ai=None,
    )
    return PronunciationService(context, model or StubModel()), scope, supabase


async def test_a_correct_attempt_is_celebrated():
    service, _, _ = build()
    feedback = await service.evaluate("child-1", "ب", wav_bytes(tone(0.6)))

    assert feedback.result.is_correct
    assert "ممتاز" in feedback.message


async def test_a_near_miss_is_told_it_was_close():
    """The model heard the right letter but under threshold. Telling a child who
    nearly had it that they simply failed teaches nothing about what to change."""
    model = StubModel(result=PronunciationResult(
        target_letter="ب", predicted_letter="ب",
        confidence=70.0, target_probability=70.0, score=70, is_correct=False,
    ))
    service, _, _ = build(model)
    feedback = await service.evaluate("child-1", "ب", wav_bytes(tone(0.6)))

    assert "قريب" in feedback.message
    assert "أوضح" in feedback.hint


async def test_a_confused_letter_is_named():
    """Saying *which* letter was heard is the actionable part — the child can
    then hear the difference between ح and ه."""
    model = StubModel(result=PronunciationResult(
        target_letter="ح", predicted_letter="ه",
        confidence=88.0, target_probability=5.0, score=5, is_correct=False,
    ))
    service, _, _ = build(model)
    feedback = await service.evaluate("child-1", "ح", wav_bytes(tone(0.6)))

    assert "ه" in feedback.message and "ح" in feedback.message


async def test_an_unrecognisable_attempt_suggests_a_quieter_room():
    model = StubModel(result=PronunciationResult(
        target_letter="ب", predicted_letter="Unknown",
        confidence=30.0, target_probability=1.0, score=1, is_correct=False,
    ))
    service, _, _ = build(model)
    feedback = await service.evaluate("child-1", "ب", wav_bytes(tone(0.6)))

    assert "هادئ" in feedback.hint


async def test_no_feedback_message_calls_the_child_wrong():
    """Design-system rule: mistakes are not failure states."""
    for predicted, correct in [("ب", False), ("ه", False), ("Unknown", False)]:
        model = StubModel(result=PronunciationResult(
            target_letter="ب", predicted_letter=predicted,
            confidence=50.0, target_probability=20.0, score=20, is_correct=correct,
        ))
        service, _, _ = build(model)
        feedback = await service.evaluate("child-1", "ب", wav_bytes(tone(0.6)))
        assert "خطأ" not in feedback.message
        assert "فشل" not in feedback.message


# --- Guards ---------------------------------------------------------------


async def test_another_parents_child_is_refused_before_inference():
    from app.core.errors import AuthorizationError

    model = StubModel()
    service, _, _ = build(model, owns=False)

    with pytest.raises(AuthorizationError):
        await service.evaluate("someone-else", "ب", wav_bytes(tone(0.6)))

    assert model.calls == []


async def test_an_unloaded_model_answers_honestly():
    """503, not a request that blocks behind a 360 MB download."""
    service, _, _ = build(StubModel(ready=False))

    with pytest.raises(UpstreamError):
        await service.evaluate("child-1", "ب", wav_bytes(tone(0.6)))


async def test_an_unsupported_letter_is_rejected():
    service, _, _ = build()
    with pytest.raises(ValidationError):
        await service.evaluate("child-1", "ء", wav_bytes(tone(0.6)))


async def test_empty_and_oversized_uploads_are_rejected():
    service, _, _ = build()

    with pytest.raises(ValidationError):
        await service.evaluate("child-1", "ب", b"")

    with pytest.raises(ValidationError):
        await service.evaluate("child-1", "ب", b"\x00" * (5 * 1024 * 1024))


async def test_an_undecodable_upload_names_the_expected_format():
    """iOS records m4a by default, which soundfile cannot read. The error has to
    say what to send instead or the client cannot act on it."""
    service, _, _ = build()

    with pytest.raises(ValidationError) as excinfo:
        await service.evaluate("child-1", "ب", b"ftypM4A not really audio")

    assert excinfo.value.details.get("expected")


# --- Persistence -----------------------------------------------------------


async def test_the_attempt_is_recorded_and_the_streak_advanced():
    service, scope, supabase = build()
    await service.evaluate("child-1", "ب", wav_bytes(tone(0.6)))

    assert [table for table, _ in scope.inserted] == ["pronunciation_attempts"]
    assert any("touch_child_activity" in call for call in supabase.rpc_calls)


async def test_the_recording_itself_is_never_stored():
    """A child's voice. Not needed for progress, and retaining it raises a
    consent question the product has not answered."""
    service, scope, _ = build()
    await service.evaluate("child-1", "ب", wav_bytes(tone(0.6)))

    _, payload = scope.inserted[0]
    assert "audio_path" not in payload
    assert not any(isinstance(v, (bytes, bytearray)) for v in payload.values())


async def test_unknown_is_stored_as_null_not_as_a_letter():
    """"Unknown" is a model class, not an Arabic letter. Writing the literal
    string into a letter column would corrupt every later query."""
    model = StubModel(result=PronunciationResult(
        target_letter="ب", predicted_letter="Unknown",
        confidence=30.0, target_probability=2.0, score=2, is_correct=False,
    ))
    service, scope, _ = build(model)
    await service.evaluate("child-1", "ب", wav_bytes(tone(0.6)))

    _, payload = scope.inserted[0]
    assert payload["predicted_letter"] is None
