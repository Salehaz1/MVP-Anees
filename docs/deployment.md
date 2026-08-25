# Deployment (Phase 21)

```bash
./scripts/verify-container.sh    # builds the image and proves it serves
```

The build context is the **repository root**, not `backend/` — the image needs
the backend and the curated datasets beside it:

```bash
docker build -f backend/Dockerfile -t anees-api .
```

Configurations for two targets are committed: `fly.toml` and `render.yaml`.
Neither contains a secret.

## Three bugs found by building the image, none by reading the code

Every one of these produced a service that started, answered `/health`, and was
broken.

**1. The app could not import without numpy.** `app/ml/handwriting.py` and
`app/ml/pronunciation.py` import numpy at module level, and the API routers
import those modules at import time. numpy was in the ML extras, so a base image
built without them crashed on boot — not on first use of a model, but
immediately. numpy is now a base dependency: ~20 MB against the ML stack's ~2 GB.

**2. The datasets were not in the image.** The word bank and story corpus lived
at repository-relative paths computed from the source file's location, four
levels up. That is correct in a checkout and meaningless in a container, where
the app sits at `/srv/anees` and there is no repository above it.

The failure was quiet in the way that matters: the service started, `/ready`
reported `story_retrieval: unavailable`, and لعبة الكلمات and رفيق القراءة
returned 503 while everything else worked.

Paths are now settings (`DATASETS_DIR`, `HANDWRITING_DIR`), defaulting to the
repository layout when unset.

**3. BM25 — the *default* retrieval mode — imported pandas**, which is an ML
extra. Rather than add 50 MB to read one CSV column, `_load_corpus` now uses the
standard library. Same 996 stories, same results; the notebook's `pd.read_csv`
was natural in a notebook and unjustified here.

`scripts/verify-container.sh` now guards all three as regressions.

## The image

| | |
|---|---|
| Size | **435 MB** |
| Base | `python:3.12-slim` |
| User | non-root (`anees`, uid 1000) |
| Healthcheck | `/api/v1/health`, liveness only |
| ML stack | **excluded by default** |

Python 3.12 rather than 3.14: TensorFlow publishes no 3.14 wheels, and pinning
both image variants to one base keeps them comparable.

**The healthcheck is liveness, deliberately.** `/ready` reaches Supabase, and a
readiness failure means "do not send traffic", not "restart me" — restarting will
not fix someone else's outage, and wiring them together turns a partial
degradation into a restart loop.

### The ML variant

```bash
docker build -f backend/Dockerfile --build-arg INCLUDE_ML=true -t anees-api:ml .
```

Adds roughly 2 GB (torch, transformers, keras, opencv, librosa) and needs the
`Handwriting Enhancer/` directory mounted or copied, plus ≥2 GB of memory.

Keeping it separate is a real decision, not laziness: four of the six learning
modules need none of it, and paying two gigabytes and a slower cold start on
every deploy to serve two features that are off by default is the wrong trade.
Enable it when محسن النطق and مقيم الخط are being shipped, on a machine sized
for them.

## What must be set

| Variable | |
|---|---|
| `ENVIRONMENT=production` | disables `/docs` and `/openapi.json` — **verified**, both return 404 |
| `SUPABASE_URL` | public |
| `SUPABASE_ANON_KEY` | publishable; safe in the app, still not committed |
| `SUPABASE_SERVICE_ROLE_KEY` | **bypasses every RLS policy** — backend only, never logged |
| `GROQ_API_KEY` | |
| `DATASETS_DIR=/srv/anees/datasets` | set by the Dockerfile |

Nothing has a baked-in default, so a missing secret fails loudly and `/ready`
names it rather than the service running on a value someone left in the source.

## HTTPS

Terminated by the platform — Fly (`force_https`) and Render both do this. The
container speaks plain HTTP on 8000 behind that, and uvicorn runs with
`--proxy-headers` so client addresses survive the hop.

The iOS app talks HTTPS everywhere except loopback, where
`NSAllowsLocalNetworking` permits plain HTTP for local development only. That
exemption cannot weaken the shipped app: it is scoped to local networking, and
every other host still requires TLS.

## Rate limiting does not survive scaling

`TokenBucketLimiter` is **in-process**. Two machines means two buckets and twice
the intended limit; ten means ten times.

Both configurations pin one instance for that reason. Before scaling out, move
the limiter to a shared store — Redis, or Supabase itself. This has been a known
constraint since Phase 7 and is the single thing that must change first.

Groq's free tier is the other ceiling: measured in Phase 8, two consecutive
writing checks without ~35 seconds between them return 429. A classroom using
this simultaneously would exceed it, and the app surfaces that honestly as
"محاولات كثيرة. انتظر قليلًا" rather than failing opaquely.

## Logging, monitoring, backups

**Logging** goes to stdout, which is what both platforms collect. No credential
is logged: provider error bodies can echo a prompt containing a child's writing,
so only the status and a short prefix are recorded.

**Monitoring** — poll `/api/v1/ready`. It reports each dependency separately and
names missing configuration, and treats an unloaded ML model as a degraded
feature rather than an unready service, since the other endpoints are unaffected.

**Backups** are Supabase's. Nothing durable lives in the container — it holds no
database and writes no files. A destroyed instance loses nothing.

Verify the backup schedule in the Supabase dashboard before launch; the free
tier's retention is short.

## Dependencies

```bash
backend/.venv/bin/pip-audit --requirement backend/requirements.txt
```

**No known vulnerabilities** at the time of writing. Worth wiring into CI —
this is a one-off check today, and a dependency that becomes vulnerable next
month will not announce itself.

## Before the app points at production

1. Apply the migrations to the production project (`supabase db push`) — Phase 5
   covers this, and `scripts/verify-sql.sh` checks them locally first.
2. Set every variable above.
3. Confirm `/api/v1/ready` returns `status: ok` with no `missing_configuration`.
4. Confirm `/docs` returns 404.
5. Set `API_HOST` in `ios/Config/Secrets.xcconfig` to the deployed host.
   **A device build must have this** — `localhost` on an iPhone is the iPhone.
6. Warm the word-game question cache. Nothing does this yet, so the first rounds
   after a fresh deploy will be short while it fills.

## Not done here

**Nothing has been deployed.** The image builds and serves locally against the
real Supabase project, and the platform configurations are written and parse —
but no cloud account exists, so none of this has run anywhere but this machine.

**The iOS app has still never been built**, so pointing it at a deployed API is
untested end to end.
