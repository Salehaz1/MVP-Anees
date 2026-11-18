"""LLM providers.

The build spec requires the provider stay configurable, so nothing above this
module names Groq. `ai_service` depends on the `LLMProvider` protocol; swapping
vendors means adding one class here and changing one setting.

The audit found three different Groq client patterns already in the repository —
raw `openai.OpenAI` pointed at Groq's base URL in `spell_checker.py` and
`aneeswordgame.py`, and `langchain_groq.ChatGroq` in `rag.py`. This is the single
place all of that collapses into.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass
from typing import Protocol, runtime_checkable

import httpx

from app.core.errors import AIUnavailableError, ProviderBusyError

logger = logging.getLogger(__name__)


@dataclass(frozen=True, slots=True)
class CompletionRequest:
    system: str
    user: str
    temperature: float = 0.3
    max_tokens: int = 2000
    # Ask the provider to constrain output to JSON. Advisory — the response is
    # validated regardless, because "the model promised" is not a guarantee.
    json_mode: bool = False


@dataclass(frozen=True, slots=True)
class CompletionResponse:
    text: str
    model: str
    prompt_tokens: int = 0
    completion_tokens: int = 0


@runtime_checkable
class LLMProvider(Protocol):
    """What `ai_service` needs from a model vendor."""

    name: str

    async def complete(
        self, request: CompletionRequest, *, timeout: float
    ) -> CompletionResponse: ...


class GroqProvider:
    """Groq via its OpenAI-compatible endpoint.

    Called with `httpx` rather than the `openai` SDK: the backend already has
    `httpx` for Supabase, one chat-completions POST does not justify a second
    HTTP stack, and errors arrive in a shape this module maps itself rather than
    as SDK exception types that would leak vendor identity upward.
    """

    name = "groq"
    BASE_URL = "https://api.groq.com/openai/v1/chat/completions"

    def __init__(self, api_key: str, model: str, client: httpx.AsyncClient) -> None:
        self._api_key = api_key
        self._model = model
        self._client = client

    async def complete(
        self, request: CompletionRequest, *, timeout: float
    ) -> CompletionResponse:
        payload: dict[str, object] = {
            "model": self._model,
            "temperature": request.temperature,
            "max_tokens": request.max_tokens,
            "messages": [
                {"role": "system", "content": request.system},
                {"role": "user", "content": request.user},
            ],
        }
        if request.json_mode:
            payload["response_format"] = {"type": "json_object"}

        try:
            response = await self._client.post(
                self.BASE_URL,
                headers={
                    "Authorization": f"Bearer {self._api_key}",
                    "Content-Type": "application/json",
                },
                json=payload,
                timeout=timeout,
            )
        except httpx.TimeoutException as exc:
            raise AIUnavailableError(code="ai_timeout") from exc
        except httpx.HTTPError as exc:
            logger.warning("provider transport error: %s", exc)
            raise AIUnavailableError() from exc

        if response.status_code == 429:
            # The provider's quota, not the child's pace. `retry-after` is
            # logged because a per-minute throttle and an exhausted daily quota
            # look identical from here and are very different to operate.
            logger.warning(
                "provider throttled us (retry-after=%s): %s",
                response.headers.get("retry-after", "?"),
                response.text[:200],
            )
            raise ProviderBusyError()
        if response.status_code >= 400:
            # The body can echo the prompt, which may contain a child's writing.
            # Log the status and a short prefix, never the whole thing.
            logger.warning(
                "provider error %s: %s", response.status_code, response.text[:200]
            )
            raise AIUnavailableError()

        try:
            body = response.json()
            choice = body["choices"][0]["message"]["content"]
            usage = body.get("usage", {})
        except (ValueError, KeyError, IndexError) as exc:
            logger.warning("unparseable provider response")
            raise AIUnavailableError(code="ai_malformed") from exc

        return CompletionResponse(
            text=choice or "",
            model=body.get("model", self._model),
            prompt_tokens=usage.get("prompt_tokens", 0),
            completion_tokens=usage.get("completion_tokens", 0),
        )


class ScriptedProvider:
    """A provider that returns canned responses.

    Used by tests and by local development without an API key. Every AI test in
    the suite runs against this: the build spec requires that automated tests do
    not call real providers, and beyond cost, a non-deterministic dependency
    makes a failing test unreproducible.
    """

    name = "scripted"

    def __init__(self, responses: list[str] | None = None, *, model: str = "scripted") -> None:
        self._responses = list(responses or [])
        self._model = model
        self.calls: list[CompletionRequest] = []

    async def complete(
        self, request: CompletionRequest, *, timeout: float
    ) -> CompletionResponse:
        self.calls.append(request)
        text = self._responses.pop(0) if self._responses else ""
        if isinstance(text, Exception):  # type: ignore[unreachable]
            raise text
        return CompletionResponse(text=text, model=self._model)


class FailingProvider:
    """Always raises. For exercising retry and fallback paths."""

    name = "failing"

    def __init__(self, error: Exception | None = None) -> None:
        self._error = error or AIUnavailableError()
        self.attempts = 0

    async def complete(
        self, request: CompletionRequest, *, timeout: float
    ) -> CompletionResponse:
        self.attempts += 1
        raise self._error
