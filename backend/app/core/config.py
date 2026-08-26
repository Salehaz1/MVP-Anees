"""Application settings, loaded from the environment."""

from __future__ import annotations

from functools import lru_cache
from pathlib import Path
from typing import Literal

# backend/app/core/config.py -> the repository root. Used only as the default
# when a path is not configured, which is the case in a checkout.
_REPO_ROOT = Path(__file__).resolve().parents[3]

from pydantic import Field, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Runtime configuration.

    Every value comes from the environment or ``backend/.env``. Nothing here has
    a hard-coded credential default: a missing secret must fail loudly at
    startup rather than silently fall back to something that half-works.
    """

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
        case_sensitive=False,
    )

    environment: Literal["development", "staging", "production"] = "development"
    api_v1_prefix: str = "/api/v1"
    service_name: str = "anees-api"

    # --- Supabase -----------------------------------------------------------

    supabase_url: str = Field(
        default="https://tmgdtlxpmllszkagpgzg.supabase.co",
        description="Project URL. Public configuration, safe to commit.",
    )

    supabase_anon_key: str = Field(
        default="",
        description="Publishable key. Safe to expose; every table is behind RLS.",
    )

    supabase_service_role_key: str = Field(
        default="",
        description=(
            "Bypasses every Row Level Security policy. Backend only — never "
            "sent to a client, never committed, never logged."
        ),
    )

    # --- AI -----------------------------------------------------------------

    groq_api_key: str = Field(default="", description="Provider key for the LLM.")
    ai_model: str = "openai/gpt-oss-120b"
    ai_timeout_seconds: float = 30.0

    # --- Pronunciation ------------------------------------------------------

    # Loading the wav2vec2 verifier pulls ~360 MB and takes seconds. Off by
    # default so a plain `uvicorn app.main:app` starts instantly for work on the
    # other modules; the endpoint answers 503 and /ready says why.
    pronunciation_model_enabled: bool = False

    pronunciation_model_id: str = "masumtechnonext/wav2vec2-arabic-letter-verifier"

    # Base URL for curated reference clips, once the licensing question in
    # scripts/build-pronunciation-references.py is settled. Empty means the
    # client falls back to on-device speech synthesis.
    pronunciation_assets_url: str = ""

    # --- Handwriting --------------------------------------------------------

    # Loads the trained Keras model via its PyTorch backend — TensorFlow has no
    # Python 3.14 wheels. Off by default for the same reason as the
    # pronunciation model: startup cost that most work does not need.
    handwriting_model_enabled: bool = False

    # --- Data files ---------------------------------------------------------

    # Where the curated word bank and story corpus live.
    #
    # Configurable because the previous approach — deriving the path from this
    # file's location, four levels up — is correct in a checkout and wrong in a
    # container, where the app is copied to /srv/anees and there is no
    # repository above it. That failure is silent: the service starts, /ready
    # reports the retriever and word bank unavailable, and لعبة الكلمات and
    # رفيق القراءة return 503 while everything else works.
    datasets_dir: str = ""

    # The trained handwriting model and the evaluator module beside it. Only
    # needed when HANDWRITING_MODEL_ENABLED is true.
    handwriting_dir: str = ""
    cv_dir: str = ""

    # --- Story retrieval ----------------------------------------------------

    # Mirrors StoryGenerator's search_type: 1 vector, 2 BM25, 3 both,
    # 4 vector+rerank, 5 all. BM25 is the default because it is pure Python and
    # needs no model download, so the service is useful immediately. The higher
    # tiers pull an embedding model and a cross-encoder, several hundred MB each.
    retrieval_mode: int = 2

    # --- CORS ---------------------------------------------------------------

    # A native iOS app sends no Origin header, so it needs nothing here. This
    # exists for the browser-based tooling used during development (the /docs
    # page, local dashboards) and is deliberately empty in production.
    cors_origins: list[str] = Field(default_factory=list)

    @field_validator("supabase_url")
    @classmethod
    def _strip_trailing_slash(cls, value: str) -> str:
        return value.rstrip("/")

    # --- Derived ------------------------------------------------------------

    @property
    def is_production(self) -> bool:
        return self.environment == "production"

    @property
    def resolved_datasets_dir(self) -> Path:
        """The configured directory, or the repository's own when unset."""
        if self.datasets_dir:
            return Path(self.datasets_dir)
        return _REPO_ROOT / "datasets"

    @property
    def resolved_handwriting_dir(self) -> Path:
        if self.handwriting_dir:
            return Path(self.handwriting_dir)
        return _REPO_ROOT / "Handwriting Enhancer"

    @property
    def resolved_cv_dir(self) -> Path:
        """Where `handwriting_cv.py` lives, with its artifacts/ and fonts/.

        `cvf/` is the folder as the team pushed it. The reference bank and the
        Amiri face are read relative to the .py, so the whole folder moves
        together or not at all.
        """
        if self.cv_dir:
            return Path(self.cv_dir)
        return _REPO_ROOT / "cvf"

    @property
    def jwks_url(self) -> str:
        """Where Supabase publishes the public keys that sign user tokens."""
        return f"{self.supabase_url}/auth/v1/.well-known/jwks.json"

    @property
    def rest_url(self) -> str:
        return f"{self.supabase_url}/rest/v1"

    def missing_secrets(self) -> list[str]:
        """Names of secrets that are required but unset.

        Reported at startup rather than raised, so the service can boot far
        enough to answer ``/health`` and say what is wrong. A container that
        exits instantly on a missing variable is much harder to debug than one
        that starts and reports the gap.
        """
        required = {
            "SUPABASE_ANON_KEY": self.supabase_anon_key,
            "SUPABASE_SERVICE_ROLE_KEY": self.supabase_service_role_key,
        }
        if self.is_production:
            required["GROQ_API_KEY"] = self.groq_api_key
        return sorted(name for name, value in required.items() if not value)


@lru_cache
def get_settings() -> Settings:
    """Cached settings instance.

    Cached so the ``.env`` file is read once per process. Tests clear it with
    ``get_settings.cache_clear()``.
    """
    return Settings()
