"""مقيم الخط — the handwriting evaluator.

Adapts `Handwriting Enhancer/evaluator.py` rather than reimplementing it. That
module is 1,291 documented lines with a trained model beside it, and the build
spec is explicit about not rewriting it.

It is **imported**, not copied. Its author already guarded the TensorFlow import
defensively so "the purely image-processing parts still work on a machine
without TensorFlow", which is exactly the situation here — see below. So
`preprocess_image`, `_score_tensor`, `_grade`, and the letter tables are used
directly, and improvements to the original flow through.

## Running without TensorFlow

TensorFlow publishes no wheels for Python 3.14, which the backend runs on.

Rather than pin the whole service to an older Python, the trained
`arabic_handwriting_model.h5` is loaded by **Keras 3 on its PyTorch backend**.
Same Keras version that saved the file (3.15.1), same weights, same
architecture — only the numerical backend differs, and torch is already a
dependency for the pronunciation model. Nothing about the model is rewritten.

`KERAS_BACKEND=torch` must be set before Keras is first imported, which
`_load_keras()` does.
"""

from __future__ import annotations

import importlib.util
import logging
import os
import pathlib
from dataclasses import dataclass, field
from typing import Any

import numpy as np

logger = logging.getLogger(__name__)

EVALUATOR_FILENAME = "evaluator.py"
MODEL_FILENAME = "arabic_handwriting_model.h5"

# The photo front end, from the team's Computer Vision project. It is the half
# of `handwriting_cv.py` that runs without TensorFlow: page detection,
# perspective warp, ink extraction, ruled-line removal, segmentation.
#
# `evaluator.py` has none of that — it was written for dataset rows, and its
# front end assumes the glyph already fills the frame. Handed a photograph of a
# page it does badly, which is what the "photo accuracy unmeasured" note in the
# handoff was really about. Scoring still belongs to `evaluator.py`: it is the
# trained model (93.5% top-1 measured on 200 held-out glyphs), and
# `handwriting_cv`'s own CNN has no weights.
CV_FILENAME = "handwriting_cv.py"


def _handwriting_dir() -> pathlib.Path:
    from app.core.config import get_settings

    return get_settings().resolved_handwriting_dir


def _cv_dir() -> pathlib.Path:
    """Where `handwriting_cv.py` and its `artifacts/` and `fonts/` live."""
    from app.core.config import get_settings

    return get_settings().resolved_cv_dir

# 29 classes: 28 letters plus hamza. Note this differs from the pronunciation
# model's 28 — that one has an "Unknown" class instead of hamza.
NUM_CLASSES = 29

# Photographs, not raw camera captures. cv2 cannot decode HEIC, which is what
# iOS produces by default, so the client must convert. See docs/handwriting.md.
SUPPORTED_UPLOAD_HINT = "JPEG or PNG"
MAX_UPLOAD_BYTES = 8 * 1024 * 1024


# ---------------------------------------------------------------------------
# Rejection band
# ---------------------------------------------------------------------------
# The classifier is closed-set: 29 outputs, no "unknown", and it is *confident*
# on things that are not letters at all. Measured on this model:
#
#   blank page   → ن at 68%
#   random noise → ق at 96%
#
# A child who photographs their thumb would be told they wrote ن. So the input
# is screened before it is classified, using how much of the preprocessed canvas
# carries ink.
#
# Measured over 200 glyphs from the project's own `preprocessed_32.npz`:
#
#   real glyphs   0.008 – 0.107   (median 0.029, 200-sample estimate)
#   blank page    0.000
#   solid dark    0.000
#   noise         0.343
#   over-thick    0.204
#
# Re-measured in Phase 19 across the full 9,501-sample held-out set, which moved
# the real-glyph range to 0.0059 – 0.1475. The original 0.15 ceiling was derived
# from 200 samples and left a 1.7% margin above the true maximum — close enough
# that a slightly heavier pen would have been refused as "unclear".
#
# The ceiling is 0.18 for that reason: comfortably above every real glyph, and
# still less than half the 0.343 that random noise produces, so the guard that
# stops a photograph of a thumb being scored as ن is unaffected. Measured, the
# band now refuses 0.00% of real glyphs.
MIN_INK_FRACTION = 0.005
MAX_INK_FRACTION = 0.18

# A pixel counts as ink above this, on the evaluator's normalised 0–1 canvas.
INK_THRESHOLD = 0.25


class ImageError(ValueError):
    """The photo could not be used. Carries an Arabic message for the child."""


