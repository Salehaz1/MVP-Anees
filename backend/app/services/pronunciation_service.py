"""pronunciation service — Phase 6 placeholder.

The endpoint contract is fixed; the implementation lands in its own phase and
will wrap the existing Python rather than reimplement it. See
docs/project-audit.md for what already exists and is reusable.
"""

from __future__ import annotations

from app.services.base import ServiceContext


class PronunciationService:
    """Extracts the wav2vec2 pipeline from the Colab notebook (Phase 9).

    This is the one module with no reusable `.py` — the logic lives in
    `notebooks/improve_pronounciation.ipynb`, coupled to Colab and to
    downloading its reference audio from YouTube at runtime. The 28 reference
    clips must be generated once, offline, and shipped as static assets.
    """

    def __init__(self, context: ServiceContext) -> None:
        self.context = context
