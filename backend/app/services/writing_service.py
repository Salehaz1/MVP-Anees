"""writing service — Phase 6 placeholder.

The endpoint contract is fixed; the implementation lands in its own phase and
will wrap the existing Python rather than reimplement it. See
docs/project-audit.md for what already exists and is reusable.
"""

from __future__ import annotations

from app.services.base import ServiceContext


class WritingService:
    """Wraps `src/spell_checker.py`'s `SpellChecker` (Phase 8).

    That class is already tuned: a long Arabic system prompt covering five error
    categories, few-shot examples, and a self-consistency pass that calls the
    model twice and merges results. It is reused as-is, not rewritten.
    """

    def __init__(self, context: ServiceContext) -> None:
        self.context = context
