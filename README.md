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

### Run everything locally (database on your Mac)

One-time install: Docker ([colima](https://github.com/abiosoft/colima) or Docker
Desktop) and the Supabase CLI — `brew install colima supabase/tap/supabase`. The
backend venv from the next section must exist.

```bash
./scripts/db-up.sh   # local Supabase (Postgres + Auth + REST + Studio), migrations, Arabic sample data
./scripts/dev.sh --ml   # the FastAPI backend on the local database, with the handwriting and pronunciation models
```

`--ml` is what makes مقيم الخط and محسن النطق work. Without it those two answer
503 and the app shows them as unavailable. Loading the models takes about a minute;
the first run also downloads ~360 MB.

Then run the app from Xcode (Debug, Simulator) and sign in as **sara@anees.test**.
The password is in the header of `supabase/seed-local/0001_sample_data.sql`. The
account (سارة) has two children, ليان and يوسف, with stories, quiz words,
achievements, a week of progress, and history in all six activities, so every
screen shows content. The AI features still call Groq with the key from
`backend/.env`. Only the database is local.

| Command | What it does |
|---|---|
| `./scripts/db-up.sh` | Start the stack. Data persists across restarts (Docker volume). |
| `./scripts/db-down.sh` | Stop it and keep the data. |
| `./scripts/db-reset.sh` | Wipe the local DB, re-run every migration and seed. |
| `./scripts/use-env.sh local\|cloud` | Flip `APP_ENV` for the backend and iOS Debug together. |

Studio (table browser) is at http://127.0.0.1:54323 and password-reset emails land
in Mailpit at http://127.0.0.1:54324.

**The switch is `APP_ENV`** (`local` or `cloud`), in two gitignored files that
`db-up.sh` writes and never overwrites your choice in:

- `backend/.env.local`: the backend layers it over `backend/.env` (the cloud
  config, untouched). It refuses to start in `local` mode unless `SUPABASE_URL`
  is a local address.
- `ios/Config/Local.xcconfig`: Debug builds only. **Release builds always use the
  cloud** and never read this file.

After switching, restart the API (`./scripts/dev.sh --stop && ./scripts/dev.sh --ml`)
and rebuild the app.

**On a real iPhone** (same Wi-Fi), set `LOCAL_DEV_HOST` in
`ios/Config/Local.xcconfig` to the Mac's LAN address (`ipconfig getifaddr en0`)
and rebuild. The Debug build adds `NSAllowsLocalNetworking` for plain HTTP to
local addresses. Release builds carry no ATS exception (see the "Allow local
HTTP" phase in `ios/project.yml`).

Local sample data lives in `supabase/seed-local/`, separate from `supabase/seed/`
(which also goes to the cloud project). Never apply `seed-local` to the cloud.

### Backend

```bash
cd backend
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env   # fill in GROQ_API_KEY and Supabase keys
uvicorn app.main:app --reload
```

### iOS

Building and running requires full Xcode. Verifying the code does not:

```bash
./scripts/typecheck-ios.sh   # typechecks every SwiftUI source against the macOS SDK
./scripts/verify-logic.sh    # compiles the sources and runs assertions against them
```

Neither XCTest nor Swift Testing ships with Command Line Tools, so `ios/AneesTests/`
cannot run until Xcode is installed. `verify-logic.sh` covers the pure logic in the
meantime — locale formatting, validation rules, model invariants, and the full session
state machine.

With Xcode installed:

```bash
cd ios
xcodegen generate   # regenerates Anees.xcodeproj from project.yml after any target/config change
open Anees.xcodeproj
```

`project.yml` is the source of truth for the Xcode project; `Anees.xcodeproj` is generated
and committed for convenience.

## Development process

This project is built in phases (see the original build spec). Each phase is implemented, tested, documented, and committed before moving to the next — nothing is built ahead of approval.
