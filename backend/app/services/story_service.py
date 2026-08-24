"""story service — Phase 6 placeholder.

The endpoint contract is fixed; the implementation lands in its own phase and
will wrap the existing Python rather than reimplement it. See
docs/project-audit.md for what already exists and is reusable.
"""

from __future__ import annotations

from app.services.base import ServiceContext


class StoryService:
    """Wraps `src/rag.py`'s `StoryGenerator` (Phase 12).

    Two integration notes recorded during the audit:

    - `StoryGenerator` hardcodes a Windows path separator for the Chroma
      directory, which breaks on the Linux host this will deploy to.
    - Its embedding model and cross-encoder load lazily on first use. That must
      move to application startup — loading them inside a request makes the
      first story generation take tens of seconds.
    """

    def __init__(self, context: ServiceContext) -> None:
        self.context = context
