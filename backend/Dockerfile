# syntax=docker/dockerfile:1
#
# Anees API.
#
# Two stages so the build tools that compile wheels do not ship: the runtime
# image gets the installed packages and nothing that produced them.
#
# BUILD CONTEXT IS THE REPOSITORY ROOT, not backend/. The image needs the
# backend and the curated datasets beside it, and Docker cannot reach outside
# its context:
#
#     docker build -f backend/Dockerfile -t anees-api .
#
# The ML stack (torch, transformers, keras, opencv) is NOT installed here.
# It is roughly 2 GB, and the two models that need it are off by default —
# PRONUNCIATION_MODEL_ENABLED and HANDWRITING_MODEL_ENABLED. Build with
# `--build-arg INCLUDE_ML=true` for an image that can serve them; see
# docs/deployment.md for why that is a separate decision.

# ---------------------------------------------------------------------------
FROM python:3.12-slim AS builder
# 3.12 rather than 3.14: TensorFlow publishes no 3.14 wheels, and while this
# image does not install TensorFlow, pinning the runtime to a version the full
# ML stack can also use keeps the two image variants on one base.

ARG INCLUDE_ML=false

ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /build

RUN apt-get update \
    && apt-get install --no-install-recommends -y build-essential \
    && rm -rf /var/lib/apt/lists/*

COPY backend/requirements.txt backend/requirements-ml.txt ./

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

RUN pip install -r requirements.txt \
    && if [ "$INCLUDE_ML" = "true" ]; then pip install -r requirements-ml.txt; fi

# ---------------------------------------------------------------------------
FROM python:3.12-slim AS runtime

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PATH="/opt/venv/bin:$PATH"

# curl for the container healthcheck. libgomp is a torch/opencv runtime
# dependency and costs little, so an ML build needs no separate base.
RUN apt-get update \
    && apt-get install --no-install-recommends -y curl libgomp1 \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --create-home --shell /usr/sbin/nologin anees

COPY --from=builder /opt/venv /opt/venv

WORKDIR /srv/anees
COPY --chown=anees:anees backend/app ./app

# The curated word bank and the story corpus.
#
# Not optional: without them لعبة الكلمات and رفيق القراءة return 503 while
# every other endpoint works — a failure that starts silently and only shows up
# in /ready. Together they are about 3 MB.
#
# The 24 MB Chroma index is deliberately excluded. It is only read when
# RETRIEVAL_MODE selects vector search, which also needs a several-hundred-
# megabyte embedding model that this image does not carry either.
COPY --chown=anees:anees \
    datasets/Anees_Curated_Word_Bank.csv \
    datasets/Formatted-MSA-prompts-stories-for-fine-tuning.csv \
    datasets/questions.json \
    ./datasets/

ENV DATASETS_DIR=/srv/anees/datasets \
    HANDWRITING_DIR=/srv/anees/handwriting

# Non-root. A container compromise should not also be root inside it, and
# nothing here needs privileges.
USER anees

EXPOSE 8000

# Liveness only. /ready reaches Supabase, and a readiness failure means "do not
# send traffic", not "restart me" — restarting will not fix someone else's
# outage, and coupling them turns a partial degradation into a restart loop.
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD curl -fsS http://127.0.0.1:8000/api/v1/health || exit 1

# One worker per container. The rate limiter is in-process, so N workers means
# N times the intended limit — see docs/deployment.md before scaling this.
CMD ["uvicorn", "app.main:app", \
     "--host", "0.0.0.0", "--port", "8000", \
     "--workers", "1", "--proxy-headers", "--forwarded-allow-ips", "*"]
