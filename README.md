# Anees — أنيس

تعلم العربية .. ممتع وسهل

An AI-powered Arabic literacy app for children, built as a native SwiftUI iOS app backed by a FastAPI service and Supabase.

## Architecture

```
iOS (SwiftUI) → FastAPI → { Supabase | AI services | Safety }
```

The iOS app never calls the LLM directly — every AI call is routed through FastAPI, which owns authentication, safety validation, and provider selection. See [docs/project-audit.md](docs/project-audit.md) for the full breakdown of what's reused from the original prototype vs. rebuilt.

## Repository layout

```
ios/            SwiftUI app (Xcode project, generated via xcodegen from ios/project.yml)
backend/        FastAPI service
supabase/       DB migrations and seed data
datasets/       Curated word bank, story corpus, prebuilt vector index
notebooks/      Original prototyping notebooks (kept for reference)
src/            Reusable Python AI components (writing corrector, story generator, word game)
docs/           Architecture decisions and phase audits
```

## Getting started

From a clean Mac to the app running in the Simulator against a local database.
Nothing here needs the cloud project or any real secret: the local Supabase stack
makes its own keys, and AI features fall back to a scripted provider without a
Groq key.

### 1. Tools (one time)

| Tool | Why | Install |
|---|---|---|
| Xcode 26 (or newer) with an iOS Simulator | build and run the app (target iOS 17) | App Store, then `sudo xcode-select -s /Applications/Xcode.app` |
| xcodegen | generates `Anees.xcodeproj` from `ios/project.yml` | `brew install xcodegen` |
| Python 3.12 or newer | the backend (the production image uses 3.12) | `brew install python` |
| Docker (colima or Docker Desktop) | runs the local Supabase stack | `brew install colima` |
| Supabase CLI | starts the stack, applies migrations | `brew install supabase/tap/supabase` |
| PostgreSQL 16 | only for `./scripts/verify-sql.sh` | `brew install postgresql@16` |

### 2. From scratch, in order

```bash
# Backend environment
cd backend
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/pip install -r requirements-ml.txt   # optional, large: only for --ml (handwriting, pronunciation)
cp .env.example .env                            # see "Configuration" below
cd ..

# iOS configuration (the Debug build includes this file and fails without it)
cp ios/Config/Secrets.example.xcconfig ios/Config/Secrets.xcconfig

# Local database: starts Docker and Supabase, applies supabase/migrations,
# supabase/seed and supabase/seed-local, writes backend/.env.local and
# ios/Config/Local.xcconfig with the local keys
./scripts/db-up.sh

# Backend on http://127.0.0.1:8000 (add --ml for the two model-based activities)
./scripts/dev.sh

# iOS app
cd ios && xcodegen generate && open Anees.xcodeproj
```

In Xcode, run the **Anees** scheme (Debug) on a Simulator. Its pre-action also
runs `dev.sh --ensure`, so the backend starts if it is not running. Sign in as
**sara@anees.test**; the password is in the header of
`supabase/seed-local/0001_sample_data.sql`. سارة has two children, ليان and
يوسف, with history in every activity.

### Configuration

All real values stay in gitignored files. The committed examples hold none.

| File | From | What it needs |
|---|---|---|
| `backend/.env` | `backend/.env.example` | Locally, nothing is required: `.env.local` supplies the Supabase values. `GROQ_API_KEY` is optional (without it the AI features answer from a scripted provider). The cloud keys and the `APPLE_*` values are for the cloud and App Store only, see [docs/subscriptions.md](docs/subscriptions.md). |
| `backend/.env.local` | written by `db-up.sh` | `APP_ENV=local` and the local stack's URL and keys. Do not edit by hand. |
| `ios/Config/Secrets.xcconfig` | `ios/Config/Secrets.example.xcconfig` | The cloud project's host and **publishable** key. A copy of the example is enough to run against the local stack. Never put the service-role key here. |
| `ios/Config/Local.xcconfig` | written by `db-up.sh` | `APP_ENV=local`, the host, the local publishable key. For a real iPhone, set `LOCAL_DEV_HOST` to the Mac's LAN address (`ipconfig getifaddr en0`). |

`APP_ENV` (`local` or `cloud`) in the last two files is the one switch;
`./scripts/use-env.sh local|cloud` flips both. Release builds always use the cloud
and never read `Local.xcconfig`. Never apply `supabase/seed-local` to the cloud.

### Database

| Command | What it does |
|---|---|
| `./scripts/db-up.sh` | Start the stack. Data persists in a Docker volume. |
| `./scripts/db-down.sh` | Stop it, keep the data. |
| `supabase migration up --local` | Apply migrations added since your volume was created (`db-up.sh` applies them only to a fresh volume). |
| `./scripts/db-reset.sh` | Wipe the local database and re-run every migration and seed. |

Studio is at http://127.0.0.1:54323; password-reset emails land in Mailpit at
http://127.0.0.1:54324.

### Checks

```bash
./scripts/verify-sql.sh                              # migrations, RLS, billing, account deletion
backend/.venv/bin/python -m pytest backend/tests
./scripts/typecheck-ios.sh                           # SwiftUI sources against the macOS SDK
python3 scripts/audit-ui.py --strict
cd ios && xcodebuild test -project Anees.xcodeproj -scheme Anees \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:AneesTests
```

Known: 4 assertions in 3 `AppSessionTests` fail (they predate the login-first
launch), and `StoreServiceTests` skip on a Mac with no Apple ID in Xcode.

`--ml` loads the handwriting and pronunciation models (about a minute; the first
run downloads ~360 MB). Without it those two activities answer 503 and the app
shows them as unavailable.

## Development process

This project is built in phases (see the original build spec). Each phase is implemented, tested, documented, and committed before moving to the next — nothing is built ahead of approval.
