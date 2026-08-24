"""API routers, mounted under the versioned prefix by `app.main`."""

from fastapi import APIRouter

from app.api import (
    auth,
    game,
    handwriting,
    health,
    progress,
    pronunciation,
    reading,
    stories,
    writing,
)

api_router = APIRouter()

# Health first so it is never shadowed by a prefixed route.
api_router.include_router(health.router)
api_router.include_router(auth.router)
api_router.include_router(writing.router)
api_router.include_router(pronunciation.router)
api_router.include_router(handwriting.router)
api_router.include_router(reading.router)
api_router.include_router(stories.router)
api_router.include_router(game.router)
api_router.include_router(progress.router)

__all__ = ["api_router"]
