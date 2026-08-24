"""reading service — Phase 6 placeholder.

The endpoint contract is fixed; the implementation lands in its own phase and
will wrap the existing Python rather than reimplement it. See
docs/project-audit.md for what already exists and is reusable.
"""

from __future__ import annotations

from app.services.base import ServiceContext


class ReadingService:
    """Reading companion (Phase 11).

    Shares `StoryGenerator` with `StoryService` for passage and question
    generation, then grades submitted answers server-side.
    """

    def __init__(self, context: ServiceContext) -> None:
        self.context = context
