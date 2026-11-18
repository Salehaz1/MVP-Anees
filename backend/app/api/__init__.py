"""API routers, mounted under the versioned prefix by `app.main`."""

from fastapi import APIRouter

from app.api import (
    account,
    apple,
    auth,
    game,
    handwriting,
    health,
    progress,
    pronunciation,
    reading,
    stories,
    subscription,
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
api_router.include_router(subscription.router)
api_router.include_router(apple.router)
api_router.include_router(account.router)

__all__ = ["api_router"]
