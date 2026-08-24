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