@dataclass(frozen=True, slots=True)
class HandwritingResult:
    target_letter: str
    predicted_letter: str
    score: int
    tier: str
    top_alternatives: list[tuple[str, float]]
    ink_fraction: float
    # From the CV front end, when it ran. `page_detected` and `ruled_lines`
    # say what it found in the photo; `diagnostics` are its measured reasons
    # (missing, extra, coverage, tilt, offset). Empty when the front end was
    # unavailable and the evaluator's own preprocessing was used instead.
    page_detected: bool = False
    ruled_lines: int = 0
    diagnostics: dict[str, float] = field(default_factory=dict)


def ink_fraction(canvas: np.ndarray) -> float:
    """Share of the preprocessed canvas carrying ink."""
    return float((canvas.reshape(-1) > INK_THRESHOLD).mean())


class HandwritingModel:
    """Loads the trained evaluator once and scores photographs against it.

    Inference is synchronous and CPU-bound; callers must run `evaluate` off the
    event loop.
    """

    def __init__(
        self,
        *,
        evaluator_path: pathlib.Path | None = None,
        model_path: pathlib.Path | None = None,
    ) -> None:
        directory = _handwriting_dir()
        self._evaluator_path = evaluator_path or directory / EVALUATOR_FILENAME
        self._model_path = model_path or directory / MODEL_FILENAME
        self._evaluator: Any = None
        self._model: Any = None
        self._cv: Any = None
        self._cv_path = _cv_dir() / CV_FILENAME

    @property
    def is_ready(self) -> bool:
        return self._model is not None and self._evaluator is not None

    @property
    def letters(self) -> list[str]:
        if self._evaluator is None:
            return []
        return list(self._evaluator.ARABIC_LETTERS)

    def load(self) -> None:
        """Imports the evaluator and loads the trained weights. Blocking."""
        if self.is_ready:
            return

        if not self._evaluator_path.exists():
            raise FileNotFoundError(f"evaluator not found: {self._evaluator_path}")
        if not self._model_path.exists():
            raise FileNotFoundError(f"model not found: {self._model_path}")

        self._evaluator = self._import_evaluator()
        keras = self._load_keras()

        logger.info("loading handwriting model %s", self._model_path.name)
        self._model = keras.saving.load_model(self._model_path, compile=False)
        logger.info(
            "handwriting model ready (%s classes, %s params)",
            self._model.output_shape[-1], f"{self._model.count_params():,}",
        )

    def _import_evaluator(self) -> Any:
        """Loads evaluator.py by path.

        By path because the directory is named "Handwriting Enhancer" — a space
        makes it unimportable as a package, and renaming it would rewrite
        history the audit deliberately left alone.
        """
        # evaluator.py imports matplotlib at module level for its training
        # plots. Force a headless backend so importing it on a server does not
        # try to find a display.
        os.environ.setdefault("MPLBACKEND", "Agg")

        spec = importlib.util.spec_from_file_location(
            "anees_evaluator", self._evaluator_path
        )
        if spec is None or spec.loader is None:
            raise ImportError(f"cannot load {self._evaluator_path}")

        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)

        if getattr(module, "_TF_OK", False):
            logger.info("evaluator imported with TensorFlow available")
        else:
            logger.info(
                "evaluator imported without TensorFlow; using Keras on torch"
            )
        return module

    @staticmethod
    def _load_keras() -> Any:
        """Imports Keras with the torch backend selected.

        The variable must be set before Keras is first imported anywhere in the
        process; Keras reads it once at import and caches the choice.
        """
        os.environ["KERAS_BACKEND"] = "torch"
        import keras

        if keras.backend.backend() != "torch":
            logger.warning(
                "Keras backend is %s, not torch — KERAS_BACKEND was set too late",
                keras.backend.backend(),
            )
        return keras

    # -- Scoring -------------------------------------------------------------

    def decode(self, image_bytes: bytes) -> np.ndarray:
        """Decodes an uploaded photo to greyscale."""
        import cv2

        buffer = np.frombuffer(image_bytes, dtype=np.uint8)
        image = cv2.imdecode(buffer, cv2.IMREAD_GRAYSCALE)
        if image is None:
            raise ImageError("لم نتمكن من قراءة الصورة. أعد التقاطها")
        return image

    def _load_cv(self) -> Any:
        """Imports `handwriting_cv.py` and builds its classical half.

        Imported by path, like the evaluator, so the team's file stays where
        they put it. TensorFlow is absent on this interpreter (3.14), which the
        module tolerates: everything used here — page detection, warp, ink
        extraction, ruled-line removal, segmentation — is OpenCV and NumPy.
        """
        if self._cv is not None:
            return self._cv
        if not self._cv_path.exists():
            raise FileNotFoundError(f"handwriting_cv not found: {self._cv_path}")

        import matplotlib

        # It draws figures for its own reports. Without a headless backend the
        # import tries to open a window on a machine that has none.
        matplotlib.use("Agg")

        spec = importlib.util.spec_from_file_location(
            "anees_handwriting_cv", self._cv_path
        )
        if spec is None or spec.loader is None:
            raise ImportError(f"cannot import {self._cv_path}")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)

        cv = module.AneesHandwritingCV()
        cv.build_reference_bank()
        self._cv = cv
        logger.info("handwriting CV front end loaded from %s", self._cv_path)
        return cv

    def _to_canvas(
        self, image: np.ndarray, target_letter: str
    ) -> tuple[np.ndarray, bool, int, dict[str, float]]:
        """Photograph -> the 32x32 canvas the trained evaluator expects.

        The CV front end finds the page, flattens the perspective, drops ruled
        lines and isolates the letter. Its canvas is 64x64 white-on-black, the
        same convention as Hijja2, so it only needs resizing to the evaluator's
        32x32.

        If it cannot be loaded at all, the evaluator's own preprocessing is used
        instead, so a missing `cvf/` degrades the photo handling rather than
        taking the activity down.
        """
        try:
            cv = self._load_cv()
        except Exception:
            logger.warning(
                "CV front end unavailable; falling back to the evaluator's own "
                "preprocessing, which does not handle pages or ruled lines",
                exc_info=True,
            )
            return self._evaluator.preprocess_image(image), False, 0, {}

        try:
            stages = cv.preprocess_photo(image, target_letter)
        except ValueError as error:
            # Its own message names the usual causes — page not filling the
            # frame, hard shadow, more than one letter — but it is English and
            # written for a developer. The child gets the Arabic one.
            logger.info("CV front end found no handwriting: %s", error)
            raise ImageError(
                "لم نجد كتابة في الصورة. صوّر الحرف على ورقة بيضاء"
            ) from error

        import cv2

        child = np.asarray(stages["child"], dtype=np.uint8)
        small = cv2.resize(child, (32, 32), interpolation=cv2.INTER_AREA)
        canvas = (small.astype("float32") / 255.0).reshape(1, 32, 32, 1)

        diagnostics: dict[str, float] = {}
        try:
            # Geometric only — `handwriting_cv`'s CNN has no trained weights —
            # but the diagnostics are measured, not modelled, so they hold.
            rating = cv.rate(stages, target_letter, model="geometric")
            diagnostics = {
                key: float(value)
                for key, value in (rating.get("diagnostics") or {}).items()
                if isinstance(value, (int, float))
            }
        except Exception:
            logger.info("CV diagnostics unavailable", exc_info=True)

        return (
            canvas,
            bool(stages.get("page_found", False)),
            int(stages.get("n_rules", 0) or 0),
            diagnostics,
        )

    def evaluate(self, image: np.ndarray, target_letter: str) -> HandwritingResult:
        """Scores a photographed letter. Blocking; run in a thread."""
        if not self.is_ready:
            raise RuntimeError("handwriting model is not loaded")

        letters = self._evaluator.ARABIC_LETTERS
        if target_letter not in letters:
            raise ImageError("هذا الحرف غير متاح للتدريب")

        canvas, page_detected, ruled_lines, diagnostics = self._to_canvas(
            image, target_letter
        )

        fraction = ink_fraction(canvas)
        if fraction < MIN_INK_FRACTION:
            raise ImageError("لم نجد كتابة في الصورة. صوّر الحرف على ورقة بيضاء")
        if fraction > MAX_INK_FRACTION:
            raise ImageError("الصورة غير واضحة. صوّر الحرف وحده على ورقة بيضاء")

        # 1-based, as the evaluator's CSV labels are.
        target_index = letters.index(target_letter) + 1
        raw = self._evaluator._score_tensor(
            self._model, canvas, target_letter_index=target_index
        )

        return HandwritingResult(
            target_letter=target_letter,
            predicted_letter=raw["predicted_letter"],
            score=int(round(raw["score"])),
            tier=raw["tier"],
            top_alternatives=[(letter, round(prob, 1)) for _, letter, prob in raw["top3"]],
            ink_fraction=round(fraction, 4),
            page_detected=page_detected,
            ruled_lines=ruled_lines,
            diagnostics=diagnostics,
        )
