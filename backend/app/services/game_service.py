"""game service — Phase 6 placeholder.

The endpoint contract is fixed; the implementation lands in its own phase and
will wrap the existing Python rather than reimplement it. See
docs/project-audit.md for what already exists and is reusable.
"""

from __future__ import annotations

from app.services.base import ServiceContext


class GameService:
    """Wraps `src/aneeswordgame.py`'s `AneesWordGame` (Phase 13).

    Generates a question, distractors, and a verification pass that rejects
    options which leak the answer. The correct answer stays server-side — the
    API returns only shuffled options.
    """

    def __init__(self, context: ServiceContext) -> None:
        self.context = context
