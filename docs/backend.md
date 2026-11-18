# FastAPI backend (Phase 6)

```bash
cd backend
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env      # then fill in the secrets
uvicorn app.main:app --reload
```

Docs at `http://127.0.0.1:8000/docs`. Tests:

```bash
cd backend && source .venv/bin/activate && pytest
```

## What this phase delivers

The foundation, not the features: configuration, error handling, JWT
verification, database access, and every route's **contract**. The six learning
modules return `501 Not Implemented` until their own phases land.

That ordering is deliberate. With the contracts fixed and published as OpenAPI,
the iOS client can be built against real request and response shapes now, and
each module phase becomes an implementation swap behind an interface that
already exists.

## Layout

```
app/
├── main.py              application factory, middleware, exception handlers
├── core/
│   ├── config.py        settings from environment
│   ├── errors.py        error types and their HTTP mapping
│   ├── security.py      JWT verification against Supabase's JWKS
│   └── supabase.py      PostgREST access, user- and service-scoped
├── api/                 one router per module
├── services/            business logic, wrapping the existing Python
└── models/              shared Pydantic schemas
```

## Authentication

Tokens are verified **locally** against the public keys at
`/auth/v1/.well-known/jwks.json`. The project signs with **ES256**, so the
backend never needs a shared secret to verify a token — the service-role key is
for database access, not authentication.

The alternative, calling `GET /auth/v1/user` per request, would add a round-trip
to Supabase on every API call and make Anees unavailable whenever their auth
service is slow.

Four things are checked, and dropping any one makes the check decorative:

| Check | Without it |
|---|---|
| signature | forged tokens are accepted |
| `exp` (required) | a token with no expiry is a permanent credential |
| `aud == authenticated` | tokens minted for another Supabase service work |
| `iss == <project>/auth/v1` | tokens from *any other project* work |

Every one of those has a test that forges a token valid in all respects except
that one, and asserts rejection.

Keys are cached. An unknown `kid` normally means rotation, so it triggers one
refetch — but that refetch is rate-limited, because otherwise a stream of tokens
carrying random `kid` values turns this service into a traffic amplifier aimed
at Supabase.

### Sign-in is not here

Sign-in, sign-up, and password reset are **not** FastAPI endpoints. The iOS app
talks to Supabase Auth directly for those. GoTrue already implements them
correctly — rate limiting, confirmation emails, password hashing — and proxying
them would mean reimplementing that badly. FastAPI owns everything *after* the
token exists.

## Database access

`SupabaseREST` offers two scopes, and the choice is a security decision:

- **`as_user(token)`** — forwards the caller's JWT, so every RLS policy applies
  exactly as it does for the iOS app. This is the default. An endpoint bug then
  leaks nothing, because the database itself refuses the rows.
- **`as_service()`** — bypasses every policy. For seeding, scheduled
  aggregation, and admin tooling only. Every call site must justify itself:
  at that point application code is the only thing between one family's data
  and another's.

Any endpoint taking a `child_id` from the request calls `assert_owns_child`
first. Under a user scope that is belt-and-braces — RLS would return nothing
anyway — but it converts a silently empty result into an explicit 403, so an
ownership bug surfaces as an error rather than a blank screen.

## Errors

Every error carries a stable machine-readable `code` and an Arabic `message`.
The two are separate so wording can change without breaking client behaviour.

```json
{ "code": "unauthenticated", "message": "انتهت الجلسة. الرجاء تسجيل الدخول مرة أخرى" }
```

Internal detail never reaches the client. PostgREST error bodies name columns
and constraints — useful in the log, schema disclosure in a response.

`501` is used deliberately for routes whose phase has not landed. `404` would
tell a client its URL is wrong; `501` says the contract is real and the server
will catch up.

## Subscriptions, entitlements and credits

Every feature endpoint depends on `FeatureGate` (`app/services/credit_service.py`),
which checks, in order: the child belongs to the caller, the child is active on
the plan, the plan includes the feature, a free quota or credits cover it. It
reserves before the feature service runs and captures or releases after.

- Errors: `feature_locked`, `child_paused`, `insufficient_credits`,
  `free_quota_reached`, `child_limit_reached`, plus `idempotency_key_required`,
  `request_in_progress`, `idempotency_key_reused`, `already_processed`.
- Metered endpoints require an `Idempotency-Key` header (a UUID per user
  action); a repeated key returns the stored result and is not charged.
- Parent endpoints: `GET /plans`, `GET /subscription`, `GET /credits`,
  `GET /credits/history`, `POST /children/active`, `GET /progress/weekly-report`.
- Apple: `POST /subscriptions/verify` and `POST /apple/notifications` (no user
  token; Apple's signature only). Configuration: the `APPLE_*` variables.
- `touch_child_activity` and `add_child_time` are called with the service role
  (`ServiceContext.service_token`) after ownership is checked.

See [subscriptions.md](subscriptions.md).

## Health and readiness

`/health` is liveness and checks **nothing external**. An orchestrator uses it
to decide whether to restart the container, and restarting will not fix Supabase
being down — that would turn a partial outage into a restart loop.

`/ready` reports dependency status and names any missing configuration. Missing
secrets are logged and reported rather than raised at startup: a container that
exits instantly on an unset variable is far harder to diagnose than one that
starts and says what it needs.

## Dependencies

`requirements.txt` covers the API only. The ML stack lives in
`requirements-ml.txt` and is installed per-phase — those packages are large,
slow, and several have no Python 3.14 wheels yet. If they fail to install,
build the venv with 3.12.

## Tests

482 tests, all passing (`.venv/bin/python -m pytest tests`). The subscription
work is covered by `test_billing.py`, `test_apple.py`, `test_activity_recording.py`,
`test_weekly_report.py` and `test_wording.py`. Two that carry the most weight:

**`test_every_non_public_route_requires_authentication`** iterates the live
OpenAPI schema and asserts every route except `/health` and `/ready` returns 401
without a token. Because it reads the schema rather than a hand-written list, a
route added in a later phase is covered the moment it exists — a hand-maintained
list silently stops protecting anything the day someone forgets to update it.

**`test_security.py`** generates a real EC keypair and signs real ES256 tokens,
so verification is exercised end to end rather than stubbed. It covers forgery
with a different key, the `alg: none` attack, wrong issuer, wrong audience,
missing expiry, missing subject, malformed input, and JWKS refresh flooding.
