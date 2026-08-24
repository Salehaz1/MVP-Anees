"""Rate limiting for AI calls.

Two reasons, and the second is the one that matters more here:

1. Cost. Every model call is billed, and a loop in the client — or a child
   holding down a button — can run up a bill quickly.
2. Fairness. One account should not be able to exhaust the provider's quota and
   leave every other family unable to use the app.

Scope note: this is **in-process**. With more than one worker or replica, each
gets its own buckets and the effective limit multiplies by the replica count.
That is acceptable for a single-instance deployment and must be replaced with a
shared store before scaling out — recorded as a Phase 21 item in docs/backend.md.
"""

from __future__ import annotations

import time
from dataclasses import dataclass, field


@dataclass(slots=True)
class _Bucket:
    tokens: float
    updated_at: float


@dataclass(slots=True)
class TokenBucketLimiter:
    """Classic token bucket.

    Chosen over a fixed window because a window lets a caller spend the entire
    allowance in the last second of one window and again in the first second of
    the next — a burst of double the intended rate. A bucket refills smoothly,
    while `burst` still allows the short bursts real use produces: a child
    finishing several game questions quickly is normal.
    """

    rate_per_minute: float
    burst: int
    _buckets: dict[str, _Bucket] = field(default_factory=dict)

    def allow(self, key: str, *, cost: float = 1.0, now: float | None = None) -> bool:
        now = now if now is not None else time.monotonic()
        bucket = self._buckets.get(key)

        if bucket is None:
            bucket = _Bucket(tokens=float(self.burst), updated_at=now)
            self._buckets[key] = bucket

        elapsed = max(0.0, now - bucket.updated_at)
        bucket.tokens = min(
            float(self.burst),
            bucket.tokens + elapsed * (self.rate_per_minute / 60.0),
        )
        bucket.updated_at = now

        if bucket.tokens >= cost:
            bucket.tokens -= cost
            return True
        return False

    def remaining(self, key: str) -> float:
        bucket = self._buckets.get(key)
        return float(self.burst) if bucket is None else bucket.tokens

    def reset(self, key: str | None = None) -> None:
        if key is None:
            self._buckets.clear()
        else:
            self._buckets.pop(key, None)

    def prune(self, *, older_than: float = 3600.0, now: float | None = None) -> int:
        """Drops buckets untouched for a while.

        Without this the dictionary grows one entry per account forever, which
        is a slow memory leak in a long-running process.
        """
        now = now if now is not None else time.monotonic()
        stale = [k for k, b in self._buckets.items() if now - b.updated_at > older_than]
        for key in stale:
            del self._buckets[key]
        return len(stale)
