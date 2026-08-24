"""Shared request and response schemas."""

from __future__ import annotations

from datetime import datetime
from enum import StrEnum

from pydantic import BaseModel, ConfigDict, Field


class LearningLevel(StrEnum):
    """Mirrors the `learning_level` Postgres enum and Swift's `LearningLevel`.

    All three must agree; the string values are the storage format.
    """

    BEGINNER = "beginner"
    INTERMEDIATE = "intermediate"
    ADVANCED = "advanced"


class ActivityKind(StrEnum):
    """Mirrors the `activity_kind` Postgres enum."""

    READING = "reading"
    WRITING = "writing"
    PRONUNCIATION = "pronunciation"
    HANDWRITING = "handwriting"
    GAME = "game"
    STORY = "story"


class AneesModel(BaseModel):
    """Base schema.

    ``extra="forbid"`` rejects unknown fields rather than ignoring them. A
    silently dropped field is how a client ends up believing it sent something
    the server never saw.
    """

    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class ChildScopedRequest(AneesModel):
    """Any request that operates on a specific child.

    The id comes from the client and is therefore untrusted. Every endpoint
    accepting this must call `assert_owns_child` before touching data.
    """

    child_id: str = Field(min_length=1, max_length=64)


class HealthResponse(BaseModel):
    status: str
    service: str


class ReadinessResponse(BaseModel):
    """Whether the service can actually serve traffic.

    Separate from liveness: a process can be alive and still unable to do
    anything useful because a dependency is unreachable or a secret is unset.
    """

    status: str
    service: str
    environment: str
    checks: dict[str, str]
    missing_configuration: list[str]


class ErrorResponse(BaseModel):
    """The shape every error returns. Documented so the iOS client can rely on it."""

    code: str
    message: str
    details: dict | None = None


class ScoredResult(AneesModel):
    """Common shape for anything the AI grades."""

    score: int = Field(ge=0, le=100)
    feedback: str = ""
    created_at: datetime | None = None
