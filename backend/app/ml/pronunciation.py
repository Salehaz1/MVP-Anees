"""محسن النطق — the wav2vec2 letter verifier.

Extracted from `notebooks/improve_pronounciation.ipynb`, which was the one
module in the audit with no reusable `.py`. The notebook's logic is preserved;
what is dropped is everything that only made sense in Colab — `files.upload`,
the Gradio demo, the Deno install, and downloading the reference audio from
YouTube at runtime.

The model is `masumtechnonext/wav2vec2-arabic-letter-verifier`, used as-is with
no fine-tuning, exactly as the notebook does. It classifies a recording into 28
Arabic letters plus "Unknown".

Deliberately free of FastAPI and Supabase imports: this is the model, and
`pronunciation_service` is what wires it to a request.
"""

from __future__ import annotations

import json
import logging
from dataclasses import dataclass
from typing import Any

import numpy as np

logger = logging.getLogger(__name__)

TARGET_SAMPLE_RATE = 16_000
MODEL_ID = "masumtechnonext/wav2vec2-arabic-letter-verifier"

# Recordings longer than this are almost certainly not a single letter — a child
# left the mic running, or something else is being uploaded. Capped because
# inference cost scales with duration.
MAX_AUDIO_SECONDS = 10.0

# Below this there is nothing to classify; the model would score noise.
MIN_AUDIO_SECONDS = 0.15

# The model's own label vocabulary, transliterated. Copied from the notebook.
LETTER_BY_LABEL: dict[str, str] = {
    "Alif": "ا", "Ba": "ب", "Ta": "ت", "Tha": "ث", "Jeem": "ج",
    "Haa": "ح", "Kha": "خ", "Dal": "د", "Dhal": "ذ", "Raa": "ر",
    "Zay": "ز", "Seen": "س", "Sheen": "ش", "Saad": "ص", "Daad": "ض",
    "Taa": "ط", "Dhaa": "ظ", "Ain": "ع", "Ghain": "غ", "Faa": "ف",
    "Qaf": "ق", "Kaf": "ك", "Laam": "ل", "Meem": "م", "Noon": "ن",
    "Ha": "ه", "Waw": "و", "Yaa": "ي",
    "Unknown": "Unknown",
}

LABEL_BY_LETTER: dict[str, str] = {
    letter: label for label, letter in LETTER_BY_LABEL.items() if letter != "Unknown"
}

# Practisable letters, in alphabet order rather than label order.
ARABIC_LETTERS: list[str] = list("ابتثجحخدذرزسشصضطظعغفقكلمنهوي")


class AudioError(ValueError):
    """The recording could not be used. Carries an Arabic message for the child."""


@dataclass(frozen=True, slots=True)
class PronunciationResult:
    target_letter: str
    predicted_letter: str
    confidence: float
    target_probability: float
    score: int
    is_correct: bool


def preprocess(audio: np.ndarray, sample_rate: int) -> np.ndarray:
    """Prepares a recording for the model.

    Same steps as the notebook: mix to mono, trim silence, peak-normalise,
    resample to 16 kHz.

    Trimming matters more than it looks for this audience. A child records a
    single letter and there is usually a second of room tone at each end while
    they find the button; left in, it dilutes the utterance and drags the
    model's confidence down on a perfectly good attempt.
    """
    import librosa

    audio = np.asarray(audio, dtype=np.float32)

    if audio.ndim > 1:
        audio = np.mean(audio, axis=1)

    duration = len(audio) / max(sample_rate, 1)
    if duration > MAX_AUDIO_SECONDS:
        raise AudioError("التسجيل طويل. سجّل الحرف فقط")

    trimmed, _ = librosa.effects.trim(audio, top_db=25)
    if trimmed.size == 0:
        raise AudioError("لم نسمع صوتًا. تأكد من الميكروفون وحاول مرة أخرى")

    peak = float(np.max(np.abs(trimmed)))
    if peak <= 1e-4:
        # Effectively silence. Scoring it would hand back a meaningless number.
        raise AudioError("الصوت منخفض جدًا. اقترب من الميكروفون وحاول مرة أخرى")
    trimmed = trimmed / peak

    if sample_rate != TARGET_SAMPLE_RATE:
        trimmed = librosa.resample(
            trimmed, orig_sr=sample_rate, target_sr=TARGET_SAMPLE_RATE
        )

    if len(trimmed) / TARGET_SAMPLE_RATE < MIN_AUDIO_SECONDS:
        raise AudioError("التسجيل قصير جدًا. انطق الحرف بوضوح")

    return trimmed


