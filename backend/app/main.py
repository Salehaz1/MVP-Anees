"""Anees API.

The single entry point between the iOS app and everything behind it: Supabase,
the AI provider, and the safety layer. The client never reaches any of those
directly — in particular it never reaches the LLM, so provider keys stay here.
"""

from __future__ import annotations

import asyncio
import logging
from contextlib import asynccontextmanager
from typing import AsyncIterator

import httpx
from fastapi import FastAPI
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware

from app.api import api_router
from app.core.config import Settings, get_settings
from app.core.errors import (
    AneesError,
    anees_error_handler,
    unhandled_error_handler,
    validation_error_handler,
)
from app.ai.provider import GroqProvider, ScriptedProvider
from app.core.supabase import SupabaseREST
from app.ml.handwriting import HandwritingModel
from app.ml.retrieval import SearchMode, StoryRetriever
from app.services.game_service import CuratedQuestionBank, WordBank
from app.ml.pronunciation import PronunciationModel
from app.services.account_service import SupabaseAuthAdmin
from app.services.ai_service import AIService

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)-8s %(name)s: %(message)s",
)
logger = logging.getLogger("anees")


@asynccontextmanager
async def lifespan(app: FastAPI) -> AsyncIterator[None]:
    """Builds shared resources once per process.

    The HTTP client in particular: creating one per request throws away
    connection pooling and TLS session reuse, which on a per-call basis costs
    more than the request itself.
    """
    settings: Settings = app.state.settings

    async with httpx.AsyncClient(timeout=30.0) as client:
        app.state.http = client
        app.state.supabase = SupabaseREST(settings, client)
        app.state.auth_admin = SupabaseAuthAdmin(settings, client)

        # Every AI call in the app goes through this one object. Which provider
        # sits behind it is decided here and nowhere else, satisfying the spec's
        # requirement that the provider stay configurable.
        #
        # Without a key the service starts with a scripted provider rather than
        # refusing to boot: the 14 non-AI endpoints stay usable, and /ready
        # already reports the missing configuration.
        if settings.groq_api_key:
            provider = GroqProvider(settings.groq_api_key, settings.ai_model, client)
        else:
            logger.warning(
                "GROQ_API_KEY unset — AI endpoints will use a scripted provider"
            )
            provider = ScriptedProvider()

        app.state.ai = AIService(
            provider, timeout_seconds=settings.ai_timeout_seconds
        )

        # Loaded here rather than on first request: the download is ~360 MB and
        # the initialisation is seconds of blocking work, which inside a request
        # would stall every other request on this worker.
        app.state.pronunciation = PronunciationModel(
            model_id=settings.pronunciation_model_id
        )
        app.state.pronunciation_assets = settings.pronunciation_assets_url or None

        if settings.pronunciation_model_enabled:
            try:
                await asyncio.to_thread(app.state.pronunciation.load)
            except Exception:
                # A model that will not load must not stop the other thirteen
                # endpoints from serving. The pronunciation route answers 503
                # and /ready reports it.
                logger.exception("pronunciation model failed to load")
        else:
            logger.info(
                "pronunciation model disabled "
                "(set PRONUNCIATION_MODEL_ENABLED=true to load it)"
            )

        app.state.handwriting = HandwritingModel()
        if settings.handwriting_model_enabled:
            try:
                await asyncio.to_thread(app.state.handwriting.load)
            except Exception:
                logger.exception("handwriting model failed to load")
        else:
            logger.info(
                "handwriting model disabled "
                "(set HANDWRITING_MODEL_ENABLED=true to load it)"
            )

        # Always loaded: in its default BM25 mode this is a CSV read and an
        # in-memory index over ~1,000 documents, under a second and no download.
        app.state.retriever = StoryRetriever(mode=SearchMode(settings.retrieval_mode))
        try:
            await asyncio.to_thread(app.state.retriever.load)
        except Exception:
            logger.exception("story retriever failed to load")

        # 100 rows of CSV. Always loaded.
        app.state.word_bank = WordBank()
        try:
            await asyncio.to_thread(app.state.word_bank.load)
        except Exception:
            logger.exception("word bank failed to load")

        # The team's hand-written questions. These are the source of truth for
        # لعبة الكلمات and take priority over anything generated.
        app.state.curated_questions = CuratedQuestionBank()
        try:
            await asyncio.to_thread(app.state.curated_questions.load)
        except Exception:
            logger.exception("curated questions failed to load")

        # App Store verification. None when APPLE_BUNDLE_ID is unset: the
        # subscription endpoints then answer 503 apple_not_configured and
        # everything else works as before.
        from app.services.apple_verifier import build_status_source, build_verifier

        app.state.apple_verifier = build_verifier(settings)
        app.state.apple_status_source = build_status_source(settings)

        missing = settings.missing_secrets()
        if missing:
            # Logged, not raised. A container that exits instantly on a missing
            # variable is far harder to diagnose than one that starts and says
            # what it needs — /ready reports the same list.
            logger.warning(
                "starting with incomplete configuration; missing: %s",
                ", ".join(missing),
            )

        logger.info(
            "anees-api ready (environment=%s, app_env=%s, supabase=%s, prefix=%s)",
            settings.environment,
            settings.app_env,
            settings.supabase_url,
            settings.api_v1_prefix,
        )
        yield

    logger.info("anees-api stopped")


def create_app(settings: Settings | None = None) -> FastAPI:
    """Application factory.

    A factory rather than a module-level instance so tests can build an app with
    injected settings instead of mutating global state between cases.
    """
    settings = settings or get_settings()

    app = FastAPI(
        title="Anees API",
        description=(
            "Backend for Anees — أنيس, an Arabic literacy app for children. "
            "All AI calls originate here; the iOS client never contacts a model "
            "provider directly."
        ),
        version="0.1.0",
        lifespan=lifespan,
        # Interactive docs are a development convenience and an information
        # disclosure in production — they publish every route and schema.
        docs_url=None if settings.is_production else "/docs",
        redoc_url=None,
        openapi_url=None if settings.is_production else "/openapi.json",
    )
    app.state.settings = settings

    if settings.cors_origins:
        # Never "*". A native iOS app sends no Origin header and needs no CORS
        # at all, so a wildcard here would only ever benefit a browser we did
        # not intend to serve.
        app.add_middleware(
            CORSMiddleware,
            allow_origins=settings.cors_origins,
            allow_credentials=True,
            allow_methods=["GET", "POST", "PATCH", "DELETE"],
            allow_headers=["Authorization", "Content-Type", "Idempotency-Key"],
        )

    app.add_exception_handler(AneesError, anees_error_handler)
    app.add_exception_handler(RequestValidationError, validation_error_handler)
    app.add_exception_handler(Exception, unhandled_error_handler)

    app.include_router(api_router, prefix=settings.api_v1_prefix)

    return app


app = create_app()
