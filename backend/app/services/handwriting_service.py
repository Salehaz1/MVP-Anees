"""handwriting service — Phase 6 placeholder.

The endpoint contract is fixed; the implementation lands in its own phase and
will wrap the existing Python rather than reimplement it. See
docs/project-audit.md for what already exists and is reusable.
"""

from __future__ import annotations

from app.services.base import ServiceContext


class HandwritingService:
    """Adapts `Handwriting Enhancer/evaluator.py` (Phase 10).

    The trained model (`arabic_handwriting_model.h5`, 29 classes) is committed
    and reused. The adapter's job is to take an uploaded image instead of a file
    path, and to load the Keras model once at startup rather than per request.
    """

    def __init__(self, context: ServiceContext) -> None:
        self.context = context