class PronunciationModel:
    """Loads the verifier once and scores recordings against it.

    Loading pulls roughly 360 MB and takes seconds, so it happens at startup —
    never inside a request. `is_ready` lets the service answer honestly when the
    weights are not present instead of blocking a request behind a download.

    Inference is synchronous and CPU-bound. Callers must run `evaluate` off the
    event loop (`asyncio.to_thread`); running it inline stalls every other
    request on the worker for the duration.
    """

    def __init__(self, *, model_id: str = MODEL_ID, threshold: float | None = None):
        self._model_id = model_id
        self._explicit_threshold = threshold
        self._processor: Any = None
        self._model: Any = None
        self._threshold: float = threshold if threshold is not None else 0.86

    @property
    def is_ready(self) -> bool:
        return self._model is not None

    @property
    def threshold(self) -> float:
        """Confidence a recording must reach to be accepted.

        Read from the model's published `calibration.json` rather than hardcoded.
        The value there (0.86) comes with measured behaviour — 99.3% of correct
        pronunciations accepted, 0% wrong-letter leak, 5.1% unknown leak — so it
        belongs to the weights, and a future model swap should carry its own
        threshold rather than inherit this one.
        """
        return self._threshold

    def load(self) -> None:
        """Downloads and initialises the model. Blocking; call at startup."""
        if self._model is not None:
            return

        from transformers import (
            Wav2Vec2FeatureExtractor,
            Wav2Vec2ForSequenceClassification,
        )

        logger.info("loading pronunciation model %s", self._model_id)
        self._processor = Wav2Vec2FeatureExtractor.from_pretrained(self._model_id)
        model = Wav2Vec2ForSequenceClassification.from_pretrained(self._model_id)
        model.eval()
        self._model = model

        if self._explicit_threshold is None:
            self._threshold = self._published_threshold()

        logger.info(
            "pronunciation model ready (%s labels, threshold %.2f)",
            model.config.num_labels, self._threshold,
        )

    def _published_threshold(self) -> float:
        """Reads the calibrated threshold shipped alongside the weights."""
        try:
            from huggingface_hub import hf_hub_download

            path = hf_hub_download(self._model_id, "calibration.json")
            with open(path) as handle:
                return float(json.load(handle)["confidence_threshold"])
        except Exception:
            logger.warning(
                "calibration.json unavailable; falling back to %.2f", self._threshold
            )
            return self._threshold

    def evaluate(
        self, audio: np.ndarray, sample_rate: int, target_letter: str
    ) -> PronunciationResult:
        """Scores a recording against the letter the child was asked to say.

        Blocking. Run via `asyncio.to_thread`.
        """
        if self._model is None or self._processor is None:
            raise RuntimeError("pronunciation model is not loaded")

        if target_letter not in LABEL_BY_LETTER:
            raise AudioError("هذا الحرف غير متاح للتدريب")

        import torch

        prepared = preprocess(audio, sample_rate)

        inputs = self._processor(
            prepared, sampling_rate=TARGET_SAMPLE_RATE, return_tensors="pt"
        )
        with torch.no_grad():
            logits = self._model(inputs.input_values).logits

        probabilities = torch.softmax(logits, dim=-1)[0]

        predicted_id = int(torch.argmax(probabilities))
        predicted_label = self._model.config.id2label[predicted_id]
        predicted_letter = LETTER_BY_LABEL.get(predicted_label, "Unknown")
        confidence = float(probabilities[predicted_id])

        target_label = LABEL_BY_LETTER[target_letter]
        target_id = next(
            (int(i) for i, label in self._model.config.id2label.items()
             if label == target_label),
            None,
        )
        target_probability = (
            float(probabilities[target_id]) if target_id is not None else 0.0
        )

        # Scored on the probability of the *target*, not the top-1 confidence.
        # A recording where the model is 90% sure it heard a different letter
        # should score low, and top-1 confidence would score it high.
        is_correct = (
            predicted_letter == target_letter
            and target_probability >= self._threshold
        )

        return PronunciationResult(
            target_letter=target_letter,
            predicted_letter=predicted_letter,
            confidence=round(confidence * 100, 2),
            target_probability=round(target_probability * 100, 2),
            score=int(round(target_probability * 100)),
            is_correct=is_correct,
        )
